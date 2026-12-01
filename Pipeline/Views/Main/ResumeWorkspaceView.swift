import Foundation
import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import WebKit
import PipelineKit

private typealias DS = DesignSystem
#if canImport(PDFKit)
import PDFKit
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

private enum ResumeExportFormat {
    case json
    case pdf
}

private enum MasterResumeJSONMode: String {
    case editor = "Editor"
    case preview = "Preview"

    var icon: String {
        switch self {
        case .editor:
            return "chevron.left.forwardslash.chevron.right"
        case .preview:
            return "eye"
        }
    }
}

private enum MasterResumePreviewParseResult {
    case valid(ResumeSchema)
    case invalid(String)
}

private struct ContactEntry {
    let text: String
    let destination: URL?
}

private enum ResumeExportFilename {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd-MM-yy"
        return formatter
    }()

    static func make(companyName: String?) -> String {
        let company = sanitizeCompanyName(companyName)
        let date = dateFormatter.string(from: Date())
        return "\(company)-resume-\(date)"
    }

    private static func sanitizeCompanyName(_ companyName: String?) -> String {
        let trimmed = (companyName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "master" }

        var sanitized = ""
        var previousWasHyphen = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                sanitized.unicodeScalars.append(scalar)
                previousWasHyphen = false
            } else if !previousWasHyphen {
                sanitized.append("-")
                previousWasHyphen = true
            }
        }

        sanitized = sanitized.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return sanitized.isEmpty ? "master" : sanitized
    }
}

private extension View {
    @ViewBuilder
    func resumeFileExporter(
        isPresented: Binding<Bool>,
        format: ResumeExportFormat,
        jsonDocument: ResumeJSONFileDocument,
        pdfDocument: ResumePDFFileDocument,
        defaultFilename: String
    ) -> some View {
        switch format {
        case .json:
            fileExporter(
                isPresented: isPresented,
                document: jsonDocument,
                contentType: .json,
                defaultFilename: defaultFilename
            ) { _ in }
        case .pdf:
            fileExporter(
                isPresented: isPresented,
                document: pdfDocument,
                contentType: .pdf,
                defaultFilename: defaultFilename
            ) { _ in }
        }
    }

#if os(macOS)
    func resumeModeHandCursor() -> some View {
        onHover { isHovering in
            if isHovering {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }
#else
    func resumeModeHandCursor() -> some View { self }
#endif
}

struct ResumeWorkspaceView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var revisions: [ResumeMasterRevision] = []

    @State private var editorJSON: String = ""
    @State private var showingImporter = false
    @State private var showingHistory = false
    @State private var historySheetWidth: CGFloat = 980
    @State private var validationErrorMessage: String?
    @State private var actionError: String?
    @State private var masterJSONMode: MasterResumeJSONMode = DS.dense(.preview, mac: .editor)
    @State private var hasStartedDraft = false

    @State private var isExportingFile = false
    @State private var exportFormat: ResumeExportFormat = .json
    @State private var jsonDocument = ResumeJSONFileDocument(text: "{}")
    @State private var pdfDocument = ResumePDFFileDocument(data: Data())
    @State private var showingSkillAddition = false
    @State private var skillAdditionSettingsVM = SettingsViewModel()
    var onboardingProgress: OnboardingProgress? = nil
    var onOnboardingAction: ((OnboardingAction) -> Void)? = nil
    var onHideOnboardingGuidance: (() -> Void)? = nil

    private var currentRevision: ResumeMasterRevision? {
        revisions.first(where: { $0.isCurrent }) ?? revisions.first
    }

    private var shouldShowResumeSetupCard: Bool {
        currentRevision == nil && !hasStartedDraft
    }

    private var savedLine: String {
        guard let currentRevision else { return "No master resume saved yet" }
        return "Master revision saved " + currentRevision.createdAt.formatted(.dateTime.day().month(DS.dense(.abbreviated, mac: .wide)))
    }

    private var addSkillButton: some View {
        Button { showingSkillAddition = true } label: {
            HStack(spacing: 6) {
                Icon(.add, size: 14)
                Text("Add skill")
            }
        }
        .buttonStyle(DS.dense(PipelineButtonStyle.ink, mac: PipelineButtonStyle.quiet))
        .controlSize(DS.dense(ControlSize.regular, mac: .small))
        .disabled(currentRevision == nil)
        .accessibilityIdentifier("Add Skill")
    }

    private func openHistory() {
#if os(macOS)
        historySheetWidth = preferredHistorySheetWidth()
#endif
        showingHistory = true
    }

    private var saveButton: some View {
        Button { saveCurrentEditorAsRevision() } label: {
            Text("Save as new revision").frame(maxWidth: DS.dense(CGFloat.infinity, mac: nil))
        }
        .buttonStyle(DS.dense(PipelineButtonStyle.quiet, mac: PipelineButtonStyle.ink))
        .controlSize(DS.dense(ControlSize.large, mac: .small))
        .disabled(shouldShowResumeSetupCard)
    }

    /// What the source holds that the PDF leaves out, or why it can't be read.
    @ViewBuilder
    private var validationLine: some View {
        if let validationErrorMessage {
            ApplicationStateLine(text: validationErrorMessage, tone: .failure).textSelection(.enabled)
        } else if case .invalid(let message) = parseMasterResumePreview() {
            ApplicationStateLine(text: message, tone: .failure).textSelection(.enabled)
        } else if let count = currentRevision?.unknownFieldPaths.count, count > 0 {
            SettingsStatusLine(text: "Valid. \(count == 1 ? "1 field is" : "\(count) fields are") kept in the source but not shown in the PDF.")
        } else {
            SettingsStatusLine(text: "Valid.")
        }
    }

    var body: some View {
        workspaceContent
        .onAppear {
            loadMasterRevisions()
            editorJSON = currentRevision?.rawJSON ?? defaultResumePlaceholder
            hasStartedDraft = currentRevision != nil
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            do {
                guard let url = try result.get().first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer {
                    if access {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                let data = try Data(contentsOf: url)
                guard let text = String(data: data, encoding: .utf8) else {
                    throw ResumeSchemaValidationError.invalidJSON
                }
                try importAndSaveMasterJSON(text)
            } catch {
                handleValidationError(error)
            }
        }
        .sheet(isPresented: $showingHistory) {
            ResumeMasterHistoryView(
                revisions: $revisions,
                refreshRevisions: {
                    loadMasterRevisions()
                }
            )
#if os(macOS)
            .frame(
                minWidth: historySheetWidth,
                idealWidth: historySheetWidth,
                maxWidth: historySheetWidth,
                minHeight: 620
            )
#endif
        }
        .sheet(isPresented: $showingSkillAddition) {
            if let revision = currentRevision {
                SkillAdditionSheet(
                    resumeJSON: revision.rawJSON,
                    settingsViewModel: skillAdditionSettingsVM
                ) { _, _ in
                    loadMasterRevisions()
                    if let updated = currentRevision {
                        editorJSON = updated.rawJSON
                    }
                }
            }
        }
        .resumeFileExporter(
            isPresented: $isExportingFile,
            format: exportFormat,
            jsonDocument: jsonDocument,
            pdfDocument: pdfDocument,
            defaultFilename: ResumeExportFilename.make(companyName: nil)
        )
        .alert("Resume action failed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var workspaceContent: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Resume").typography(.title).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                Text(savedLine).typography(.caption).foregroundStyle(DS.Colors.ink2)
                Spacer()
                addSkillButton
                Button("History", action: openHistory).buttonStyle(.quiet).controlSize(.small)
                Button("Import") { showingImporter = true }.buttonStyle(.quiet).controlSize(.small)
                Menu {
                    Button("Export JSON") { exportCurrentJSON() }
                    Button("Export PDF") { Task { await exportCurrentPDF() } }
                } label: {
                    HStack(spacing: 6) {
                        Text("Export")
                        Icon(.expand, size: 11)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.quiet)
                .controlSize(.small)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(currentRevision == nil)
                saveButton
            }
            if shouldShowResumeSetupCard {
                ScrollView { resumeSetupCard.frame(maxWidth: 760, alignment: .leading) }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Source").typography(.section).foregroundStyle(DS.Colors.ink3)
                            Spacer()
                            validationLine.fixedSize(horizontal: false, vertical: true)
                        }
                        JSONCodeEditor(text: $editorJSON)
                            .padding(10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Preview").typography(.section).foregroundStyle(DS.Colors.ink3)
                            Spacer()
                            Text("As it exports to PDF").typography(.caption).foregroundStyle(DS.Colors.ink3)
                        }
                        ScrollView {
                            masterJSONPreview
                                .padding(.horizontal, 44)
                                .padding(.vertical, 40)
                                .background(DS.Colors.surface)
                                .shadow(color: DS.Colors.shadow.opacity(0.4), radius: 10, y: 4)
                                .padding(24)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.Colors.surface)
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        IconButton(icon: .back, label: "Back") { dismiss() }
                        Spacer()
                        phoneMoreMenu
                    }
                    HStack(alignment: .lastTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(savedLine).typography(.caption).foregroundStyle(DS.Colors.ink3)
                            Text("Resume").typography(.largeTitle).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                        }
                        Spacer()
                        addSkillButton
                    }
                }
                if shouldShowResumeSetupCard {
                    resumeSetupCard
                } else {
                    SegmentedControl(selection: $masterJSONMode, options: [(.preview, "Preview"), (.editor, "Source")])
                    if masterJSONMode == .preview {
                        masterJSONPreview
                            .padding(.horizontal, 22)
                            .padding(.vertical, 28)
                            .appCard(cornerRadius: DS.Radius.card, shadow: true)
                        SettingsFootnote("Fields the PDF leaves out are still kept in the source.")
                    } else {
                        JSONCodeEditor(text: $editorJSON)
                            .frame(height: 460)
                            .padding(10)
                            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                        validationLine
                    }
                    if masterJSONMode == .preview, validationErrorMessage != nil { validationLine }
                    saveButton
                }
                VStack(spacing: 0) {
                    resumeActionRow(.history, "History", "Earlier revisions and what changed", action: openHistory)
                        .accessibilityIdentifier("History")
                    Hairline()
                    resumeActionRow(.download, "Import", "Load a resume from a JSON file") { showingImporter = true }
                    Hairline()
                    resumeActionRow(.export, "Export", "Share as JSON · PDF export is Mac only") { exportCurrentJSON() }
                        .disabled(currentRevision == nil)
                }
                .appCard(cornerRadius: DS.Radius.card, shadow: true)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DS.Colors.ground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }

    #if os(iOS)
    private var phoneMoreMenu: some View {
        Menu {
            Button("History", action: openHistory)
            Button("Import JSON") { showingImporter = true }
            Button("Export JSON") { exportCurrentJSON() }.disabled(currentRevision == nil)
        } label: {
            Icon(.more, size: 22)
                .foregroundStyle(DS.Colors.ink)
                .frame(width: 44, height: 44)
                .background(DS.Colors.glass, in: Circle())
                .overlay(Circle().stroke(DS.Colors.line, lineWidth: 1))
                .contentShape(Circle())
        }
        .accessibilityLabel("More actions")
    }

    private func resumeActionRow(_ icon: AppIcon, _ title: String, _ subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CardRow {
                Icon(icon).foregroundStyle(DS.Colors.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
                    Text(subtitle).typography(.body).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
    #endif

    private var resumeSetupCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            OnboardingFeatureCalloutCard(
                title: "Start with one master resume",
                message: "Pipeline tailors from a saved JSON-based master resume. Import your current source of truth or start from the template, then save the first revision when it looks right.",
                icon: .resume,
                actions: [
                    OnboardingCardAction(
                        id: "resume-template",
                        title: "Start with template",
                        icon: .edit,
                        action: .openResumeWorkspace,
                        isProminent: true
                    ),
                    OnboardingCardAction(
                        id: "resume-ai-settings",
                        title: "Set up AI",
                        icon: .ai,
                        action: .openAISettings
                    )
                ],
                onAction: { action in
                    switch action {
                    case .openResumeWorkspace:
                        beginDraftingResume()
                    default:
                        onOnboardingAction?(action)
                    }
                },
                onMute: onboardingProgress?.shouldShowSetupGuidance == true ? onHideOnboardingGuidance : nil
            )

            if let onboardingProgress, onboardingProgress.shouldShowSetupGuidance, let onOnboardingAction {
                OnboardingChecklistCard(
                    title: "Complete resume setup",
                    progress: onboardingProgress,
                    onAction: { action in
                        switch action {
                        case .openResumeWorkspace:
                            beginDraftingResume()
                        default:
                            onOnboardingAction(action)
                        }
                    },
                    onMute: onHideOnboardingGuidance
                )
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("What happens next")
                    .typography(.headline)
                    .foregroundStyle(DS.Colors.ink)

                Text("1. Import JSON or start from the built-in template.")
                Text("2. Save a master revision once the structure is right.")
                Text("3. Open any application to tailor it and run ATS checks.")
            }
            .typography(.body)
            .foregroundStyle(DS.Colors.ink2)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(DesignSystem.Colors.inset)
            )
        }
    }

    private func beginDraftingResume() {
        hasStartedDraft = true
        masterJSONMode = .editor
        editorJSON = defaultResumePlaceholder
    }

    @ViewBuilder
    private var masterJSONPreview: some View {
        switch parseMasterResumePreview() {
        case .valid(let resume):
            VStack(alignment: .leading, spacing: 0) {
                masterResumeHeaderCard(resume)
                if let summary = resume.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                    masterResumeSectionCard(title: "Summary") {
                        Text(summary).typography(.body).foregroundStyle(DS.Colors.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !resume.experience.isEmpty {
                    masterResumeSectionCard(title: "Experience") {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(Array(resume.experience.enumerated()), id: \.offset) { _, entry in
                                resumeEntry(title: entry.title, dates: entry.dates,
                                            subtitle: [entry.company, entry.location].filter { !$0.isEmpty }.joined(separator: " · "),
                                            bullets: entry.responsibilities)
                            }
                        }
                    }
                }
                if !resume.projects.isEmpty {
                    masterResumeSectionCard(title: "Projects") {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(resume.projects.enumerated()), id: \.offset) { _, project in
                                resumeEntry(title: project.name, dates: project.date,
                                            subtitle: project.technologies.joined(separator: " · "), bullets: project.description)
                            }
                        }
                    }
                }
                if !resume.education.isEmpty {
                    masterResumeSectionCard(title: "Education") {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(resume.education.enumerated()), id: \.offset) { _, item in
                                resumeEntry(title: item.university, dates: item.date,
                                            subtitle: [item.degree, item.location].filter { !$0.isEmpty }.joined(separator: " · "), bullets: [])
                            }
                        }
                    }
                }
                if !resume.skills.isEmpty {
                    masterResumeSectionCard(title: "Skills") {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                            ForEach(resume.skills.keys.sorted(), id: \.self) { category in
                                let values = resume.skills[category] ?? []
                                if !values.isEmpty {
                                    GridRow(alignment: .firstTextBaseline) {
                                        Text(category).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                                        Text(values.joined(separator: ", ")).typography(.body).foregroundStyle(DS.Colors.ink)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .invalid(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text("Preview unavailable").typography(.headline).foregroundStyle(DS.Colors.ink)
                ApplicationStateLine(text: message, tone: .warning).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func resumeEntry(title: String, dates: String, subtitle: String, bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
                Spacer(minLength: 8)
                if !dates.isEmpty {
                    Text(dates).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle).typography(.footnote).foregroundStyle(DS.Colors.ink2)
            }
            ForEach(bullets, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(DS.Colors.ink3)
                    Text(line).foregroundStyle(DS.Colors.ink).fixedSize(horizontal: false, vertical: true)
                }
                .typography(.body)
            }
            .padding(.top, 2)
        }
    }

    private func parseMasterResumePreview() -> MasterResumePreviewParseResult {
        do {
            let schema = try ResumeSchemaValidator.validate(jsonText: editorJSON).schema
            return .valid(schema)
        } catch let schemaError as ResumeSchemaValidationError {
            return .invalid(schemaError.errorDescription ?? "Master resume JSON is invalid.")
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    private func masterResumeHeaderCard(_ resume: ResumeSchema) -> some View {
        let contacts = contactEntries(from: resume.contact)
        return VStack(spacing: 6) {
            Text(resume.name.isEmpty ? "Your name" : resume.name)
                .font(.system(size: DS.dense(28, mac: 26), weight: .bold))
                .tracking(-0.5)
                .foregroundStyle(DS.Colors.ink)
            if !contacts.isEmpty {
                WrappingHStack(spacing: 6) {
                    ForEach(Array(contacts.enumerated()), id: \.offset) { index, contact in
                        HStack(spacing: 6) {
                            if let destination = contact.destination {
                                Link(contact.text, destination: destination).foregroundStyle(DS.Colors.ink2)
                            } else {
                                Text(contact.text).foregroundStyle(DS.Colors.ink2)
                            }
                            if index < contacts.count - 1 { Text("·").foregroundStyle(DS.Colors.ink3) }
                        }
                    }
                }
                .typography(.footnote)
                .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private func contactEntries(from contact: ResumeSchema.Contact) -> [ContactEntry] {
        var entries: [ContactEntry] = []

        let phone = contact.phone.trimmingCharacters(in: .whitespacesAndNewlines)
        if !phone.isEmpty {
            entries.append(ContactEntry(text: phone, destination: nil))
        }

        let email = contact.email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty {
            entries.append(ContactEntry(text: email, destination: URL(string: "mailto:\(email)")))
        }

        let linkedin = contact.linkedin.trimmingCharacters(in: .whitespacesAndNewlines)
        if !linkedin.isEmpty {
            entries.append(
                ContactEntry(
                    text: displayURL(linkedin),
                    destination: URL(string: normalizedExternalURL(linkedin))
                )
            )
        }

        let github = contact.github.trimmingCharacters(in: .whitespacesAndNewlines)
        if !github.isEmpty {
            entries.append(
                ContactEntry(
                    text: displayURL(github),
                    destination: URL(string: normalizedExternalURL(github))
                )
            )
        }

        return entries
    }

    private func normalizedExternalURL(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return trimmed
        }
        return "https://\(trimmed)"
    }

    private func displayURL(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutScheme: String
        if trimmed.lowercased().hasPrefix("https://") {
            withoutScheme = String(trimmed.dropFirst(8))
        } else if trimmed.lowercased().hasPrefix("http://") {
            withoutScheme = String(trimmed.dropFirst(7))
        } else {
            withoutScheme = trimmed
        }

        return withoutScheme.hasSuffix("/") ? String(withoutScheme.dropLast()) : withoutScheme
    }

    private func masterResumeSectionCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            #if os(macOS)
            Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
            Hairline()
            #else
            Hairline().padding(.bottom, 10)
            Text(title).typography(.footnote).fontWeight(.semibold).foregroundStyle(DS.Colors.ink3)
            #endif
            content()
        }
        .padding(.top, DS.dense(20, mac: 22))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func saveCurrentEditorAsRevision() {
        do {
            let validation = try ResumeSchemaValidator.validate(jsonText: editorJSON)
            _ = try ResumeStoreService.saveMasterRevision(
                rawJSON: validation.normalizedJSON,
                unknownFieldPaths: validation.unknownFieldPaths,
                in: modelContext
            )
            validationErrorMessage = nil
            loadMasterRevisions()
            editorJSON = validation.normalizedJSON
        } catch {
            handleValidationError(error)
        }
    }

    private func importAndSaveMasterJSON(_ jsonText: String) throws {
        let validation = try ResumeSchemaValidator.validate(jsonText: jsonText)
        _ = try ResumeStoreService.saveMasterRevision(
            rawJSON: validation.normalizedJSON,
            unknownFieldPaths: validation.unknownFieldPaths,
            in: modelContext
        )
        validationErrorMessage = nil
        loadMasterRevisions()
        editorJSON = validation.normalizedJSON
    }

    private func loadMasterRevisions() {
        do {
            revisions = try ResumeStoreService.masterRevisions(in: modelContext)
        } catch {
            actionError = error.localizedDescription
            revisions = []
        }
    }

    private func handleValidationError(_ error: Error) {
        if let validationError = error as? ResumeSchemaValidationError {
            validationErrorMessage = validationError.errorDescription ?? "Resume JSON failed validation."
            actionError = nil
            return
        }

        validationErrorMessage = nil
        actionError = error.localizedDescription
    }

    private func exportCurrentJSON() {
        guard let revision = currentRevision else { return }
        do {
            jsonDocument = try ResumeJSONExportService.makeDocument(json: revision.rawJSON)
            exportFormat = .json
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func exportCurrentPDF() async {
        guard let revision = currentRevision else { return }
        do {
            pdfDocument = try await ResumePDFExportService.makeDocument(json: revision.rawJSON)
            exportFormat = .pdf
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    private var defaultResumePlaceholder: String {
        """
        {
          "name": "",
          "contact": {
            "phone": "",
            "email": "",
            "linkedin": "",
            "github": ""
          },
          "education": [],
          "summary": "",
          "experience": [],
          "projects": [],
          "skills": {}
        }
        """
    }

#if os(macOS)
    private func preferredHistorySheetWidth() -> CGFloat {
        let windowWidth = NSApp.keyWindow?.frame.width ?? NSApp.mainWindow?.frame.width ?? 1220
        let targetWidth = windowWidth * 0.8
        return max(920, min(targetWidth, 1680))
    }
#endif
}

struct ResumeMasterHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Binding private var revisions: [ResumeMasterRevision]

    @State private var actionError: String?
    @State private var expandedRevisionIDs: Set<UUID> = []

    @State private var isExportingFile = false
    @State private var exportFormat: ResumeExportFormat = .json
    @State private var jsonDocument = ResumeJSONFileDocument(text: "{}")
    @State private var pdfDocument = ResumePDFFileDocument(data: Data())
    private let refreshRevisions: (() -> Void)?

    init(
        revisions: Binding<[ResumeMasterRevision]>,
        refreshRevisions: (() -> Void)? = nil
    ) {
        self._revisions = revisions
        self.refreshRevisions = refreshRevisions
    }

    var body: some View {
        NavigationStack {
            Group {
                if revisions.isEmpty {
                    ContentUnavailableView(
                        "No master revisions",
                        systemImage: "doc.text",
                        description: Text("Import JSON or save from the editor to create your first master revision.")
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(revisions.count) revision\(revisions.count == 1 ? "" : "s")")
                                .typography(.caption)
                                .foregroundStyle(DesignSystem.Colors.ink2)

                            ForEach(revisions, id: \.id) { revision in
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text(revision.createdAt.formatted(date: .abbreviated, time: .shortened))
                                            .typography(.headline)
                                            .fontWeight(.semibold)

                                        if revision.isCurrent {
                                            Text("Current")
                                                .typography(.caption).fontWeight(.semibold)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(Capsule().fill(DesignSystem.Colors.ink.opacity(0.2)))
                                        }

                                        Spacer()

                                        Button {
                                            toggleDiff(for: revision)
                                        } label: {
                                            Label(
                                                expandedRevisionIDs.contains(revision.id) ? "Hide diff" : "Show diff",
                                                systemImage: expandedRevisionIDs.contains(revision.id) ? "chevron.up.circle.fill" : "chevron.down.circle.fill"
                                            )
                                            .typography(.body).fontWeight(.medium)
                                        }
                                        .buttonStyle(.quiet)
                                        .controlSize(.small)
                                        .fixedSize()
                                    }

                                    if !revision.unknownFieldPaths.isEmpty {
                                        AppLabel("\(revision.unknownFieldPaths.count) fields are preserved but not rendered in PDF", icon: .info)
                                            .typography(.caption)
                                            .foregroundStyle(DesignSystem.Colors.ink2)
                                    }

                                    HStack(spacing: 12) {
                                        Button("Restore") {
                                            restoreRevision(revision)
                                        }
                                        .buttonStyle(.quiet)

                                        Button("Export JSON") {
                                            exportJSON(revision)
                                        }
                                        .buttonStyle(.quiet)

                                        #if os(macOS)
                                        Button("Export PDF") {
                                            Task { await exportPDF(revision) }
                                        }
                                        .buttonStyle(.quiet)
                                        #endif

                                        Spacer()

                                        Button("Delete", role: .destructive) {
                                            deleteRevision(revision)
                                        }
                                        .buttonStyle(.quiet)
                                        .foregroundStyle(DesignSystem.Colors.destructive)
                                    }
                                    .controlSize(.small)
                                    .fixedSize(horizontal: false, vertical: true)

                                    if expandedRevisionIDs.contains(revision.id) {
                                        diffSection(for: revision)
                                    }
                                }
                                .padding(16)
                                .appCard(cornerRadius: 12, elevated: true, shadow: false)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Resume history")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear {
            refreshRevisions?()
        }
        .resumeFileExporter(
            isPresented: $isExportingFile,
            format: exportFormat,
            jsonDocument: jsonDocument,
            pdfDocument: pdfDocument,
            defaultFilename: ResumeExportFilename.make(companyName: nil)
        )
        .alert("History action failed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Unknown error")
        }
    }

    private func restoreRevision(_ revision: ResumeMasterRevision) {
        do {
            try ResumeStoreService.restoreMasterRevision(revision, in: modelContext)
            refreshRevisions?()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func deleteRevision(_ revision: ResumeMasterRevision) {
        do {
            try ResumeStoreService.deleteMasterRevision(revision, in: modelContext)
            refreshRevisions?()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func exportJSON(_ revision: ResumeMasterRevision) {
        do {
            jsonDocument = try ResumeJSONExportService.makeDocument(json: revision.rawJSON)
            exportFormat = .json
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func exportPDF(_ revision: ResumeMasterRevision) async {
        do {
            pdfDocument = try await ResumePDFExportService.makeDocument(json: revision.rawJSON)
            exportFormat = .pdf
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func toggleDiff(for revision: ResumeMasterRevision) {
        if expandedRevisionIDs.contains(revision.id) {
            expandedRevisionIDs.remove(revision.id)
        } else {
            expandedRevisionIDs.insert(revision.id)
        }
    }

    private func diffSection(for revision: ResumeMasterRevision) -> some View {
        Group {
            if let previous = previousRevision(for: revision) {
                let diff = ResumeRevisionDiffService.diff(from: previous.rawJSON, to: revision.rawJSON)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Diff vs \(previous.createdAt.formatted(date: .abbreviated, time: .shortened))")
                            .typography(.caption)
                            .foregroundStyle(DesignSystem.Colors.ink2)

                        Spacer()

                        Text("+\(diff.addedLineCount)  -\(diff.removedLineCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(DesignSystem.Colors.ink2)
                    }

                    if diff.hasChanges {
                        ForEach(Array(diff.hunks.enumerated()), id: \.offset) { _, hunk in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(hunk.header)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(DesignSystem.Colors.ink2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(DesignSystem.Colors.ink2.opacity(0.12))

                                ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                                    diffLineRow(line)
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(DesignSystem.Colors.ink2.opacity(0.2), lineWidth: 1)
                            )
                        }
                    } else {
                        Text("No content changes in this revision.")
                            .typography(.caption)
                            .foregroundStyle(DesignSystem.Colors.ink2)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(DesignSystem.Colors.ink2.opacity(0.07))
                )
            } else {
                Text("No previous revision to compare.")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(DesignSystem.Colors.ink2.opacity(0.08))
                    )
            }
        }
    }

    private func diffLineRow(_ line: ResumeDiffLine) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(line.oldLineNumber.map(String.init) ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DesignSystem.Colors.ink2)
                .frame(width: 36, alignment: .trailing)

            Text(line.newLineNumber.map(String.init) ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DesignSystem.Colors.ink2)
                .frame(width: 36, alignment: .trailing)

            Text("\(linePrefix(line.kind))\(line.content)")
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(lineBackgroundColor(line.kind))
    }

    private func linePrefix(_ kind: ResumeDiffLine.Kind) -> String {
        switch kind {
        case .added:
            return "+"
        case .removed:
            return "-"
        case .context:
            return " "
        }
    }

    private func lineBackgroundColor(_ kind: ResumeDiffLine.Kind) -> Color {
        switch kind {
        case .added:
            return Color.green.opacity(0.18)
        case .removed:
            return Color.red.opacity(0.18)
        case .context:
            return Color.clear
        }
    }

    private func previousRevision(for revision: ResumeMasterRevision) -> ResumeMasterRevision? {
        guard let index = revisions.firstIndex(where: { $0.id == revision.id }) else {
            return nil
        }

        let previousIndex = revisions.index(after: index)
        guard revisions.indices.contains(previousIndex) else {
            return nil
        }

        return revisions[previousIndex]
    }

}

struct ResumeTailoringView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme

    @Bindable var application: JobApplication
    private let mode: ResumeTailoringMode
    private let seededPatches: [ResumePatch]
    private let onClose: (() -> Void)?
    private let onUnsavedChangesChanged: ((Bool) -> Void)?

    @State private var settingsViewModel = SettingsViewModel()
    @State private var masterRevision: ResumeMasterRevision?
    @State private var preflightError: String?

    @State private var isGenerating = false
    @State private var patches: [ResumePatch] = []
    @State private var sectionGaps: [String] = []
    @State private var safetyRejections: [ResumePatchRejection] = []
    @State private var collapsedPatchIDs: Set<UUID> = []

    @State private var acceptedPatchIDs: Set<UUID> = []
    @State private var rejectedPatchIDs: Set<UUID> = []

    @State private var editedJSON = ""
    @State private var actionError: String?
    @State private var decisionToast: DecisionToast?
    @State private var lastDecisionSnapshot: DecisionSnapshot?
    @State private var toastDismissTask: Task<Void, Never>?
    @State private var selectedPatchForRefinement: ResumePatch?
    @State private var customInstructionText = ""
    @State private var isSubmittingCustomInstruction = false
    @State private var refiningPatchID: UUID?

    @State private var isExportingFile = false
    @State private var exportFormat: ResumeExportFormat = .json
    @State private var jsonDocument = ResumeJSONFileDocument(text: "{}")
    @State private var pdfDocument = ResumePDFFileDocument(data: Data())
    @State private var hasTriggeredInitialGeneration = false
    @State private var isReviewingBatchProposal = false
    @State private var batchProposalNotice: String?
    @State private var lastPersistedJSON = ""
    @State private var lastPersistedAcceptedPatchIDs: Set<UUID> = []
    @State private var lastPersistedRejectedPatchIDs: Set<UUID> = []
    @State private var showingDiscardChangesConfirmation = false
    @State private var generationTimeline: [GenerationTimelineEntry] = []
    @State private var generationStartedAt: Date?
    @State private var latestGenerationUsage: AIUsageMetrics?
    @State private var simulatedReasoningTask: Task<Void, Never>?
    @State private var showingSkillAddition = false
    @State private var skillAdditionPrefilledSkill = ""

    init(
        application: JobApplication,
        mode: ResumeTailoringMode = .standard,
        seededPatches: [ResumePatch] = [],
        onClose: (() -> Void)? = nil,
        onUnsavedChangesChanged: ((Bool) -> Void)? = nil
    ) {
        self.application = application
        self.mode = mode
        self.seededPatches = seededPatches
        self.onClose = onClose
        self.onUnsavedChangesChanged = onUnsavedChangesChanged
    }

    var body: some View {
        NavigationStack {
            Group {
                if let preflightError {
                    preflightErrorView(preflightError)
                } else {
                    contentView
                }
            }
            .navigationTitle(mode.navigationTitle)
            .toolbar {
#if !os(macOS)
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { requestClose() }
                        .keyboardShortcut(.cancelAction)
                }
#endif
            }
        }
#if os(macOS)
        .frame(minWidth: 1220, idealWidth: 1320, minHeight: 760, idealHeight: 880)
#endif
        .onAppear {
            runPreflight()
            triggerInitialGenerationIfNeeded()
            publishUnsavedChangesState()
        }
        .onChange(of: editedJSON) { _, _ in
            publishUnsavedChangesState()
        }
        .onChange(of: acceptedPatchIDs) { _, _ in
            publishUnsavedChangesState()
        }
        .onChange(of: rejectedPatchIDs) { _, _ in
            publishUnsavedChangesState()
        }
        .resumeFileExporter(
            isPresented: $isExportingFile,
            format: exportFormat,
            jsonDocument: jsonDocument,
            pdfDocument: pdfDocument,
            defaultFilename: ResumeExportFilename.make(companyName: application.companyName)
        )
        .alert("Tailoring failed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Unknown error")
        }
        .alert("Discard unsaved changes?", isPresented: $showingDiscardChangesConfirmation) {
            Button("Discard changes", role: .destructive) {
                closeTailoringView()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You have unsaved changes. Close without saving?")
        }
        .sheet(item: $selectedPatchForRefinement) { patch in
            customInstructionSheet(for: patch)
                .interactiveDismissDisabled(isSubmittingCustomInstruction)
        }
        .sheet(isPresented: $showingSkillAddition) {
            if let masterRevision {
                SkillAdditionSheet(
                    resumeJSON: masterRevision.rawJSON,
                    application: application,
                    settingsViewModel: settingsViewModel,
                    prefilledSkill: skillAdditionPrefilledSkill,
                    missingSkills: application.matchAssessment?.missingSkills ?? []
                ) { newPatches, scope in
                    if scope == .jobOnly, !newPatches.isEmpty {
                        patches.append(contentsOf: newPatches)
                        refreshEditedJSON()
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if preflightError == nil, !patches.isEmpty {
                draftSummaryBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
            }
        }
        .overlay(alignment: .bottom) {
            if let decisionToast {
                decisionToastView(decisionToast)
                    .padding(.horizontal, 16)
                    .padding(.bottom, patches.isEmpty ? 16 : 110)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onDisappear {
            toastDismissTask?.cancel()
            simulatedReasoningTask?.cancel()
        }
    }

    private var contentView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(mode.targetLabel): \(application.role) at \(application.companyName)")
                        .typography(.body)
                        .foregroundStyle(DesignSystem.Colors.ink2)

                    Spacer()
                }

                switch mode {
                case .atsFixes(let context):
                    atsFocusCard(context)
                case .atsQuickFixes(let context):
                    atsQuickFixCard(context)
                case .standard, .skillAddition:
                    EmptyView()
                }

                if isReviewingBatchProposal || batchProposalNotice != nil {
                    batchProposalCard
                }

                if isGenerating {
                    generationInProgressCard
                }

                if !sectionGaps.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Coverage gaps")
                            .typography(.headline)
                        ForEach(sectionGaps, id: \.self) { gap in
                            HStack {
                                Label(gap, systemImage: "exclamationmark.circle")
                                    .typography(.caption)
                                Spacer()
                                Button {
                                    skillAdditionPrefilledSkill = gap
                                    showingSkillAddition = true
                                } label: {
                                    AppLabel("Fix", icon: .add)
                                        .typography(.caption).fontWeight(.medium)
                                }
                                .buttonStyle(.quiet)
                                .controlSize(.mini)
                                .interactiveHandCursor()
                            }
                        }
                    }
                    .padding(12)
                    .appCard(cornerRadius: 10, elevated: true, shadow: false)
                }

                if !safetyRejections.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Safety rejections")
                            .typography(.headline)
                        ForEach(Array(safetyRejections.enumerated()), id: \.offset) { _, rejection in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rejection.patch.path)
                                        .typography(.caption)
                                        .fontWeight(.semibold)
                                    Text(rejection.reason)
                                        .typography(.caption)
                                        .foregroundStyle(DesignSystem.Colors.ink2)
                                }
                                Spacer()
                                if rejection.reason.contains("evidencePaths") || rejection.reason.contains("evidence") {
                                    Button {
                                        let skillName = extractSkillName(from: rejection.patch)
                                        skillAdditionPrefilledSkill = skillName
                                        showingSkillAddition = true
                                    } label: {
                                        AppLabel("Add evidence", icon: .add)
                                            .typography(.caption).fontWeight(.medium)
                                    }
                                    .buttonStyle(.quiet)
                                    .controlSize(.mini)
                                    .interactiveHandCursor()
                                }
                            }
                        }
                    }
                    .padding(12)
                    .appCard(cornerRadius: 10, elevated: true, shadow: false)
                }

                ForEach(patches) { patch in
                    patchCard(patch)
                }

                if !patches.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Final resume JSON")
                            .typography(.headline)

                        JSONCodeEditor(text: $editedJSON)
                            .frame(minHeight: 220)
                            .padding(8)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(DesignSystem.Colors.ink2.opacity(0.08))
                            )
                    }
                    .padding(12)
                    .appCard(cornerRadius: 10, elevated: true, shadow: false)
                }
            }
            .padding(16)
        }
    }

    private func preflightErrorView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Icon(.warning, size: 30)
                .foregroundStyle(DesignSystem.Colors.warning)
            Text(message)
                .typography(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .padding(.horizontal, 24)
        }
    }

    private func atsFocusCard(_ context: ATSFixContext) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AppLabel("ATS-focused tailoring run", icon: .tasks)
                .typography(.headline)

            if !context.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(context.summary)
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            if !context.missingKeywords.isEmpty {
                Text("Missing keywords: \(context.missingKeywords.joined(separator: ", "))")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            if !context.criticalFindings.isEmpty {
                Text("Critical findings: \(context.criticalFindings.joined(separator: " | "))")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }
        }
        .padding(12)
        .appCard(cornerRadius: 10, elevated: true, shadow: false)
    }

    private var batchProposalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                isReviewingBatchProposal ? "Resume changes ready for review" : (batchProposalNotice ?? ""),
                systemImage: isReviewingBatchProposal ? "tray.full" : "arrow.clockwise.circle"
            )
            .typography(.headline)

            if isReviewingBatchProposal {
                Text("Batch prep proposed these changes. Nothing is saved until you accept changes and save the tailored resume.")
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            HStack(spacing: 8) {
                Button("Regenerate") {
                    regenerateFromBatchProposal()
                }
                .buttonStyle(.quiet)

                if isReviewingBatchProposal {
                    Button("Discard proposal", role: .destructive) {
                        discardBatchProposal()
                    }
                    .buttonStyle(.quiet)
                }
            }
            .disabled(isGenerating)
        }
        .padding(12)
        .appCard(cornerRadius: 10, elevated: true, shadow: false)
    }

    private func atsQuickFixCard(_ context: ATSQuickFixContext) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AppLabel("ATS quick-fix review", icon: .practice)
                .typography(.headline)

            if !context.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(context.summary)
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            if !context.promotedKeywords.isEmpty {
                Text("Promoting to Skills: \(context.promotedKeywords.joined(separator: ", "))")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            if !context.unsupportedKeywords.isEmpty {
                Text("Needs AI review instead: \(context.unsupportedKeywords.joined(separator: ", "))")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }
        }
        .padding(12)
        .appCard(cornerRadius: 10, elevated: true, shadow: false)
    }

    private var generationInProgressCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        .frame(width: 34, height: 34)
                    Icon(.ai, size: 16)
                        .foregroundStyle(DesignSystem.Colors.ink)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.generationTitle)
                        .typography(.headline)
                    Text(mode.generationSubtitle)
                        .typography(.body)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }

                Spacer()

                if let startedAt = generationStartedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
                        Text(elapsedLabel(elapsed))
                            .typography(.caption).fontWeight(.semibold)
                            .foregroundStyle(DesignSystem.Colors.ink2)
                    }
                }
            }

            ProgressView()
                .progressViewStyle(.linear)
                .tint(DesignSystem.Colors.ink)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(generationTimeline) { item in
                    generationTimelineRow(item)
                }
            }
        }
        .padding(14)
        .appCard(cornerRadius: 12, elevated: true, shadow: false)
    }

    private func generationTimelineRow(_ item: GenerationTimelineEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if item.state == .inProgress {
                ProgressView()
                    .controlSize(.small)
                    .tint(item.state.tint)
            } else {
                Image(systemName: item.state.icon)
                    .typography(.caption).fontWeight(.semibold)
                    .foregroundStyle(item.state.tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .typography(.caption).fontWeight(.semibold)

                if let detail = item.detail {
                    Text(detail)
                        .typography(.caption)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }
            }

            Spacer()

            if let startedAt = generationStartedAt {
                Text(elapsedLabel(item.timestamp.timeIntervalSince(startedAt)))
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(DesignSystem.Colors.ink2.opacity(colorScheme == .dark ? 0.18 : 0.1))
        )
    }

    private func patchCard(_ patch: ResumePatch) -> some View {
        let isCollapsed = collapsedPatchIDs.contains(patch.id)
        let beforeText = patch.beforeValue?.displayText ?? ""
        let afterText = patch.afterValue?.displayText ?? ""
        let diffRows = ResumePatchSplitDiff.makeRows(before: beforeText, after: afterText)

        return VStack(alignment: .leading, spacing: 12) {
            patchHeaderRow(for: patch, isCollapsed: isCollapsed)

            if !isCollapsed {
                patchComparisonSection(rows: diffRows)
                reasonBox(reason: patch.reason)
                decisionRow(for: patch)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.12, green: 0.15, blue: 0.21) : Color(red: 0.93, green: 0.94, blue: 0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.09), lineWidth: 1)
        )
    }

    private func patchHeaderRow(for patch: ResumePatch, isCollapsed: Bool) -> some View {
        HStack(spacing: 10) {
            Text(patch.operation.rawValue.capitalized)
                .typography(.caption).fontWeight(.semibold)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.26 : 0.16)))
                .foregroundStyle(colorScheme == .dark ? DesignSystem.Colors.ink.opacity(0.92) : DesignSystem.Colors.ink.opacity(0.9))

            Text(patch.path)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(DesignSystem.Colors.ink2)

            if let entryState = entryStateBadge(for: patch) {
                entryState
            }

            if let status = decisionStatus(for: patch) {
                decisionStatusBadge(status)
            }

            Spacer()

            Button {
                if isCollapsed {
                    collapsedPatchIDs.remove(patch.id)
                } else {
                    collapsedPatchIDs.insert(patch.id)
                }
            } label: {
                Image(systemName: isCollapsed ? "chevron.down" : "chevron.up")
                    .typography(.caption).fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func entryStateBadge(for patch: ResumePatch) -> AnyView? {
        switch patch.operation {
        case .add:
            return AnyView(
                Text("New entry")
                    .typography(.caption).fontWeight(.semibold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(Color.green.opacity(colorScheme == .dark ? 0.95 : 0.9))
                    .background(Capsule().fill(Color.green.opacity(colorScheme == .dark ? 0.22 : 0.14)))
                    .overlay(
                        Capsule()
                            .stroke(Color.green.opacity(0.4), lineWidth: 1)
                    )
            )
        case .remove:
            return AnyView(
                Text("Removed entry")
                    .typography(.caption).fontWeight(.semibold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .foregroundStyle(Color.red.opacity(colorScheme == .dark ? 0.95 : 0.85))
                    .background(Capsule().fill(Color.red.opacity(colorScheme == .dark ? 0.2 : 0.12)))
                    .overlay(
                        Capsule()
                            .stroke(Color.red.opacity(0.35), lineWidth: 1)
                    )
            )
        case .replace:
            return nil
        }
    }

    private func patchComparisonSection(rows: [ResumePatchSplitDiff.Row]) -> some View {
        VStack(spacing: 0) {
            githubSplitHeaderRow
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                githubSplitRow(row)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.09, green: 0.11, blue: 0.16) : Color(red: 0.96, green: 0.97, blue: 0.99))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(colorScheme == .dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08), lineWidth: 1)
        )
    }

    private var githubSplitHeaderRow: some View {
        HStack(spacing: 0) {
            Text("Old")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 58)
            Divider()
            Text("New")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 58)
        }
        .font(.system(size: 11, weight: .semibold, design: .monospaced))
        .foregroundStyle(DesignSystem.Colors.ink2)
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            colorScheme == .dark
                ? Color.white.opacity(0.06)
                : Color.black.opacity(0.04)
        )
    }

    private func githubSplitRow(_ row: ResumePatchSplitDiff.Row) -> some View {
        HStack(spacing: 0) {
            githubSplitCell(
                lineNumber: row.oldLine,
                tokens: row.oldTokens,
                side: .old
            )

            Divider()

            githubSplitCell(
                lineNumber: row.newLine,
                tokens: row.newTokens,
                side: .new
            )
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.04))
                .frame(height: 0.5)
        }
    }

    private enum SplitSide {
        case old
        case new
    }

    private func githubSplitCell(
        lineNumber: Int?,
        tokens: [ResumePatchSplitDiff.Token],
        side: SplitSide
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(lineNumber.map(String.init) ?? "")
                .frame(width: 48, alignment: .trailing)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .padding(.trailing, 8)

            Text(makeSplitDiffAttributedText(tokens: tokens, side: side))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .font(.system(size: 12, weight: .regular, design: .monospaced))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(splitCellBackgroundColor(tokens: tokens, side: side))
    }

    private func splitCellBackgroundColor(tokens: [ResumePatchSplitDiff.Token], side: SplitSide) -> Color {
        switch side {
        case .old:
            let hasRemoved = tokens.contains { $0.kind == .removed }
            return hasRemoved
                ? (colorScheme == .dark ? Color.red.opacity(0.12) : Color.red.opacity(0.07))
                : .clear
        case .new:
            let hasAdded = tokens.contains { $0.kind == .added }
            return hasAdded
                ? (colorScheme == .dark ? Color.green.opacity(0.12) : Color.green.opacity(0.07))
                : .clear
        }
    }

    private func makeSplitDiffAttributedText(
        tokens: [ResumePatchSplitDiff.Token],
        side: SplitSide
    ) -> AttributedString {
        guard !tokens.isEmpty else { return AttributedString() }

        var attributed = AttributedString()
        let values = tokens.map(\.value)

        for index in values.indices {
            let token = tokens[index]
            var segment = AttributedString(token.value)
            segment.foregroundColor = colorScheme == .dark ? Color.white.opacity(0.86) : Color.black.opacity(0.78)

            if token.kind == .removed, side == .old {
                segment.foregroundColor = colorScheme == .dark ? Color.red.opacity(0.9) : Color.red.opacity(0.84)
                segment.backgroundColor = colorScheme == .dark ? Color.red.opacity(0.22) : Color.red.opacity(0.18)
                segment.strikethroughStyle = .single
            } else if token.kind == .added, side == .new {
                segment.foregroundColor = colorScheme == .dark ? Color.green.opacity(0.92) : Color.green.opacity(0.84)
                segment.backgroundColor = colorScheme == .dark ? Color.green.opacity(0.2) : Color.green.opacity(0.16)
            }

            attributed += segment
            if index < values.count - 1 {
                attributed += AttributedString(" ")
            }
        }

        return attributed
    }

    private func reasonBox(reason: String) -> some View {
        HStack(alignment: .top, spacing: 4) {
            Text("Why:")
                .typography(.caption).fontWeight(.semibold)
                .foregroundStyle(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.9 : 0.84))
            Text(reason)
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(colorScheme == .dark ? DesignSystem.Colors.ink.opacity(0.12) : DesignSystem.Colors.ink.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(colorScheme == .dark ? DesignSystem.Colors.ink.opacity(0.25) : DesignSystem.Colors.ink.opacity(0.2), lineWidth: 1)
        )
    }

    private func decisionRow(for patch: ResumePatch) -> some View {
        let isRefiningThisPatch = refiningPatchID == patch.id
        let disableButtons = isSubmittingCustomInstruction || isGenerating

        return HStack(spacing: 10) {
            tailoringDecisionButton(
                title: "Accept",
                icon: "checkmark",
                isActive: acceptedPatchIDs.contains(patch.id),
                tint: Color.green,
                isDisabled: disableButtons,
                action: {
                    applyPatchDecision(.accept, for: patch)
                }
            )

            tailoringDecisionButton(
                title: "Reject",
                icon: "xmark",
                isActive: rejectedPatchIDs.contains(patch.id),
                tint: Color.gray,
                isDisabled: disableButtons,
                action: {
                    applyPatchDecision(.reject, for: patch)
                }
            )

            tailoringDecisionButton(
                title: "Refine",
                icon: "slider.horizontal.3",
                isActive: isRefiningThisPatch,
                tint: DesignSystem.Colors.ink,
                isDisabled: disableButtons,
                action: {
                    openCustomInstruction(for: patch)
                }
            )

            if isRefiningThisPatch {
                ProgressView()
                    .controlSize(.small)
            }

            Spacer()
        }
    }

    private func decisionStatusBadge(_ status: PatchDecisionStatus) -> some View {
        Label(status.title, systemImage: status.icon)
            .typography(.caption).fontWeight(.semibold)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(status.foregroundColor)
            .background(Capsule().fill(status.fillColor.opacity(colorScheme == .dark ? 0.24 : 0.16)))
            .overlay(
                Capsule()
                    .stroke(status.fillColor.opacity(0.38), lineWidth: 1)
            )
    }

    private func tailoringDecisionButton(
        title: String,
        icon: String,
        isActive: Bool,
        tint: Color,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .typography(.body).fontWeight(.semibold)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(isActive ? tint.opacity(colorScheme == .dark ? 0.28 : 0.2) : DesignSystem.Colors.ink2.opacity(colorScheme == .dark ? 0.14 : 0.12))
                )
                .overlay(
                    Capsule()
                        .stroke(isActive ? tint.opacity(0.55) : DesignSystem.Colors.ink2.opacity(0.22), lineWidth: 1)
                )
                .foregroundStyle(isActive ? tint : DesignSystem.Colors.ink2)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }

    private func customInstructionSheet(for patch: ResumePatch) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Refine suggestion")
                .typography(.headline).fontWeight(.semibold)

            VStack(alignment: .leading, spacing: 6) {
                Text("Section path")
                    .typography(.caption).fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                Text(patch.path)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Your instruction")
                    .typography(.caption).fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                TextEditor(text: $customInstructionText)
                    .frame(minHeight: 120)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(DesignSystem.Colors.ink2.opacity(colorScheme == .dark ? 0.2 : 0.1))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(DesignSystem.Colors.ink2.opacity(0.24), lineWidth: 1)
                    )
            }

            Text("Example: Keep this change but make the impact metric explicit and mention iOS ownership.")
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink2)

            HStack {
                Spacer()

                Button("Cancel", role: .cancel) {
                    closeCustomInstructionSheet()
                }
                .buttonStyle(.quiet)
                .disabled(isSubmittingCustomInstruction)

                Button {
                    submitCustomInstruction(for: patch)
                } label: {
                    if isSubmittingCustomInstruction {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Update section")
                    }
                }
                .buttonStyle(.ink)
                .disabled(customInstructionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmittingCustomInstruction)
            }
        }
        .padding(16)
#if os(macOS)
        .frame(minWidth: 520, minHeight: 320)
#endif
    }

    private enum PatchDecisionAction {
        case accept
        case reject
    }

    private enum PatchDecisionStatus {
        case accepted
        case rejected

        var title: String {
            switch self {
            case .accepted: return "Accepted"
            case .rejected: return "Rejected"
            }
        }

        var icon: String {
            switch self {
            case .accepted: return "checkmark.circle.fill"
            case .rejected: return "xmark.circle.fill"
            }
        }

        var fillColor: Color {
            switch self {
            case .accepted: return .green
            case .rejected: return .gray
            }
        }

        var foregroundColor: Color {
            switch self {
            case .accepted: return Color.green.opacity(0.95)
            case .rejected: return DesignSystem.Colors.ink2
            }
        }
    }

    private enum ToastStyle {
        case success
        case neutral

        var icon: String {
            switch self {
            case .success: return "checkmark.circle.fill"
            case .neutral: return "info.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .success: return DesignSystem.Colors.ink
            case .neutral: return DesignSystem.Colors.ink
            }
        }
    }

    private struct DecisionSnapshot {
        let acceptedPatchIDs: Set<UUID>
        let rejectedPatchIDs: Set<UUID>
    }

    private struct DecisionToast: Identifiable {
        let id = UUID()
        let message: String
        let style: ToastStyle
        let showsUndo: Bool
    }

    private enum GenerationTimelineState {
        case inProgress
        case completed
        case info
        case failed

        var icon: String {
            switch self {
            case .inProgress:
                return "ellipsis.circle.fill"
            case .completed:
                return "checkmark.circle.fill"
            case .info:
                return "info.circle.fill"
            case .failed:
                return "xmark.octagon.fill"
            }
        }

        var tint: Color {
            switch self {
            case .inProgress:
                return DesignSystem.Colors.warning
            case .completed:
                return .green
            case .info:
                return DesignSystem.Colors.ink2
            case .failed:
                return .red
            }
        }
    }

    private struct GenerationTimelineEntry: Identifiable {
        let id = UUID()
        let title: String
        let detail: String?
        let timestamp: Date
        var state: GenerationTimelineState
    }

    private struct SimulatedReasoningMessage {
        let title: String
        let detail: String
    }

    private var hasDraftChanges: Bool {
        editedJSON != lastPersistedJSON
            || acceptedPatchIDs != lastPersistedAcceptedPatchIDs
            || rejectedPatchIDs != lastPersistedRejectedPatchIDs
    }

    private var unresolvedPatchCount: Int {
        max(0, patches.count - acceptedPatchIDs.count - rejectedPatchIDs.count)
    }

    private var draftSummaryBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                summaryChip(
                    title: "Accepted \(acceptedPatchIDs.count)",
                    icon: "checkmark.circle.fill",
                    tint: .green
                )
                summaryChip(
                    title: "Rejected \(rejectedPatchIDs.count)",
                    icon: "xmark.circle.fill",
                    tint: .gray
                )
                summaryChip(
                    title: "Pending \(unresolvedPatchCount)",
                    icon: "clock.fill",
                    tint: DesignSystem.Colors.warning
                )
            }

            Spacer()

            Text(hasDraftChanges ? "Unsaved changes" : "No unsaved changes")
                .typography(.caption).fontWeight(.semibold)
                .foregroundStyle(hasDraftChanges ? DesignSystem.Colors.warning.opacity(0.9) : DesignSystem.Colors.ink2)

            Button("Export JSON") {
                exportJSON()
            }
            .buttonStyle(.quiet)

            #if os(macOS)
            Button("Export PDF") {
                Task { await exportPDF() }
            }
            .buttonStyle(.quiet)
            #endif

            Button("Save tailored resume") {
                Task { await saveSnapshot() }
            }
            .buttonStyle(.ink)
            .disabled(!hasDraftChanges)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.10, green: 0.12, blue: 0.18) : Color(red: 0.93, green: 0.95, blue: 0.99))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(colorScheme == .dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08), lineWidth: 1)
        )
    }

    private func summaryChip(title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .typography(.caption).fontWeight(.semibold)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(tint.opacity(colorScheme == .dark ? 0.95 : 0.88))
            .background(
                Capsule()
                    .fill(tint.opacity(colorScheme == .dark ? 0.2 : 0.14))
            )
            .overlay(
                Capsule()
                    .stroke(tint.opacity(0.34), lineWidth: 1)
            )
    }

    private func elapsedLabel(_ elapsed: TimeInterval) -> String {
        String(format: "+%.1fs", elapsed)
    }

    private func decisionToastView(_ toast: DecisionToast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: toast.style.icon)
                .foregroundStyle(toast.style.tint)

            Text(toast.message)
                .typography(.body)
                .foregroundStyle(.primary)

            Spacer()

            if toast.showsUndo {
                Button("Undo") {
                    undoLastDecision()
                }
                .buttonStyle(.quiet)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(red: 0.11, green: 0.13, blue: 0.18) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.12), radius: 10, y: 3)
    }

    private func decisionStatus(for patch: ResumePatch) -> PatchDecisionStatus? {
        if acceptedPatchIDs.contains(patch.id) {
            return .accepted
        }
        if rejectedPatchIDs.contains(patch.id) {
            return .rejected
        }
        return nil
    }

    private func applyPatchDecision(_ action: PatchDecisionAction, for patch: ResumePatch) {
        let snapshot = DecisionSnapshot(
            acceptedPatchIDs: acceptedPatchIDs,
            rejectedPatchIDs: rejectedPatchIDs
        )

        switch action {
        case .accept:
            acceptedPatchIDs.insert(patch.id)
            rejectedPatchIDs.remove(patch.id)
            collapsedPatchIDs.insert(patch.id)
            refreshEditedJSON()
            publishUnsavedChangesState()
            presentDecisionToast(
                message: "Accepted \(patch.path). Draft JSON updated.",
                style: .success,
                showsUndo: true,
                snapshot: snapshot
            )
        case .reject:
            rejectedPatchIDs.insert(patch.id)
            acceptedPatchIDs.remove(patch.id)
            collapsedPatchIDs.insert(patch.id)
            refreshEditedJSON()
            publishUnsavedChangesState()
            presentDecisionToast(
                message: "Rejected \(patch.path). Draft JSON updated.",
                style: .neutral,
                showsUndo: true,
                snapshot: snapshot
            )
        }
    }

    private func openCustomInstruction(for patch: ResumePatch) {
        customInstructionText = ""
        selectedPatchForRefinement = patch
    }

    private func closeCustomInstructionSheet() {
        selectedPatchForRefinement = nil
        customInstructionText = ""
    }

    private func extractSkillName(from patch: ResumePatch) -> String {
        // Try to extract the skill name from the patch's afterValue
        if case .string(let value) = patch.afterValue {
            return value
        }
        // Fallback: extract from the patch path (e.g., /skills/Languages/-)
        let components = patch.path.split(separator: "/").map(String.init)
        if components.count >= 2, components[0] == "skills" {
            return components[1]
        }
        return ""
    }

    private func submitCustomInstruction(for patch: ResumePatch) {
        let instruction = customInstructionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { return }
        Task { await refinePatchSuggestion(patch, with: instruction) }
    }

    @MainActor
    private func refinePatchSuggestion(_ patch: ResumePatch, with instruction: String) async {
        guard let masterRevision,
              let jobDescription = application.jobDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
              !jobDescription.isEmpty
        else {
            actionError = "Could not refine suggestion because resume or job description is missing."
            return
        }

        guard patches.contains(where: { $0.id == patch.id }) else {
            actionError = "This suggestion is no longer available. Please generate suggestions again."
            return
        }

        isSubmittingCustomInstruction = true
        refiningPatchID = patch.id
        let requestStartedAt = Date()
        defer {
            isSubmittingCustomInstruction = false
            refiningPatchID = nil
        }

        do {
            let provider = settingsViewModel.selectedAIProvider
            let model = settingsViewModel.preferredModel(for: provider)
            let result = try await settingsViewModel.withAPIKeyWaterfall(for: provider) { apiKey in
                try await ResumeTailoringService.revisePatch(
                    provider: provider,
                    apiKey: apiKey,
                    model: model,
                    resumeJSON: masterRevision.rawJSON,
                    company: application.companyName,
                    role: application.role,
                    jobDescription: jobDescription,
                    selectedPatch: patch,
                    userInstruction: instruction
                )
            }

            try applyRefinedPatchResult(
                result,
                replacing: patch,
                originalJSON: masterRevision.rawJSON
            )
            closeCustomInstructionSheet()

            recordTailoringUsage(
                provider: provider,
                model: model,
                usage: result.usage,
                status: .succeeded,
                startedAt: requestStartedAt,
                errorMessage: nil
            )
        } catch let keyError as SettingsViewModel.APIKeyValidationError {
            actionError = keyError.localizedDescription
            let provider = settingsViewModel.selectedAIProvider
            let model = settingsViewModel.preferredModel(for: provider)
            recordTailoringUsage(
                provider: provider,
                model: model,
                usage: nil,
                status: .failed,
                startedAt: requestStartedAt,
                errorMessage: keyError.localizedDescription
            )
        } catch {
            actionError = error.localizedDescription
            let provider = settingsViewModel.selectedAIProvider
            let model = settingsViewModel.preferredModel(for: provider)
            recordTailoringUsage(
                provider: provider,
                model: model,
                usage: nil,
                status: .failed,
                startedAt: requestStartedAt,
                errorMessage: error.localizedDescription
            )
        }
    }

    private func applyRefinedPatchResult(
        _ result: ResumeTailoringResult,
        replacing originalPatch: ResumePatch,
        originalJSON: String
    ) throws {
        let validation = try ResumePatchSafetyValidator.validate(
            patches: result.patches,
            originalJSON: originalJSON
        )

        if let rejection = validation.rejected.first {
            safetyRejections.insert(rejection, at: 0)
            throw AIServiceError.parsingError("Custom instruction was rejected by safety checks: \(rejection.reason)")
        }

        guard validation.accepted.count == 1,
              let updatedPatch = validation.accepted.first else {
            throw AIServiceError.parsingError("Custom instruction response did not produce exactly one valid patch.")
        }

        guard let patchIndex = patches.firstIndex(where: { $0.id == originalPatch.id }) else {
            throw AIServiceError.parsingError("Suggestion changed while refining. Please retry.")
        }

        patches[patchIndex] = updatedPatch
        acceptedPatchIDs.remove(originalPatch.id)
        rejectedPatchIDs.remove(originalPatch.id)
        collapsedPatchIDs.remove(originalPatch.id)
        collapsedPatchIDs.remove(updatedPatch.id)

        refreshEditedJSON()
        publishUnsavedChangesState()
        presentDecisionToast(
            message: "Updated \(updatedPatch.path). Review and accept or reject.",
            style: .neutral,
            showsUndo: false,
            snapshot: nil
        )
    }

    private func undoLastDecision() {
        guard let lastDecisionSnapshot else { return }
        acceptedPatchIDs = lastDecisionSnapshot.acceptedPatchIDs
        rejectedPatchIDs = lastDecisionSnapshot.rejectedPatchIDs
        refreshEditedJSON()
        publishUnsavedChangesState()
        presentDecisionToast(
            message: "Undid last decision.",
            style: .neutral,
            showsUndo: false,
            snapshot: nil
        )
    }

    private func presentDecisionToast(
        message: String,
        style: ToastStyle,
        showsUndo: Bool,
        snapshot: DecisionSnapshot?
    ) {
        toastDismissTask?.cancel()
        lastDecisionSnapshot = snapshot

        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
            decisionToast = DecisionToast(
                message: message,
                style: style,
                showsUndo: showsUndo
            )
        }

        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.2)) {
                    decisionToast = nil
                }
                lastDecisionSnapshot = nil
            }
        }
    }

    private func runPreflight() {
        do {
            masterRevision = try ResumeStoreService.currentMasterRevision(in: modelContext)
            guard masterRevision != nil else {
                preflightError = "Save a master resume in the Resume section before tailoring."
                return
            }
        } catch {
            preflightError = error.localizedDescription
            return
        }

        guard let masterRevision else {
            preflightError = "Save a master resume in the Resume section before tailoring."
            return
        }

        resetDraftState(baseJSON: masterRevision.rawJSON)

        if case .atsQuickFixes = mode {
            preflightError = nil
            loadSeededPatches(
                seededPatches,
                from: masterRevision.rawJSON,
                emptyMessage: "Pipeline could not build any safe deterministic ATS quick fixes for this resume."
            )
            return
        }

        if case .skillAddition = mode {
            preflightError = nil
            loadSeededSkillAdditionPatches()
            return
        }

        if case .standard = mode, loadBatchProposalIfPresent(masterRevision: masterRevision) {
            preflightError = nil
            return
        }

        guard let jd = application.jobDescription,
              !jd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            preflightError = "This job is missing a job description. Add one in Edit Application before tailoring."
            return
        }

        let provider = settingsViewModel.selectedAIProvider
        let model = settingsViewModel.preferredModel(for: provider)

        if model.isEmpty {
            preflightError = "No compatible AI model configured. Please check Settings."
            return
        }

        do {
            let keys = try settingsViewModel.apiKeys(for: provider)
            if keys.isEmpty {
                preflightError = "No API key configured for \(provider.rawValue)."
                return
            }
        } catch {
            preflightError = "Could not read API key for \(provider.rawValue)."
            return
        }

        preflightError = nil
    }

    private func triggerInitialGenerationIfNeeded() {
        guard !hasTriggeredInitialGeneration, preflightError == nil else { return }
        if case .atsQuickFixes = mode { return }
        if case .skillAddition = mode { return }
        if isReviewingBatchProposal || batchProposalNotice != nil { return }
        hasTriggeredInitialGeneration = true
        Task { await generateSuggestions() }
    }

    /// Loads a stored batch-prep proposal; returns true when it replaces initial generation.
    private func loadBatchProposalIfPresent(masterRevision: ResumeMasterRevision) -> Bool {
        guard application.pendingTailoringProposalJSON != nil else { return false }

        guard let proposal = application.pendingTailoringProposal,
              proposal.isFresh(
                currentMasterRevisionID: masterRevision.id,
                currentDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application)
              ) else {
            clearStoredBatchProposal()
            batchProposalNotice = "Proposal is outdated — regenerate"
            return true
        }

        isReviewingBatchProposal = true
        loadSeededPatches(
            proposal.result.patches,
            from: masterRevision.rawJSON,
            emptyMessage: "None of the batch prep resume changes pass safety checks for the current master resume."
        )
        sectionGaps = proposal.result.sectionGaps
        return true
    }

    private func clearStoredBatchProposal() {
        application.clearPendingTailoringProposal()
        do {
            try modelContext.save()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func discardBatchProposal() {
        clearStoredBatchProposal()
        isReviewingBatchProposal = false
        batchProposalNotice = "Proposal discarded."
        if let masterRevision {
            resetDraftState(baseJSON: masterRevision.rawJSON)
        }
    }

    private func regenerateFromBatchProposal() {
        clearStoredBatchProposal()
        isReviewingBatchProposal = false
        batchProposalNotice = nil
        runPreflight()
        triggerInitialGenerationIfNeeded()
    }

    private func resetDraftState(baseJSON: String) {
        editedJSON = baseJSON
        patches = []
        sectionGaps = []
        safetyRejections = []
        acceptedPatchIDs = []
        rejectedPatchIDs = []
        lastPersistedJSON = editedJSON
        lastPersistedAcceptedPatchIDs = []
        lastPersistedRejectedPatchIDs = []
        collapsedPatchIDs = []
        generationTimeline = []
        generationStartedAt = nil
        latestGenerationUsage = nil
        simulatedReasoningTask?.cancel()
        simulatedReasoningTask = nil
        decisionToast = nil
        lastDecisionSnapshot = nil
        toastDismissTask?.cancel()
        publishUnsavedChangesState()
    }

    private func loadSeededPatches(_ candidatePatches: [ResumePatch], from originalJSON: String, emptyMessage: String) {
        do {
            let validation = try ResumePatchSafetyValidator.validate(
                patches: candidatePatches,
                originalJSON: originalJSON
            )
            patches = validation.accepted
            safetyRejections = validation.rejected
            refreshEditedJSON()
            lastPersistedJSON = editedJSON
            if patches.isEmpty && !candidatePatches.isEmpty {
                actionError = emptyMessage
            }
            publishUnsavedChangesState()
        } catch {
            preflightError = error.localizedDescription
        }
    }

    private func loadSeededSkillAdditionPatches() {
        // Skill addition patches come pre-validated by SkillAdditionPatchBuilder (two-phase validation).
        // Simply load them as accepted patches for review.
        patches = seededPatches
        refreshEditedJSON()
        lastPersistedJSON = editedJSON
        publishUnsavedChangesState()
    }

    private func closeTailoringView() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func requestClose() {
        if hasDraftChanges {
            showingDiscardChangesConfirmation = true
            return
        }
        closeTailoringView()
    }

    private func publishUnsavedChangesState() {
        onUnsavedChangesChanged?(hasDraftChanges)
    }

    @MainActor
    private func beginGenerationTimeline() {
        generationStartedAt = Date()
        generationTimeline = [
            GenerationTimelineEntry(
                title: "Starting tailoring run",
                detail: "Preparing prompts and validating inputs.",
                timestamp: Date(),
                state: .inProgress
            )
        ]
    }

    @MainActor
    private func markInProgressTimelineEntriesCompleted() {
        for index in generationTimeline.indices where generationTimeline[index].state == .inProgress {
            generationTimeline[index].state = .completed
        }
    }

    @MainActor
    private func appendTimeline(
        title: String,
        detail: String? = nil,
        state: GenerationTimelineState
    ) {
        generationTimeline.append(
            GenerationTimelineEntry(
                title: title,
                detail: detail,
                timestamp: Date(),
                state: state
            )
        )

        if generationTimeline.count > 14 {
            generationTimeline.removeFirst(generationTimeline.count - 14)
        }
    }

    @MainActor
    private func handleTailoringProgress(_ event: ResumeTailoringProgressEvent) {
        switch event {
        case .started:
            beginGenerationTimeline()
        case .attemptStarted(let attempt, let isRetry):
            markInProgressTimelineEntriesCompleted()
            appendTimeline(
                title: isRetry ? "Retry attempt \(attempt)" : "Attempt \(attempt)",
                detail: isRetry ? "Running compact retry prompt." : "Sending tailoring request.",
                state: .inProgress
            )
        case .requestStarted(let provider, let model):
            appendTimeline(
                title: "Calling \(provider.rawValue)",
                detail: "Model \(model)",
                state: .inProgress
            )
        case .responseReceived(let characters, let usage):
            markInProgressTimelineEntriesCompleted()
            latestGenerationUsage = usage
            appendTimeline(
                title: "Model response received",
                detail: responseDetail(characters: characters, usage: usage),
                state: .completed
            )
        case .parsingStarted:
            appendTimeline(
                title: "Parsing structured patches",
                detail: "Validating model JSON payload.",
                state: .inProgress
            )
        case .retryScheduled(let reason):
            markInProgressTimelineEntriesCompleted()
            appendTimeline(
                title: "Retry scheduled",
                detail: reason,
                state: .info
            )
        case .completed(let patchCount, let sectionGapCount, let usage):
            markInProgressTimelineEntriesCompleted()
            latestGenerationUsage = usage
            appendTimeline(
                title: "Suggestions ready",
                detail: "Patches: \(patchCount), gaps: \(sectionGapCount)\(usageSuffix(usage))",
                state: .completed
            )
        case .failed(let message):
            markInProgressTimelineEntriesCompleted()
            appendTimeline(
                title: "Tailoring failed",
                detail: message,
                state: .failed
            )
        }
    }

    private func responseDetail(characters: Int, usage: AIUsageMetrics?) -> String {
        var detail = "\(characters) chars received."
        if let usage {
            let promptTokens = usage.promptTokens ?? 0
            let completionTokens = usage.completionTokens ?? 0
            let totalTokens = usage.totalTokens ?? (promptTokens + completionTokens)
            detail += " Tokens \(totalTokens) (in \(promptTokens), out \(completionTokens))."
        }
        return detail
    }

    private func usageSuffix(_ usage: AIUsageMetrics?) -> String {
        guard let usage else { return "" }
        let promptTokens = usage.promptTokens ?? 0
        let completionTokens = usage.completionTokens ?? 0
        let totalTokens = usage.totalTokens ?? (promptTokens + completionTokens)
        return ", tokens: \(totalTokens)"
    }

    @MainActor
    private func startSimulatedReasoningFeed(
        resumeJSON: String,
        jobDescription: String
    ) {
        simulatedReasoningTask?.cancel()
        let messages = buildSimulatedReasoningMessages(
            resumeJSON: resumeJSON,
            jobDescription: jobDescription
        )
        guard !messages.isEmpty else { return }

        simulatedReasoningTask = Task {
            for message in messages {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    appendTimeline(
                        title: message.title,
                        detail: message.detail,
                        state: .info
                    )
                }
                try? await Task.sleep(nanoseconds: 1_300_000_000)
            }
        }
    }

    private func buildSimulatedReasoningMessages(
        resumeJSON: String,
        jobDescription: String
    ) -> [SimulatedReasoningMessage] {
        var messages: [SimulatedReasoningMessage] = []
        let resumeSchema = try? ResumeSchemaValidator.validate(jsonText: resumeJSON).schema

        let jdKeywords = topKeywords(from: jobDescription, limit: 12)

        if let summary = resumeSchema?.summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let summaryKeywords = topKeywords(from: summary, limit: 4)
            messages.append(
                SimulatedReasoningMessage(
                    title: "Now comparing Summary section",
                    detail: summaryKeywords.isEmpty
                        ? "Checking whether summary aligns with the role expectations."
                        : "Summary currently emphasizes: \(summaryKeywords.joined(separator: ", "))."
                )
            )
        } else {
            messages.append(
                SimulatedReasoningMessage(
                    title: "Now comparing Summary section",
                    detail: "No summary found in resume. Looking for strong evidence in experience/projects."
                )
            )
        }

        let experienceEntries = Array((resumeSchema?.experience ?? []).prefix(2))
        if experienceEntries.isEmpty {
            messages.append(
                SimulatedReasoningMessage(
                    title: "Now comparing Experience section",
                    detail: "No experience entries found. Tailoring will rely on projects and skills."
                )
            )
        } else {
            for entry in experienceEntries {
                let evidenceText = entry.responsibilities.joined(separator: " ")
                let evidenceKeywords = topKeywords(from: evidenceText, limit: 4)
                let label = entry.company.trimmingCharacters(in: .whitespacesAndNewlines)
                let companyLabel = label.isEmpty ? entry.title : label
                messages.append(
                    SimulatedReasoningMessage(
                        title: "Now comparing Experience - \(companyLabel)",
                        detail: evidenceKeywords.isEmpty
                            ? "Role: \(entry.title). Searching for matching evidence."
                            : "Role: \(entry.title). Resume evidence: \(evidenceKeywords.joined(separator: ", "))."
                    )
                )
            }
        }

        let skillValues = Array((resumeSchema?.skills ?? [:]).values).flatMap { $0 }
        let skillJoined = skillValues.joined(separator: " ")
        let skillKeywords = topKeywords(from: skillJoined, limit: 5)
        messages.append(
            SimulatedReasoningMessage(
                title: "Now comparing Skills section",
                detail: skillKeywords.isEmpty
                    ? "No explicit skill list found. Using projects/experience terminology instead."
                    : "Resume skills include: \(skillKeywords.joined(separator: ", "))."
            )
        )

        var resumeCorpus = ""
        if let summary = resumeSchema?.summary {
            resumeCorpus.append(" \(summary)")
        }
        for entry in (resumeSchema?.experience ?? []) {
            resumeCorpus.append(" \(entry.title) \(entry.company) \(entry.responsibilities.joined(separator: " "))")
        }
        for project in (resumeSchema?.projects ?? []) {
            resumeCorpus.append(" \(project.name) \(project.technologies.joined(separator: " ")) \(project.description.joined(separator: " "))")
        }
        resumeCorpus.append(" \(skillJoined)")

        let resumeKeywords = topKeywords(from: resumeCorpus, limit: 30)
        let resumeSet = Set(resumeKeywords.map { $0.lowercased() })

        let matching = jdKeywords.filter { resumeSet.contains($0.lowercased()) }
        let missing = jdKeywords.filter { !resumeSet.contains($0.lowercased()) }

        if !matching.isEmpty {
            messages.append(
                SimulatedReasoningMessage(
                    title: "The user has \(matching.prefix(4).joined(separator: ", "))",
                    detail: "Found overlap between resume and job description requirements."
                )
            )
        } else {
            messages.append(
                SimulatedReasoningMessage(
                    title: "Current resume evidence has limited keyword overlap",
                    detail: "Will prioritize extracting stronger role-specific terms from the JD."
                )
            )
        }

        if !missing.isEmpty {
            messages.append(
                SimulatedReasoningMessage(
                    title: "But job description requires \(missing.prefix(4).joined(separator: ", "))",
                    detail: "Tailoring will focus on phrasing updates using existing resume evidence."
                )
            )
        } else {
            messages.append(
                SimulatedReasoningMessage(
                    title: "Most core JD terms already appear in the resume",
                    detail: "Tailoring likely focuses on prioritization and section emphasis."
                )
            )
        }

        return messages
    }

    private func topKeywords(from text: String, limit: Int) -> [String] {
        let tokens = text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { token in
                token.count >= 3 && !resumeStopWords.contains(token)
            }

        guard !tokens.isEmpty else { return [] }

        var frequency: [String: Int] = [:]
        for token in tokens {
            frequency[token, default: 0] += 1
        }

        return frequency
            .sorted { lhs, rhs in
                if lhs.value == rhs.value {
                    return lhs.key < rhs.key
                }
                return lhs.value > rhs.value
            }
            .prefix(limit)
            .map { $0.key }
    }

    private var resumeStopWords: Set<String> {
        [
            "the", "and", "for", "with", "that", "from", "this", "are", "was", "were",
            "have", "has", "had", "your", "our", "their", "you", "will", "can", "into",
            "across", "through", "within", "about", "role", "team", "work", "using",
            "build", "built", "developed", "experience", "summary", "skills", "section",
            "job", "description", "company", "candidate", "required", "preferred"
        ]
    }

    @MainActor
    private func generateSuggestions() async {
        guard preflightError == nil,
              let masterRevision,
              let jobDescription = application.jobDescription
        else {
            return
        }

        let requestStartedAt = Date()
        isGenerating = true
        generationStartedAt = requestStartedAt
        generationTimeline = []
        latestGenerationUsage = nil
        defer {
            isGenerating = false
            markInProgressTimelineEntriesCompleted()
            simulatedReasoningTask?.cancel()
            simulatedReasoningTask = nil
        }

        do {
            let provider = settingsViewModel.selectedAIProvider
            let model = settingsViewModel.preferredModel(for: provider)
            startSimulatedReasoningFeed(
                resumeJSON: masterRevision.rawJSON,
                jobDescription: jobDescription
            )

            let result = try await settingsViewModel.withAPIKeyWaterfall(for: provider) { apiKey in
                switch mode {
                case .standard:
                    return try await ResumeTailoringService.generateSuggestions(
                        provider: provider,
                        apiKey: apiKey,
                        model: model,
                        resumeJSON: masterRevision.rawJSON,
                        company: application.companyName,
                        role: application.role,
                        jobDescription: jobDescription,
                        onProgress: { progress in
                            Task { @MainActor in
                                handleTailoringProgress(progress)
                            }
                        }
                    )
                case .atsFixes(let context):
                    return try await ResumeTailoringService.generateATSFixSuggestions(
                        provider: provider,
                        apiKey: apiKey,
                        model: model,
                        resumeJSON: masterRevision.rawJSON,
                        company: application.companyName,
                        role: application.role,
                        jobDescription: jobDescription,
                        summary: context.summary,
                        missingKeywords: context.missingKeywords,
                        criticalFindings: context.criticalFindings,
                        warningFindings: context.warningFindings,
                        onProgress: { progress in
                            Task { @MainActor in
                                handleTailoringProgress(progress)
                            }
                        }
                    )
                case .atsQuickFixes:
                    throw AIServiceError.parsingError("ATS quick fixes are loaded locally.")
                case .skillAddition:
                    throw AIServiceError.parsingError("Skill addition patches are loaded locally.")
                }
            }

            try applyTailoringResult(result, originalJSON: masterRevision.rawJSON)
            recordTailoringUsage(
                provider: provider,
                model: model,
                usage: result.usage,
                status: .succeeded,
                startedAt: requestStartedAt,
                errorMessage: nil
            )
        } catch let keyError as SettingsViewModel.APIKeyValidationError {
            actionError = keyError.localizedDescription
            let provider = settingsViewModel.selectedAIProvider
            let model = settingsViewModel.preferredModel(for: provider)
            recordTailoringUsage(
                provider: provider,
                model: model,
                usage: latestGenerationUsage,
                status: .failed,
                startedAt: requestStartedAt,
                errorMessage: keyError.localizedDescription
            )
        } catch {
            actionError = error.localizedDescription
            let provider = settingsViewModel.selectedAIProvider
            let model = settingsViewModel.preferredModel(for: provider)
            recordTailoringUsage(
                provider: provider,
                model: model,
                usage: latestGenerationUsage,
                status: .failed,
                startedAt: requestStartedAt,
                errorMessage: error.localizedDescription
            )
        }
    }

    private func recordTailoringUsage(
        provider: AIProvider,
        model: String,
        usage: AIUsageMetrics?,
        status: AIUsageRequestStatus,
        startedAt: Date,
        errorMessage: String?
    ) {
        guard let feature = mode.usageFeature else { return }
        _ = try? AIUsageLedgerService.record(
            feature: feature,
            provider: provider,
            model: model,
            usage: usage,
            status: status,
            applicationID: application.id,
            startedAt: startedAt,
            finishedAt: Date(),
            errorMessage: errorMessage,
            in: modelContext
        )
    }

    private func applyTailoringResult(_ result: ResumeTailoringResult, originalJSON: String) throws {
        let validation = try ResumePatchSafetyValidator.validate(
            patches: result.patches,
            originalJSON: originalJSON
        )

        patches = validation.accepted
        safetyRejections = validation.rejected
        sectionGaps = result.sectionGaps
        collapsedPatchIDs = []

        acceptedPatchIDs = []
        rejectedPatchIDs = []
        refreshEditedJSON()
        lastPersistedJSON = editedJSON
        lastPersistedAcceptedPatchIDs = acceptedPatchIDs
        lastPersistedRejectedPatchIDs = rejectedPatchIDs
        decisionToast = nil
        lastDecisionSnapshot = nil
        toastDismissTask?.cancel()
        publishUnsavedChangesState()
    }

    private func refreshEditedJSON() {
        let baseJSON = masterRevision?.rawJSON
        guard let baseJSON else { return }

        do {
            editedJSON = try ResumePatchApplier.apply(
                patches: patches,
                acceptedPatchIDs: acceptedPatchIDs,
                to: baseJSON
            )
        } catch {
            editedJSON = baseJSON
        }
    }

    @MainActor
    private func saveSnapshot() async {
        do {
            let validated = try ResumeSchemaValidator.validate(jsonText: editedJSON)
            _ = try ResumeStoreService.createJobSnapshot(
                for: application,
                rawJSON: validated.normalizedJSON,
                acceptedPatchIDs: Array(acceptedPatchIDs),
                rejectedPatchIDs: Array(rejectedPatchIDs),
                sectionGaps: sectionGaps,
                sourceMasterRevisionID: masterRevision?.id,
                in: modelContext
            )
            application.clearPendingTailoringProposal()
            isReviewingBatchProposal = false
            await ATSCompatibilityCoordinator.shared.refresh(
                application: application,
                modelContext: modelContext,
                settingsViewModel: settingsViewModel,
                force: false,
                trigger: .autoSnapshot
            )
            lastPersistedJSON = validated.normalizedJSON
            lastPersistedAcceptedPatchIDs = acceptedPatchIDs
            lastPersistedRejectedPatchIDs = rejectedPatchIDs
            publishUnsavedChangesState()
            closeTailoringView()
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func exportJSON() {
        do {
            jsonDocument = try ResumeJSONExportService.makeDocument(json: editedJSON)
            exportFormat = .json
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func exportPDF() async {
        do {
            pdfDocument = try await ResumePDFExportService.makeDocument(json: editedJSON)
            exportFormat = .pdf
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }
}

private enum ResumePatchSplitDiff {
    enum TokenKind {
        case unchanged
        case removed
        case added
    }

    struct Token {
        let value: String
        let kind: TokenKind
    }

    struct Row {
        let oldLine: Int?
        let newLine: Int?
        let oldTokens: [Token]
        let newTokens: [Token]
    }

    static func makeRows(before: String, after: String) -> [Row] {
        let beforeWords = tokenize(before)
        let afterWords = tokenize(after)
        let common = longestCommonSubsequence(beforeWords, afterWords)

        var beforeTokens: [Token] = []
        var afterTokens: [Token] = []
        var beforeIndex = 0
        var afterIndex = 0

        for sharedWord in common {
            while beforeIndex < beforeWords.count && beforeWords[beforeIndex] != sharedWord {
                beforeTokens.append(Token(value: beforeWords[beforeIndex], kind: .removed))
                beforeIndex += 1
            }
            while afterIndex < afterWords.count && afterWords[afterIndex] != sharedWord {
                afterTokens.append(Token(value: afterWords[afterIndex], kind: .added))
                afterIndex += 1
            }

            if beforeIndex < beforeWords.count {
                beforeTokens.append(Token(value: beforeWords[beforeIndex], kind: .unchanged))
                beforeIndex += 1
            }
            if afterIndex < afterWords.count {
                afterTokens.append(Token(value: afterWords[afterIndex], kind: .unchanged))
                afterIndex += 1
            }
        }

        while beforeIndex < beforeWords.count {
            beforeTokens.append(Token(value: beforeWords[beforeIndex], kind: .removed))
            beforeIndex += 1
        }
        while afterIndex < afterWords.count {
            afterTokens.append(Token(value: afterWords[afterIndex], kind: .added))
            afterIndex += 1
        }

        let oldLines = wrap(tokens: beforeTokens)
        let newLines = wrap(tokens: afterTokens)
        let rowCount = max(oldLines.count, newLines.count)

        var rows: [Row] = []
        for index in 0..<rowCount {
            let oldTokens = index < oldLines.count ? oldLines[index] : []
            let newTokens = index < newLines.count ? newLines[index] : []
            rows.append(
                Row(
                    oldLine: oldTokens.isEmpty ? nil : index + 1,
                    newLine: newTokens.isEmpty ? nil : index + 1,
                    oldTokens: oldTokens,
                    newTokens: newTokens
                )
            )
        }

        return rows
    }

    private static func tokenize(_ text: String) -> [String] {
        text
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private static func wrap(tokens: [Token], maxCharacters: Int = 72) -> [[Token]] {
        guard !tokens.isEmpty else { return [] }

        var lines: [[Token]] = []
        var currentLine: [Token] = []
        var currentCount = 0

        for token in tokens {
            let tokenWidth = token.value.count + (currentLine.isEmpty ? 0 : 1)
            if !currentLine.isEmpty && currentCount + tokenWidth > maxCharacters {
                lines.append(currentLine)
                currentLine = [token]
                currentCount = token.value.count
            } else {
                currentLine.append(token)
                currentCount += tokenWidth
            }
        }

        if !currentLine.isEmpty {
            lines.append(currentLine)
        }

        return lines
    }

    private static func longestCommonSubsequence(_ lhs: [String], _ rhs: [String]) -> [String] {
        guard !lhs.isEmpty, !rhs.isEmpty else { return [] }

        let n = lhs.count
        let m = rhs.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)

        for i in 1...n {
            for j in 1...m {
                if lhs[i - 1] == rhs[j - 1] {
                    dp[i][j] = dp[i - 1][j - 1] + 1
                } else {
                    dp[i][j] = max(dp[i - 1][j], dp[i][j - 1])
                }
            }
        }

        var i = n
        var j = m
        var result: [String] = []

        while i > 0, j > 0 {
            if lhs[i - 1] == rhs[j - 1] {
                result.append(lhs[i - 1])
                i -= 1
                j -= 1
            } else if dp[i - 1][j] >= dp[i][j - 1] {
                i -= 1
            } else {
                j -= 1
            }
        }

        return result.reversed()
    }
}

struct JobResumePanel: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    @Bindable var application: JobApplication
    private let attachmentStorageService = ApplicationAttachmentStorageService()

    @State private var showingTailor = false
    @State private var showingHistory = false
    @State private var showingAttachmentImporter = false
    @State private var editorState: AttachmentEditorState?
    @State private var previewItem: AttachmentPreviewItem?
    @State private var actionError: String?
    #if os(macOS)
    @State private var tailorWindowPresenter = TailorResumeWindowPresenter()
    @State private var historySheetWidth: CGFloat = 980
    #endif

    @State private var isExportingFile = false
    @State private var exportFormat: ResumeExportFormat = .json
    @State private var jsonDocument = ResumeJSONFileDocument(text: "{}")
    @State private var pdfDocument = ResumePDFFileDocument(data: Data())

    /// Attachments in category order, the submitted resume first.
    private var orderedAttachments: [ApplicationAttachment] {
        let grouped = Dictionary(grouping: application.sortedAttachments, by: \.category)
        let ordered = ApplicationAttachmentCategory.allCases.flatMap { grouped[$0] ?? [] }
        return ordered.filter(\.isSubmittedResume) + ordered.filter { !$0.isSubmittedResume }
    }

    private var recentSnapshots: [ResumeJobSnapshot] {
        Array(application.sortedResumeSnapshots.prefix(3))
    }

    var body: some View {
        let snapshots = application.sortedResumeSnapshots

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Resume and files")
                    .typography(.headline)
                    .foregroundStyle(DesignSystem.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                let count = application.sortedAttachments.count + snapshots.count
                Text("\(count) item\(count == 1 ? "" : "s")")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink3)
            }

            if application.sortedAttachments.isEmpty, snapshots.isEmpty {
                Text("No documents, links, notes, or tailored resumes attached to this job yet.")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(orderedAttachments.enumerated()), id: \.element.id) { index, attachment in
                        if index > 0 { Hairline() }
                        attachmentRow(attachment)
                    }
                    ForEach(Array(recentSnapshots.enumerated()), id: \.element.id) { index, snapshot in
                        if index > 0 || !orderedAttachments.isEmpty { Hairline() }
                        snapshotSummaryRow(snapshot)
                    }
                }
                .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
                if snapshots.count > recentSnapshots.count {
                    Text("\(snapshots.count - recentSnapshots.count) more resume versions in History.")
                        .typography(.caption)
                        .foregroundStyle(DesignSystem.Colors.ink3)
                        .padding(.horizontal, 4)
                }
            }

            HStack(spacing: DesignSystem.Spacing.sm) {
                Text("Add").typography(.footnote).foregroundStyle(DesignSystem.Colors.ink3)
                Button { showingAttachmentImporter = true } label: {
                    HStack(spacing: 6) { Icon(.resume, size: 16); Text("File") }
                }
                .buttonStyle(ChipButtonStyle(isOn: false))
                .accessibilityIdentifier("add-file")
                Button { editorState = .newLink() } label: {
                    HStack(spacing: 6) { Icon(.link, size: 16); Text("Link") }
                }
                .buttonStyle(ChipButtonStyle(isOn: false))
                .accessibilityIdentifier("add-link")
                Button { editorState = .newNote() } label: {
                    HStack(spacing: 6) { Icon(.note, size: 16); Text("Note") }
                }
                .buttonStyle(ChipButtonStyle(isOn: false))
                .accessibilityIdentifier("add-note")
            }

            HStack(spacing: DesignSystem.Spacing.sm) {
                Button {
                    #if os(macOS)
                    presentTailorWindow()
                    #else
                    showingTailor = true
                    #endif
                } label: {
                    HStack(spacing: 6) { Icon(.ai, size: 16); Text("Tailor resume") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.ink)
                .accessibilityIdentifier("Tailor Resume")
                Button {
                    openHistory()
                } label: {
                    HStack(spacing: 6) { Icon(.history, size: 16); Text("History") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.quiet)
                .accessibilityIdentifier("History")
            }
        }
        .fileImporter(
            isPresented: $showingAttachmentImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            importAttachmentFile(result)
        }
        .sheet(item: $editorState) { state in
            AttachmentEditorView(state: state) { saveState in
                saveAttachmentEditorState(saveState)
            }
        }
        .sheet(item: $previewItem) { item in
            AttachmentPreviewSheet(item: item)
        }
        .sheet(isPresented: $showingTailor) {
            ResumeTailoringView(application: application)
        }
        .sheet(isPresented: $showingHistory) {
            ResumeJobSnapshotHistoryView(application: application)
#if os(macOS)
                .frame(
                    minWidth: historySheetWidth,
                    idealWidth: historySheetWidth,
                    maxWidth: historySheetWidth,
                    minHeight: 620
                )
#endif
        }
        .resumeFileExporter(
            isPresented: $isExportingFile,
            format: exportFormat,
            jsonDocument: jsonDocument,
            pdfDocument: pdfDocument,
            defaultFilename: ResumeExportFilename.make(companyName: application.companyName)
        )
        .alert("Resume action failed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Unknown error")
        }
    }

#if os(macOS)
    @MainActor
    private func presentTailorWindow() {
        tailorWindowPresenter.present(
            application: application,
            modelContainer: modelContext.container
        )
    }

    private func preferredHistorySheetWidth() -> CGFloat {
        let windowWidth = NSApp.keyWindow?.frame.width ?? NSApp.mainWindow?.frame.width ?? 1220
        let targetWidth = windowWidth * 0.8
        return max(920, min(targetWidth, 1680))
    }
#endif

    private func attachmentRow(_ attachment: ApplicationAttachment) -> some View {
        CardRow {
            Icon(icon(for: attachment)).foregroundStyle(DesignSystem.Colors.ink)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(attachment.resolvedTitle)
                        .typography(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(DesignSystem.Colors.ink)
                        .lineLimit(1)
                    if attachment.isSubmittedResume {
                        Text("Submitted")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DesignSystem.Colors.onInk)
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background(DesignSystem.Colors.ink, in: Capsule())
                            .fixedSize()
                    }
                }
                Text(attachmentSubtitle(attachment))
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .lineLimit(1)
                if !attachment.tags.isEmpty {
                    Text(attachment.tags.joined(separator: " · "))
                        .typography(.caption)
                        .foregroundStyle(DesignSystem.Colors.ink3)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                if attachment.kind == .file {
                    if isPreviewable(attachment) {
                        Button("Preview") { previewAttachment(attachment) }
                    }
                    Button("Open") { openAttachment(attachment) }
                    if attachment.category == .resume && !attachment.isSubmittedResume {
                        Button("Mark as Submitted Resume") { markSubmittedResume(attachment) }
                    }
                } else if attachment.kind == .link {
                    Button("Open link") { openAttachment(attachment) }
                }
                Button("Edit") { editorState = .edit(attachment) }
                Button("Delete", role: .destructive) { deleteAttachment(attachment) }
            } label: {
                rowMenuLabel
            }
            .rowMenuStyle()
            .accessibilityLabel("More for \(attachment.resolvedTitle)")
        }
    }

    private var rowMenuLabel: some View {
        Icon(.more, size: 18)
            .foregroundStyle(DesignSystem.Colors.ink2)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .padding(.vertical, -8)
            .padding(.trailing, -10)
    }

    private func icon(for attachment: ApplicationAttachment) -> AppIcon {
        switch attachment.kind {
        case .file: .resume
        case .link: .link
        case .note: .note
        }
    }

    private func snapshotSummaryRow(_ snapshot: ResumeJobSnapshot) -> some View {
        CardRow {
            Icon(.resume).foregroundStyle(DesignSystem.Colors.ink)
            VStack(alignment: .leading, spacing: 2) {
                Text("Resume")
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink)
                Text("Tailored for \(application.companyName) · \(snapshot.createdAt.formatted(.dateTime.day().month(.abbreviated))) · \(snapshot.acceptedPatchIDs.count) accepted, \(snapshot.rejectedPatchIDs.count) rejected")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button("Compare and export in History") { openHistory() }
            } label: {
                rowMenuLabel
            }
            .rowMenuStyle()
            .accessibilityLabel("More for the resume tailored on \(snapshot.createdAt.formatted(date: .abbreviated, time: .omitted))")
        }
    }

    private func openHistory() {
#if os(macOS)
        historySheetWidth = preferredHistorySheetWidth()
#endif
        showingHistory = true
    }

    private func deleteSnapshot(_ snapshot: ResumeJobSnapshot) {
        do {
            try ResumeStoreService.deleteJobSnapshot(snapshot, in: modelContext)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func exportJSON(_ snapshot: ResumeJobSnapshot) {
        do {
            jsonDocument = try ResumeJSONExportService.makeDocument(json: snapshot.rawJSON)
            exportFormat = .json
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func exportPDF(_ snapshot: ResumeJobSnapshot) async {
        do {
            pdfDocument = try await ResumePDFExportService.makeDocument(json: snapshot.rawJSON)
            exportFormat = .pdf
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func deleteAttachment(_ attachment: ApplicationAttachment) {
        do {
            try attachmentStorageService.deleteAttachment(
                attachment,
                from: application,
                in: modelContext
            )
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func markSubmittedResume(_ attachment: ApplicationAttachment) {
        do {
            try attachmentStorageService.ensureSingleSubmittedResume(
                current: attachment,
                in: application,
                context: modelContext
            )
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func saveAttachmentEditorState(_ state: AttachmentEditorState) {
        do {
            let tags = attachmentTags(from: state.tagsText)
            if let attachment = state.attachment {
                try attachmentStorageService.updateMetadata(
                    for: attachment,
                    title: state.title,
                    category: state.category,
                    tags: tags,
                    description: state.description.isEmpty ? nil : state.description,
                    urlString: state.kind == .link ? state.urlString : nil,
                    noteBody: state.kind == .note ? state.noteBody : nil,
                    isSubmittedResume: state.kind == .file ? state.isSubmittedResume : false,
                    in: application,
                    context: modelContext
                )
            } else {
                switch state.kind {
                case .link:
                    _ = try attachmentStorageService.createLinkAttachment(
                        title: state.title,
                        urlString: state.urlString,
                        category: state.category,
                        tags: tags,
                        description: state.description.isEmpty ? nil : state.description,
                        for: application,
                        in: modelContext
                    )
                case .note:
                    _ = try attachmentStorageService.createNoteAttachment(
                        title: state.title,
                        body: state.noteBody,
                        category: state.category,
                        tags: tags,
                        description: state.description.isEmpty ? nil : state.description,
                        for: application,
                        in: modelContext
                    )
                case .file:
                    break
                }
            }
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func importAttachmentFile(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer {
                if access {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            _ = try attachmentStorageService.createFileAttachment(
                from: url,
                category: .other,
                for: application,
                in: modelContext
            )
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func previewAttachment(_ attachment: ApplicationAttachment) {
        do {
            let url = try attachmentStorageService.managedFileURL(for: attachment)
            previewItem = AttachmentPreviewItem(
                id: attachment.id,
                title: attachment.resolvedTitle,
                url: url,
                contentType: attachment.contentType
            )
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func openAttachment(_ attachment: ApplicationAttachment) {
        do {
            switch attachment.kind {
            case .file:
                let url = try attachmentStorageService.managedFileURL(for: attachment)
                openSystemURL(url)
            case .link:
                if let url = attachment.normalizedExternalURL {
                    openURL(url)
                }
            case .note:
                editorState = .edit(attachment)
            }
        } catch {
            actionError = error.localizedDescription
        }
    }

    /// "File · Resume · 120 KB · added 20 Nov", "Link · host/path", "Note · added 27 Nov".
    private func attachmentSubtitle(_ attachment: ApplicationAttachment) -> String {
        let added = "added " + attachment.createdAt.formatted(.dateTime.day().month(.abbreviated))
        let category = [.other, .link, .note].contains(attachment.category) ? nil : attachment.category.displayName
        switch attachment.kind {
        case .file:
            let size = attachment.fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            return ["File", category, size, added].compactMap { $0 }.joined(separator: " · ")
        case .link:
            let url = attachment.normalizedExternalURL
            let place = url.map { ($0.host() ?? "") + ($0.path() == "/" ? "" : $0.path()) } ?? "Web link"
            return ["Link", category, place].compactMap { $0 }.joined(separator: " · ")
        case .note:
            let body = attachment.noteBody?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            return ["Note", category, body?.isEmpty == false ? body : added].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private func isPreviewable(_ attachment: ApplicationAttachment) -> Bool {
        guard attachment.kind == .file else { return false }
        if let contentType = attachment.contentType,
           let type = UTType(contentType) {
            return type.conforms(to: .pdf) || type.conforms(to: .image)
        }

        if let filename = attachment.originalFilename,
           let type = UTType(filenameExtension: URL(fileURLWithPath: filename).pathExtension) {
            return type.conforms(to: .pdf) || type.conforms(to: .image)
        }

        return false
    }

    private func openSystemURL(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        openURL(url)
        #endif
    }
}

private extension View {
    @ViewBuilder
    func rowMenuStyle() -> some View {
        #if os(macOS)
        self.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        #else
        self
        #endif
    }
}

struct ResumeJobSnapshotHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Bindable var application: JobApplication
    private let attachmentStorageService = ApplicationAttachmentStorageService()

    @State private var actionError: String?
    @State private var expandedSnapshotIDs: Set<UUID> = []
    @State private var isExportingFile = false
    @State private var exportFormat: ResumeExportFormat = .json
    @State private var jsonDocument = ResumeJSONFileDocument(text: "{}")
    @State private var pdfDocument = ResumePDFFileDocument(data: Data())

    private var snapshots: [ResumeJobSnapshot] {
        application.sortedResumeSnapshots
    }

    var body: some View {
        NavigationStack {
            Group {
                if snapshots.isEmpty {
                    ContentUnavailableView(
                        "No resume versions",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Tailor and save a resume to create version history for this job.")
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("\(snapshots.count) snapshot\(snapshots.count == 1 ? "" : "s")")
                                .typography(.caption)
                                .foregroundStyle(DesignSystem.Colors.ink2)

                            ForEach(snapshots) { snapshot in
                                snapshotCard(snapshot)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Resume version history")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .resumeFileExporter(
            isPresented: $isExportingFile,
            format: exportFormat,
            jsonDocument: jsonDocument,
            pdfDocument: pdfDocument,
            defaultFilename: ResumeExportFilename.make(companyName: application.companyName)
        )
        .alert("History action failed", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Unknown error")
        }
    }

    private func snapshotCard(_ snapshot: ResumeJobSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(snapshot.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .typography(.headline)
                    .fontWeight(.semibold)

                if snapshots.first?.id == snapshot.id {
                    Text("Latest")
                        .typography(.caption).fontWeight(.semibold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(DesignSystem.Colors.ink.opacity(0.2)))
                }

                Spacer()

                Button {
                    toggleDiff(for: snapshot)
                } label: {
                    Label(
                        expandedSnapshotIDs.contains(snapshot.id) ? "Hide diff" : "Show diff",
                        systemImage: expandedSnapshotIDs.contains(snapshot.id) ? "chevron.up.circle.fill" : "chevron.down.circle.fill"
                    )
                    .typography(.body).fontWeight(.medium)
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Accepted: \(snapshot.acceptedPatchIDs.count)  Rejected: \(snapshot.rejectedPatchIDs.count)")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)

                if !snapshot.sectionGaps.isEmpty {
                    Text("Coverage gaps: \(snapshot.sectionGaps.count)")
                        .typography(.caption)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }
            }

            HStack(spacing: 12) {
                Button("Export JSON") {
                    exportJSON(snapshot)
                }
                .buttonStyle(.quiet)

                #if os(macOS)
                Button("Export PDF") {
                    Task { await exportPDF(snapshot) }
                }
                .buttonStyle(.quiet)
                #endif

                Button("Use as Submitted Resume") {
                    Task { await useSnapshotAsSubmittedResume(snapshot) }
                }
                .buttonStyle(.ink)

                Spacer()

                Button("Delete", role: .destructive) {
                    deleteSnapshot(snapshot)
                }
                .buttonStyle(.quiet)
            }
            .controlSize(.large)

            if expandedSnapshotIDs.contains(snapshot.id) {
                diffSection(for: snapshot)
            }
        }
        .padding(16)
        .appCard(cornerRadius: 12, elevated: true, shadow: false)
    }

    private func deleteSnapshot(_ snapshot: ResumeJobSnapshot) {
        do {
            try ResumeStoreService.deleteJobSnapshot(snapshot, in: modelContext)
            expandedSnapshotIDs.remove(snapshot.id)
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func exportJSON(_ snapshot: ResumeJobSnapshot) {
        do {
            jsonDocument = try ResumeJSONExportService.makeDocument(json: snapshot.rawJSON)
            exportFormat = .json
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func exportPDF(_ snapshot: ResumeJobSnapshot) async {
        do {
            pdfDocument = try await ResumePDFExportService.makeDocument(json: snapshot.rawJSON)
            exportFormat = .pdf
            isExportingFile = true
        } catch {
            actionError = error.localizedDescription
        }
    }

    @MainActor
    private func useSnapshotAsSubmittedResume(_ snapshot: ResumeJobSnapshot) async {
        do {
            let document = try await ResumePDFExportService.makeDocument(json: snapshot.rawJSON)
            let filename = "\(ResumeExportFilename.make(companyName: application.companyName)).pdf"
            _ = try attachmentStorageService.createManagedFileAttachment(
                data: document.data,
                preferredFilename: filename,
                title: "Submitted resume",
                contentType: UTType.pdf.identifier,
                category: .resume,
                tags: [],
                isSubmittedResume: true,
                for: application,
                in: modelContext
            )
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func toggleDiff(for snapshot: ResumeJobSnapshot) {
        if expandedSnapshotIDs.contains(snapshot.id) {
            expandedSnapshotIDs.remove(snapshot.id)
        } else {
            expandedSnapshotIDs.insert(snapshot.id)
        }
    }

    private func diffSection(for snapshot: ResumeJobSnapshot) -> some View {
        Group {
            if let previous = previousSnapshot(for: snapshot) {
                let diff = ResumeRevisionDiffService.diff(from: previous.rawJSON, to: snapshot.rawJSON)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Diff vs \(previous.createdAt.formatted(date: .abbreviated, time: .shortened))")
                            .typography(.caption)
                            .foregroundStyle(DesignSystem.Colors.ink2)

                        Spacer()

                        Text("+\(diff.addedLineCount)  -\(diff.removedLineCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(DesignSystem.Colors.ink2)
                    }

                    if diff.hasChanges {
                        ForEach(Array(diff.hunks.enumerated()), id: \.offset) { _, hunk in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(hunk.header)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(DesignSystem.Colors.ink2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(DesignSystem.Colors.ink2.opacity(0.12))

                                ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                                    diffLineRow(line)
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(DesignSystem.Colors.ink2.opacity(0.2), lineWidth: 1)
                            )
                        }
                    } else {
                        Text("No content changes in this revision.")
                            .typography(.caption)
                            .foregroundStyle(DesignSystem.Colors.ink2)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(DesignSystem.Colors.ink2.opacity(0.07))
                )
            } else {
                Text("No previous version to compare.")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(DesignSystem.Colors.ink2.opacity(0.08))
                    )
            }
        }
    }

    private func previousSnapshot(for snapshot: ResumeJobSnapshot) -> ResumeJobSnapshot? {
        guard let index = snapshots.firstIndex(where: { $0.id == snapshot.id }) else {
            return nil
        }

        let previousIndex = snapshots.index(after: index)
        guard snapshots.indices.contains(previousIndex) else {
            return nil
        }

        return snapshots[previousIndex]
    }

    private func diffLineRow(_ line: ResumeDiffLine) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(line.oldLineNumber.map(String.init) ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DesignSystem.Colors.ink2)
                .frame(width: 36, alignment: .trailing)

            Text(line.newLineNumber.map(String.init) ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DesignSystem.Colors.ink2)
                .frame(width: 36, alignment: .trailing)

            Text("\(linePrefix(line.kind))\(line.content)")
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(lineBackgroundColor(line.kind))
    }

    private func linePrefix(_ kind: ResumeDiffLine.Kind) -> String {
        switch kind {
        case .added:
            return "+"
        case .removed:
            return "-"
        case .context:
            return " "
        }
    }

    private func lineBackgroundColor(_ kind: ResumeDiffLine.Kind) -> Color {
        switch kind {
        case .added:
            return Color.green.opacity(0.18)
        case .removed:
            return Color.red.opacity(0.18)
        case .context:
            return Color.clear
        }
    }
}

private struct AttachmentEditorState: Identifiable {
    let id: UUID
    let attachment: ApplicationAttachment?
    let kind: ApplicationAttachmentKind
    var title: String
    var category: ApplicationAttachmentCategory
    var tagsText: String
    var description: String
    var urlString: String
    var noteBody: String
    var isSubmittedResume: Bool

    static func newLink() -> AttachmentEditorState {
        AttachmentEditorState(
            id: UUID(),
            attachment: nil,
            kind: .link,
            title: "",
            category: .link,
            tagsText: "",
            description: "",
            urlString: "",
            noteBody: "",
            isSubmittedResume: false
        )
    }

    static func newNote() -> AttachmentEditorState {
        AttachmentEditorState(
            id: UUID(),
            attachment: nil,
            kind: .note,
            title: "",
            category: .note,
            tagsText: "",
            description: "",
            urlString: "",
            noteBody: "",
            isSubmittedResume: false
        )
    }

    static func edit(_ attachment: ApplicationAttachment) -> AttachmentEditorState {
        AttachmentEditorState(
            id: attachment.id,
            attachment: attachment,
            kind: attachment.kind,
            title: attachment.resolvedTitle,
            category: attachment.category,
            tagsText: attachment.tags.joined(separator: ", "),
            description: attachment.attachmentDescription ?? "",
            urlString: attachment.externalURL ?? "",
            noteBody: attachment.noteBody ?? "",
            isSubmittedResume: attachment.isSubmittedResume
        )
    }
}

private struct AttachmentPreviewItem: Identifiable {
    let id: UUID
    let title: String
    let url: URL
    let contentType: String?
}

private struct AttachmentEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let state: AttachmentEditorState
    let onSave: (AttachmentEditorState) -> Void

    @State private var draft: AttachmentEditorState

    init(
        state: AttachmentEditorState,
        onSave: @escaping (AttachmentEditorState) -> Void
    ) {
        self.state = state
        self.onSave = onSave
        _draft = State(initialValue: state)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Details") {
                    TextField("Title", text: $draft.title)

                    Picker("Category", selection: $draft.category) {
                        ForEach(ApplicationAttachmentCategory.allCases) { category in
                            Text(category.displayName).tag(category)
                        }
                    }

                    TextField("Tags", text: $draft.tagsText, prompt: Text("Comma separated"))
                    TextField("Description", text: $draft.description, axis: .vertical)
                }

                switch draft.kind {
                case .link:
                    Section("Link") {
                        TextField(text: $draft.urlString, prompt: Text(verbatim: "https://example.com")) { Text(verbatim: "Link") }
                            #if os(iOS)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            #endif
                    }
                case .note:
                    Section("Note") {
                        TextField("Body", text: $draft.noteBody, axis: .vertical)
                            .lineLimit(6...12)
                    }
                case .file:
                    if draft.category == .resume {
                        Section("Resume") {
                            Toggle("Mark as submitted resume", isOn: $draft.isSubmittedResume)
                                .inkSwitchOnPhone()
                        }
                    }
                }
            }
            .navigationTitle(editorTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    private var editorTitle: String {
        if state.attachment != nil {
            return "Edit attachment"
        }

        switch state.kind {
        case .file:
            return "Edit file"
        case .link:
            return "New link"
        case .note:
            return "New note"
        }
    }

    private var canSave: Bool {
        switch draft.kind {
        case .link:
            return !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !draft.urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .note:
            return !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !draft.noteBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .file:
            return !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

private struct AttachmentPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    let item: AttachmentPreviewItem

    var body: some View {
        NavigationStack {
            Group {
                if isPDF {
                    AttachmentPDFPreview(url: item.url)
                } else {
                    AttachmentImagePreview(url: item.url)
                }
            }
            .navigationTitle(item.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private var isPDF: Bool {
        if let contentType = item.contentType,
           let type = UTType(contentType) {
            return type.conforms(to: .pdf)
        }
        return item.url.pathExtension.lowercased() == "pdf"
    }
}

#if canImport(PDFKit)
private struct AttachmentPDFPreview: View {
    let url: URL

    var body: some View {
        PDFKitContainer(url: url)
            .background(DesignSystem.Colors.ink2.opacity(0.06))
    }
}

#if os(macOS)
private struct PDFKitContainer: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document?.documentURL != url {
            nsView.document = PDFDocument(url: url)
        }
    }
}
#elseif os(iOS)
private struct PDFKitContainer: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document?.documentURL != url {
            uiView.document = PDFDocument(url: url)
        }
    }
}
#endif
#endif

private struct AttachmentImagePreview: View {
    let url: URL

    var body: some View {
        Group {
            if let platformImage = AttachmentPlatformImage.load(from: url) {
                ScrollView([.horizontal, .vertical]) {
                    AttachmentPlatformImageView(image: platformImage)
                        .scaledToFit()
                        .padding()
                }
            } else {
                ContentUnavailableView(
                    "Preview unavailable",
                    systemImage: "photo",
                    description: Text("Pipeline could not load this image.")
                )
            }
        }
        .background(DesignSystem.Colors.ink2.opacity(0.06))
    }
}

#if os(macOS)
private typealias AttachmentPlatformImage = NSImage

private struct AttachmentPlatformImageView: View {
    let image: NSImage

    var body: some View {
        Image(nsImage: image)
            .resizable()
    }
}

private extension NSImage {
    static func load(from url: URL) -> NSImage? {
        NSImage(contentsOf: url)
    }
}
#elseif os(iOS)
private typealias AttachmentPlatformImage = UIImage

private struct AttachmentPlatformImageView: View {
    let image: UIImage

    var body: some View {
        Image(uiImage: image)
            .resizable()
    }
}

private extension UIImage {
    static func load(from url: URL) -> UIImage? {
        UIImage(contentsOfFile: url.path)
    }
}
#endif

private func attachmentTags(from text: String) -> [String] {
    ApplicationAttachment.normalizedTags(
        text.split(separator: ",").map { String($0) }
    )
}

#if os(macOS)
private final class EscapeClosableWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .keyDown, event.keyCode == 53, modifiers.isEmpty {
            performClose(nil)
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class TailorResumeWindowPresenter: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var hasUnsavedChanges = false

    func present(
        application: JobApplication,
        modelContainer: ModelContainer
    ) {
        hasUnsavedChanges = false
        let rootView = ResumeTailoringView(
            application: application,
            onClose: { [weak self] in
                self?.hasUnsavedChanges = false
                self?.window?.performClose(nil)
            },
            onUnsavedChangesChanged: { [weak self] hasUnsavedChanges in
                self?.hasUnsavedChanges = hasUnsavedChanges
            }
        )
        .modelContainer(modelContainer)

        if let window {
            window.contentViewController = NSHostingController(rootView: rootView)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hostingController = NSHostingController(rootView: rootView)
        let window = EscapeClosableWindow(contentViewController: hostingController)
        window.title = "Tailor resume"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 1320, height: 880))
        window.minSize = NSSize(width: 1120, height: 760)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.window = window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        hasUnsavedChanges = false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard hasUnsavedChanges else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Discard unsaved changes?"
        alert.informativeText = "You have unsaved changes in Tailor resume. Close without saving?"
        alert.addButton(withTitle: "Discard changes")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
#endif

private struct JSONCodeEditor: View {
    @Binding var text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        JSONCodeEditorRepresentable(text: $text, isDarkMode: colorScheme == .dark)
    }
}

#if os(macOS)
private typealias JSONEditorPlatformRepresentable = NSViewRepresentable
#else
private typealias JSONEditorPlatformRepresentable = UIViewRepresentable
#endif

@MainActor
func prewarmJSONEditorIfNeeded() {
    JSONCodeEditorRepresentable.prewarmIfNeeded()
}

private struct JSONCodeEditorRepresentable: JSONEditorPlatformRepresentable {
    @Binding var text: String
    let isDarkMode: Bool

    private static let bridgeName = "pipelineJSONEditorChanged"
    private static let sharedPool = SharedWebViewPool()

    private static let editorHTML = """
    <!doctype html>
    <html>
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0" />
      <style>
        html, body, #editor {
          width: 100%;
          height: 100%;
          margin: 0;
          padding: 0;
          overflow: hidden;
          background: transparent;
        }
      </style>
    </head>
    <body>
      <div id="editor"></div>
      <script src="https://cdn.jsdelivr.net/npm/ace-builds@1.37.0/src-min-noconflict/ace.js"></script>
      <script src="https://cdn.jsdelivr.net/npm/ace-builds@1.37.0/src-min-noconflict/mode-json.js"></script>
      <script src="https://cdn.jsdelivr.net/npm/ace-builds@1.37.0/src-min-noconflict/theme-github_light_default.js"></script>
      <script src="https://cdn.jsdelivr.net/npm/ace-builds@1.37.0/src-min-noconflict/theme-github_dark.js"></script>
      <script>
        (function () {
          var bridgeName = "pipelineJSONEditorChanged";
          var editor = null;
          var fallbackTextarea = null;
          var applyingExternalValue = false;

          function postValue(value) {
            if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers[bridgeName]) {
              return;
            }
            window.webkit.messageHandlers[bridgeName].postMessage(value);
          }

          function setupFallbackEditor() {
            var textarea = document.createElement("textarea");
            textarea.style.width = "100%";
            textarea.style.height = "100%";
            textarea.style.border = "none";
            textarea.style.outline = "none";
            textarea.style.resize = "none";
            textarea.style.padding = "14px";
            textarea.style.fontFamily = "SF Mono, Menlo, Monaco, ui-monospace, monospace";
            textarea.style.fontSize = "14px";
            textarea.style.lineHeight = "1.45";
            textarea.style.boxSizing = "border-box";
            textarea.style.tabSize = "2";
            document.body.replaceChildren(textarea);
            fallbackTextarea = textarea;

            textarea.addEventListener("input", function () {
              postValue(textarea.value);
            });

            window.pipelineJSONEditor = {
              setText: function (value) { textarea.value = value || ""; },
              setTheme: function (isDarkMode) {
                if (!fallbackTextarea) {
                  return;
                }
                fallbackTextarea.style.color = isDarkMode ? "#d4d4d8" : "#1f2937";
                fallbackTextarea.style.background = isDarkMode ? "#111827" : "#ffffff";
              }
            };
          }

          function setupAceEditor() {
            editor = ace.edit("editor");
            editor.session.setMode("ace/mode/json");
            editor.session.setUseWorker(false);
            editor.session.setUseWrapMode(true);
            editor.session.setFoldStyle("markbeginend");
            editor.setShowFoldWidgets(true);
            editor.setOption("tabSize", 2);
            editor.setOption("useSoftTabs", true);
            editor.setOption("fontFamily", "SF Mono, Menlo, Monaco, ui-monospace, monospace");
            editor.setOption("fontSize", "14px");
            editor.setOption("showPrintMargin", false);
            editor.setOption("highlightActiveLine", true);
            editor.setOption("highlightGutterLine", true);
            editor.setOption("displayIndentGuides", true);
            editor.setOption("showLineNumbers", true);
            editor.setOption("behavioursEnabled", true);
            editor.setOption("scrollPastEnd", 0.25);
            editor.renderer.setScrollMargin(10, 10);

            editor.session.on("change", function () {
              if (applyingExternalValue) {
                return;
              }
              postValue(editor.getValue());
            });

            window.pipelineJSONEditor = {
              setText: function (value) {
                var incoming = value || "";
                if (editor.getValue() === incoming) {
                  return;
                }

                applyingExternalValue = true;
                var cursor = editor.getCursorPosition();
                var scrollTop = editor.session.getScrollTop();
                var scrollLeft = editor.session.getScrollLeft();
                editor.setValue(incoming, -1);
                editor.moveCursorToPosition(cursor);
                editor.session.setScrollTop(scrollTop);
                editor.session.setScrollLeft(scrollLeft);
                applyingExternalValue = false;
              },
              setTheme: function (isDarkMode) {
                editor.setTheme(isDarkMode ? "ace/theme/github_dark" : "ace/theme/github_light_default");
              }
            };
          }

          if (typeof ace === "undefined") {
            setupFallbackEditor();
          } else {
            setupAceEditor();
          }
        })();
      </script>
    </body>
    </html>
    """

    @MainActor
    static func prewarmIfNeeded() {
        sharedPool.prewarmIfNeeded()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isDarkMode: isDarkMode)
    }

#if os(macOS)
    func makeNSView(context: Context) -> WKWebView {
        makeWebView(context: context)
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        updateWebView(webView, context: context)
    }
#else
    func makeUIView(context: Context) -> WKWebView {
        makeWebView(context: context)
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        updateWebView(webView, context: context)
    }
#endif

    private func makeWebView(context: Context) -> WKWebView {
        let (webView, isReady) = Self.sharedPool.acquireWebView(for: context.coordinator)
#if os(macOS)
        webView.setValue(false, forKey: "drawsBackground")
#else
        webView.isOpaque = false
        webView.backgroundColor = .clear
#endif
        context.coordinator.webView = webView
        if isReady {
            context.coordinator.markReadyFromPrewarm()
        }
        return webView
    }

    private func updateWebView(_ webView: WKWebView, context: Context) {
        context.coordinator.update(text: text, isDarkMode: isDarkMode)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        @Binding private var text: String
        private var isDarkMode: Bool
        private var isReady = false
        private var lastSyncedText: String?
        private var lastSyncedTheme: Bool?

        weak var webView: WKWebView?

        init(text: Binding<String>, isDarkMode: Bool) {
            _text = text
            self.isDarkMode = isDarkMode
            self.lastSyncedText = nil
            super.init()
        }

        deinit {
            webView?.configuration.userContentController.removeScriptMessageHandler(forName: JSONCodeEditorRepresentable.bridgeName)
        }

        func update(text: String, isDarkMode: Bool) {
            self.isDarkMode = isDarkMode
            syncTextIfNeeded(text)
            syncThemeIfNeeded()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isReady = true
            JSONCodeEditorRepresentable.sharedPool.markLoaded(webView)
            syncTextIfNeeded(text, force: true)
            syncThemeIfNeeded(force: true)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == JSONCodeEditorRepresentable.bridgeName,
                  let updatedText = message.body as? String else {
                return
            }

            lastSyncedText = updatedText
            if updatedText != text {
                DispatchQueue.main.async { [weak self] in
                    self?.text = updatedText
                }
            }
        }

        private func syncTextIfNeeded(_ newText: String, force: Bool = false) {
            guard isReady else { return }
            if !force, let lastSyncedText, newText == lastSyncedText {
                return
            }
            lastSyncedText = newText
            let js = "window.pipelineJSONEditor && window.pipelineJSONEditor.setText(\(Self.quotedJSString(newText)));"
            webView?.evaluateJavaScript(js)
        }

        private func syncThemeIfNeeded(force: Bool = false) {
            guard isReady else { return }
            guard force || lastSyncedTheme != isDarkMode else { return }
            lastSyncedTheme = isDarkMode
            let js = "window.pipelineJSONEditor && window.pipelineJSONEditor.setTheme(\(isDarkMode ? "true" : "false"));"
            webView?.evaluateJavaScript(js)
        }

        private static func quotedJSString(_ value: String) -> String {
            guard let encoded = try? JSONSerialization.data(withJSONObject: [value]),
                  var arrayLiteral = String(data: encoded, encoding: .utf8) else {
                return "\"\""
            }
            arrayLiteral.removeFirst()
            arrayLiteral.removeLast()
            return arrayLiteral
        }

        func markReadyFromPrewarm() {
            guard !isReady else { return }
            isReady = true
            syncTextIfNeeded(text, force: true)
            syncThemeIfNeeded(force: true)
        }
    }

    @MainActor
    private final class SharedWebViewPool: NSObject, WKNavigationDelegate {
        private final class NoopScriptMessageHandler: NSObject, WKScriptMessageHandler {
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
        }

        private let noOpHandler = NoopScriptMessageHandler()
        private var prewarmedWebView: WKWebView?
        private var prewarmedWebViewReady = false

        func prewarmIfNeeded() {
            _ = ensurePrewarmedWebView()
        }

        func acquireWebView(for coordinator: Coordinator) -> (WKWebView, Bool) {
            let webView: WKWebView
            let isReady: Bool

            if let cachedWebView = prewarmedWebView, cachedWebView.superview == nil {
                webView = cachedWebView
                isReady = prewarmedWebViewReady
            } else {
                webView = makeEditorWebView(messageHandler: noOpHandler, navigationDelegate: self)
                isReady = false
            }

            let userContentController = webView.configuration.userContentController
            userContentController.removeScriptMessageHandler(forName: JSONCodeEditorRepresentable.bridgeName)
            userContentController.add(coordinator, name: JSONCodeEditorRepresentable.bridgeName)
            webView.navigationDelegate = coordinator

            return (webView, isReady)
        }

        func markLoaded(_ webView: WKWebView) {
            guard webView === prewarmedWebView else { return }
            prewarmedWebViewReady = true
        }

        private func ensurePrewarmedWebView() -> WKWebView {
            if let existing = prewarmedWebView {
                return existing
            }

            let webView = makeEditorWebView(messageHandler: noOpHandler, navigationDelegate: self)
            prewarmedWebView = webView
            return webView
        }

        private func makeEditorWebView(
            messageHandler: WKScriptMessageHandler,
            navigationDelegate: WKNavigationDelegate
        ) -> WKWebView {
            let userContentController = WKUserContentController()
            userContentController.add(messageHandler, name: JSONCodeEditorRepresentable.bridgeName)

            let configuration = WKWebViewConfiguration()
            configuration.userContentController = userContentController

            let webView = WKWebView(frame: .zero, configuration: configuration)
            webView.navigationDelegate = navigationDelegate
#if os(macOS)
            webView.setValue(false, forKey: "drawsBackground")
#else
            webView.isOpaque = false
            webView.backgroundColor = .clear
#endif

            let editorBaseURL = Bundle.main.resourceURL?
                .appendingPathComponent("JSONEditor", isDirectory: true)
            webView.loadHTMLString(
                JSONCodeEditorRepresentable.editorHTML,
                baseURL: editorBaseURL ?? Bundle.main.resourceURL ?? URL(string: "https://localhost/")
            )
            return webView
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard webView === prewarmedWebView else { return }
            prewarmedWebViewReady = true
        }
    }
}
