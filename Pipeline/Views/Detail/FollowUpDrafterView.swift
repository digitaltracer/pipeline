import SwiftUI
import PipelineKit

/// While a draft is being written: lines where the text will be, what is happening, and Stop.
struct DraftWriting: View {
    let message: String
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: DesignSystem.Spacing.md) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array([0.42, 1, 0.94, 0.98, 0.6].enumerated()), id: \.offset) { _, share in
                    ShimmerBar().scaleEffect(x: share, anchor: .leading)
                }
                Spacer(minLength: DesignSystem.Spacing.lg)
                Text(message).typography(.footnote).foregroundStyle(DesignSystem.Colors.ink2)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: 360, alignment: .topLeading)
            .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
            Button(action: onStop) { Text("Stop").frame(maxWidth: .infinity) }
                .buttonStyle(.quiet)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, FormMetrics.margin)
        .padding(.vertical, DesignSystem.Spacing.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Nothing written: it was stopped, or it failed.
struct DraftNotWritten: View {
    let title: String
    var detail: String?
    let actionTitle: String
    let onStart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            Text(title).typography(.headline).foregroundStyle(DesignSystem.Colors.ink)
            if let detail {
                Text(detail).typography(.body).foregroundStyle(DesignSystem.Colors.ink2).fixedSize(horizontal: false, vertical: true)
            }
            Button(actionTitle, action: onStart).buttonStyle(.ink).padding(.top, DesignSystem.Spacing.xs)
        }
        .padding(.horizontal, FormMetrics.margin + 4)
        .padding(.vertical, DesignSystem.Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct FollowUpDrafterView: View {
    @State var viewModel: FollowUpDrafterViewModel
    @Environment(\.openURL) private var openURL
    @State private var showingLogSentEmail = false
    @State private var writing: Task<Void, Never>?
    @State private var isStopped = false

    var body: some View {
        Group {
            if viewModel.isLoading {
                DraftWriting(message: "Writing a follow-up", onStop: stop)
            } else if viewModel.hasResult {
                editorView
            } else if isStopped {
                DraftNotWritten(title: "Stopped", actionTitle: "Write it", onStart: write)
            } else if let error = viewModel.error {
                DraftNotWritten(title: "Couldn't write it", detail: error, actionTitle: "Try again", onStart: write)
            } else {
                Color.clear
            }
        }
        .sheetFrame(
            "Draft follow-up",
            dismissTitle: "Close",
            tools: viewModel.hasResult ? [
                SheetTool(title: "Regenerate", icon: .refresh, isEnabled: !viewModel.isLoading, run: write)
            ] : [],
            action: viewModel.hasResult ? SheetAction(title: "Log as sent") { showingLogSentEmail = true } : nil
        )
        #if os(macOS)
        .frame(minWidth: 600, idealWidth: 660, minHeight: 520, idealHeight: 640)
        #endif
        .task { if !viewModel.hasResult, viewModel.error == nil, writing == nil { write() } }
        .onDisappear { writing?.cancel() }
        .sheet(isPresented: $showingLogSentEmail) {
            LogSentEmailView(
                application: viewModel.applicationForLogging,
                suggestedSubject: viewModel.editableSubject,
                suggestedBody: viewModel.editableBody
            )
        }
    }

    /// Opening the sheet starts it, so there is no page with only a button.
    private func write() {
        isStopped = false
        writing = Task { await viewModel.generate() }
    }

    private func stop() {
        isStopped = true
        writing?.cancel()
    }

    // MARK: - Editor

    private var editorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                FormCard {
                    FormField(label: "Subject", prompt: "Subject line", text: $viewModel.editableSubject)
                    Hairline()
                    FormTextArea(label: "Message", prompt: "What to say", text: $viewModel.editableBody, lines: 8...40)
                }

                // Actions
                HStack(spacing: 12) {
                    Button {
                        viewModel.copyToClipboard()
                    } label: {
                        AppLabel("Copy", icon: .copy)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.quiet)

                    Button {
                        if let url = viewModel.mailtoURL {
                            openURL(url)
                        }
                    } label: {
                        AppLabel("Open in Mail", icon: .email)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.quiet)
                }
            }
            .padding(20)
        }
    }
}

struct ReferralRequestDraftView: View {
    @State var viewModel: ReferralRequestViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    @State private var successMessage: String?
    @State private var actionErrorMessage: String?
    @State private var writing: Task<Void, Never>?
    @State private var isStopped = false

    var body: some View {
        Group {
            if viewModel.isLoading {
                DraftWriting(message: "Writing a referral request", onStop: stop)
            } else if viewModel.hasResult {
                editorView
            } else if isStopped {
                DraftNotWritten(title: "Stopped", actionTitle: "Write it", onStart: write)
            } else if let error = viewModel.error {
                DraftNotWritten(title: "Couldn't write it", detail: error, actionTitle: "Try again", onStart: write)
            } else {
                Color.clear
            }
        }
        .sheetFrame(
            "Ask for a referral",
            dismissTitle: "Close",
            tools: viewModel.hasResult ? [
                SheetTool(title: "Regenerate", icon: .refresh, isEnabled: !viewModel.isLoading, run: write)
            ] : [],
            action: viewModel.hasResult ? SheetAction(title: "Log as sent", run: logReferral) : nil
        )
        #if os(macOS)
        .frame(minWidth: 600, idealWidth: 660, minHeight: 520, idealHeight: 640)
        #endif
        .task { if !viewModel.hasResult, viewModel.error == nil, writing == nil { write() } }
        .onDisappear { writing?.cancel() }
        .alert("Referral request", isPresented: Binding(
            get: { successMessage != nil || actionErrorMessage != nil },
            set: { if !$0 { successMessage = nil; actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(successMessage ?? actionErrorMessage ?? "")
        }
    }

    /// Opening the sheet starts it, so there is no page with only a button.
    private func write() {
        isStopped = false
        writing = Task { await viewModel.generate() }
    }

    private func stop() {
        isStopped = true
        writing?.cancel()
    }

    private var editorView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Icon(.profile, size: 16)
                            .foregroundColor(DesignSystem.Colors.ink)
                        Text(viewModel.displayName)
                            .typography(.headline)
                        Spacer()
                        if !viewModel.canSendEmail {
                            Text("No email")
                                .typography(.caption).fontWeight(.semibold)
                                .foregroundColor(DesignSystem.Colors.warning)
                        }
                    }

                    if let relationship = viewModel.relationship, !relationship.isEmpty {
                        Text(relationship)
                            .typography(.body)
                            .foregroundColor(DesignSystem.Colors.ink2)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard()

                FormCard {
                    FormField(label: "Subject", prompt: "Subject line", text: $viewModel.editableSubject)
                    Hairline()
                    FormTextArea(label: "Message", prompt: "What to say", text: $viewModel.editableBody, lines: 8...40)
                }

                HStack(spacing: 12) {
                    Button {
                        viewModel.copyToClipboard()
                    } label: {
                        AppLabel("Copy", icon: .copy)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.quiet)

                    Button {
                        if let url = viewModel.mailtoURL {
                            openURL(url)
                        }
                    } label: {
                        AppLabel("Open in Mail", icon: .email)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.quiet)
                    .disabled(!viewModel.canSendEmail)
                }
            }
            .padding(20)
        }
    }

    private func logReferral() {
        do {
            _ = try viewModel.logSentReferral()
            successMessage = "Referral outreach logged."
        } catch {
            actionErrorMessage = error.localizedDescription
        }
    }
}

struct CoverLetterEditorView: View {
    @State var viewModel: CoverLetterEditorViewModel
    @State private var writing: Task<Void, Never>?
    @State private var isStopped = false
    /// A tone waiting for a yes, because writing again replaces what was edited.
    @State private var pendingTone: CoverLetterTone?

    var body: some View {
        VStack(spacing: DesignSystem.Spacing.ms) {
            SegmentedControl(selection: tone, options: CoverLetterTone.allCases.map { ($0, $0.displayName) })
                .padding(.horizontal, FormMetrics.margin)
                .disabled(viewModel.isLoading)
                .accessibilityLabel("Tone")
            content
        }
        .padding(.top, DesignSystem.dense(DesignSystem.Spacing.sm, mac: 0))
        .sheetFrame("Cover letter", detail: "\(viewModel.companyName) · \(viewModel.roleTitle)", dismissTitle: "Close", tools: viewModel.hasResult ? tools : [])
        #if os(macOS)
        .frame(minWidth: 640, idealWidth: 720, minHeight: 620, idealHeight: 760)
        #endif
        .task { if !viewModel.hasResult, viewModel.error == nil, writing == nil { write() } }
        .confirmationDialog(
            "Write the letter again?",
            isPresented: Binding(get: { pendingTone != nil }, set: { if !$0 { pendingTone = nil } }),
            titleVisibility: .visible,
            presenting: pendingTone
        ) { tone in
            Button("Write a \(tone.displayName.lowercased()) one") { rewrite(in: tone) }
            Button("Keep this letter", role: .cancel) {}
        } message: { _ in
            Text("Your edits are replaced.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading {
            DraftWriting(message: "Writing in \(viewModel.editableTone == .enthusiastic ? "an" : "a") \(viewModel.editableTone.displayName.lowercased()) tone", onStop: stop)
        } else if viewModel.hasResult {
            editorView
        } else if isStopped {
            DraftNotWritten(title: "Stopped", actionTitle: "Write it", onStart: write)
        } else if let error = viewModel.error {
            DraftNotWritten(title: "Couldn't write it", detail: error, actionTitle: "Try again", onStart: write)
        } else {
            Color.clear
        }
    }

    private var tone: Binding<CoverLetterTone> {
        Binding(
            get: { viewModel.editableTone },
            set: { tone in
                guard tone != viewModel.editableTone else { return }
                if viewModel.hasEdits { pendingTone = tone } else { rewrite(in: tone) }
            }
        )
    }

    private func rewrite(in tone: CoverLetterTone) {
        viewModel.updateTone(tone)
        write()
    }

    // Closing the sheet doesn't stop it: the letter is saved with the application when it is done.
    private func write() {
        isStopped = false
        writing = Task { await viewModel.generate() }
    }

    private func stop() {
        isStopped = true
        writing?.cancel()
    }

    private var tools: [SheetTool] {
        var tools = [
            SheetTool(title: "Copy", icon: .copy) { viewModel.copyToClipboard() },
            SheetTool(title: "Save text", icon: .download) { viewModel.saveTextVersion() }
        ]
        #if os(macOS)
        tools.append(SheetTool(
            title: viewModel.isExportingPDF ? "Exporting" : "Export PDF",
            icon: .export,
            isEnabled: !viewModel.isExportingPDF
        ) { Task { await viewModel.exportPDF() } })
        #endif
        tools.append(SheetTool(title: "Regenerate all", icon: .refresh, isEnabled: !viewModel.isLoading, run: write))
        return tools
    }

    private var editorView: some View {
        FormPage {
            if let error = viewModel.error, !isStopped {
                ApplicationStateLine(text: error, tone: .warning)
            }
            FormCard(note: savedLine) {
                part("Greeting", .greeting, Binding(get: { viewModel.editableGreeting }, set: viewModel.updateGreeting), lines: 1...4)
                Hairline()
                part("Opening", .hook, Binding(get: { viewModel.editableHookParagraph }, set: viewModel.updateHookParagraph))
                ForEach(viewModel.editableBodyParagraphs.indices, id: \.self) { index in
                    Hairline()
                    part("Paragraph \(index + 1)", .body(index), Binding(
                        get: { viewModel.editableBodyParagraphs.indices.contains(index) ? viewModel.editableBodyParagraphs[index] : "" },
                        set: { viewModel.updateBodyParagraph($0, at: index) }
                    ))
                }
                Hairline()
                part("Closing", .closing, Binding(get: { viewModel.editableClosingParagraph }, set: viewModel.updateClosingParagraph), lines: 2...12)
            }
        }
    }

    private func part(_ title: String, _ target: CoverLetterRegenerationTarget, _ text: Binding<String>, lines: ClosedRange<Int> = 3...24) -> some View {
        let isBusy = viewModel.isRegenerating(target)
        return FormTextArea(
            label: isBusy ? "\(title), writing again…" : title, prompt: title, text: text, lines: lines,
            tool: SheetTool(title: "Write this part again", icon: .refresh, isEnabled: !isBusy) {
                Task { await viewModel.regenerateSection(target) }
            }
        )
    }

    private var savedLine: String? {
        let parts = [viewModel.sourceResumeLabel.map { "Written from \($0)" }, viewModel.autosaveStatusText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
