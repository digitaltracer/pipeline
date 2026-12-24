import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

struct DiscoveryWatchlistView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<CompanyProfile> { $0.isWatched == true }, sort: \CompanyProfile.name)
    private var watchedCompanies: [CompanyProfile]
    @Query private var applications: [JobApplication]
    @Bindable var settingsViewModel: SettingsViewModel

    @State private var urlText = ""
    @State private var greenhouseBoardName = ""
    @State private var needsGreenhouseBoardName = false
    @State private var inputMessage: String?
    @State private var validatingKey: String?
    @State private var isCheckingURL = false
    @State private var pendingBoard: PendingBoard?
    @State private var scanStates: [String: DiscoveryBoardScanState] = [:]

    struct PendingBoard: Identifiable {
        let validation: JobBoardValidation
        let suggestedCompanyName: String

        var id: String { validation.reference.key }
    }

    private struct TrackerCandidate: Identifiable {
        let reference: JobBoardReference
        let companyName: String

        var id: String { reference.key }
    }

    private var coordinator: DiscoveryCoordinator { .shared }

    private var watchedKeys: Set<String> {
        Set(watchedCompanies.compactMap { $0.jobBoardReference?.key })
    }

    private var trackerCandidates: [TrackerCandidate] {
        var seen = watchedKeys
        var candidates: [TrackerCandidate] = []
        for application in applications {
            guard let url = application.jobURL,
                  let reference = JobBoardURLParser.parse(url)?.reference,
                  seen.insert(reference.key).inserted
            else { continue }
            candidates.append(TrackerCandidate(reference: reference, companyName: application.companyName))
        }
        return candidates.sorted { $0.companyName.localizedCaseInsensitiveCompare($1.companyName) == .orderedAscending }
    }

    var body: some View {
        FormPage {
            addByURLSection
            trackerSection
            watchedSection
            DiscoverySuggestionsSection(settingsViewModel: settingsViewModel) { suggestion in
                let validation = suggestion.validation
                // Lever and Ashby don't report who owns a board, so their names must come from the user.
                let suggested = validation.reportsCompanyName ? validation.companyName : ""
                pendingBoard = PendingBoard(validation: validation, suggestedCompanyName: suggested)
            }
        }
        .sheetFrame("Watchlist", detail: "New postings from these companies show up in Discover.")
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 600, idealHeight: 680)
        #endif
        .onAppear(perform: reloadScanStates)
        .onChange(of: coordinator.isRunning) { _, _ in reloadScanStates() }
        .onChange(of: urlText) { _, _ in
            needsGreenhouseBoardName = false
            inputMessage = nil
        }
        .sheet(item: $pendingBoard) { pending in
            DiscoveryBoardConfirmationView(pending: pending) { companyName in
                confirm(pending, companyName: companyName)
            }
        }
    }

    // MARK: - Sections

    private var addByURLSection: some View {
        FormCard(
            "Add by link",
            note: "Paste a careers page or posting link from Greenhouse, Lever, Ashby, Workable or SmartRecruiters. Pages with a gh_jid link need the Greenhouse board name."
        ) {
            HStack(spacing: DS.Spacing.ms) {
                FormTextInput(label: "Board link", prompt: "https://jobs.lever.co/company", text: $urlText, kind: .url)
                    .onSubmit(checkURL)
                if isCheckingURL { ProgressView().controlSize(.small) }
                Button("Check board", action: checkURL)
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || validatingKey != nil)
            }
            .formRowFrame()
            if needsGreenhouseBoardName {
                Hairline()
                FormField(label: "Board name", prompt: "The part after boards.greenhouse.io/", text: $greenhouseBoardName, kind: .url)
                    .onSubmit(checkURL)
            }
            if let inputMessage {
                Hairline()
                ApplicationStateLine(text: inputMessage, tone: .warning).formRowFrame()
            }
        }
    }

    @ViewBuilder
    private var trackerSection: some View {
        let candidates = trackerCandidates
        if !candidates.isEmpty {
            FormCard("From your tracker", note: "Job boards found in your saved applications, including browser captures.") {
                ForEach(candidates) { candidate in
                    if candidate.id != candidates.first?.id { Hairline() }
                    HStack(spacing: DS.Spacing.ms) {
                        boardName(candidate.companyName, "\(candidate.reference.provider.displayName) · \(candidate.reference.slug)")
                        Spacer(minLength: DS.Spacing.sm)
                        if validatingKey == candidate.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Check") {
                                validate(candidate.reference, suggestedCompanyName: candidate.companyName)
                            }
                            .buttonStyle(.quiet)
                            .controlSize(.small)
                            .disabled(validatingKey != nil)
                        }
                    }
                    .padding(.vertical, 4)
                    .formRowFrame()
                }
            }
        }
    }

    private func boardName(_ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
            Text(detail).typography(.caption).foregroundStyle(DS.Colors.ink3)
        }
    }

    private var watchedSection: some View {
        FormCard("Watched companies") {
            if watchedCompanies.isEmpty {
                Text("No companies watched yet.")
                    .typography(.body)
                    .foregroundStyle(DS.Colors.ink2)
                    .formRowFrame()
            }
            ForEach(watchedCompanies) { company in
                if company.id != watchedCompanies.first?.id { Hairline() }
                HStack(spacing: DS.Spacing.ms) {
                    Avatar(name: company.name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(company.name).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        if let reference = company.jobBoardReference {
                            Text("\(reference.provider.displayName) · \(reference.slug)")
                                .typography(.caption)
                                .foregroundStyle(DS.Colors.ink3)
                            scanStatusText(for: reference.key)
                        }
                    }
                    Spacer(minLength: DS.Spacing.sm)
                    Button("Unwatch") { unwatch(company) }
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                        .fixedSize()
                }
                .padding(.vertical, 6)
                .formRowFrame()
            }
        }
    }

    @ViewBuilder
    private func scanStatusText(for boardKey: String) -> some View {
        if let state = scanStates[boardKey] {
            if let error = state.lastErrorMessage {
                Text("Last check failed: \(error)")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.warning)
            } else if let lastScan = state.lastCompleteScanAt ?? state.lastAttemptAt {
                Text("Checked \(lastScan.formatted(.relative(presentation: .named)))")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
            }
        } else {
            Text("Not checked yet")
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
        }
    }

    // MARK: - Actions

    private func checkURL() {
        inputMessage = nil
        guard let match = JobBoardURLParser.parse(urlText) else {
            inputMessage = "That isn't a Greenhouse, Lever, Ashby, Workable or SmartRecruiters job board link."
            return
        }

        if match.reason == .greenhouseBoardNameRequired {
            needsGreenhouseBoardName = true
            let boardName = greenhouseBoardName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !boardName.isEmpty else {
                inputMessage = "This page embeds a Greenhouse board. Enter its board name, the part after boards.greenhouse.io/."
                return
            }
            validate(JobBoardReference(provider: .greenhouse, slug: boardName), suggestedCompanyName: nil, fromURLField: true)
            return
        }

        guard let reference = match.reference else { return }
        validate(reference, suggestedCompanyName: trackerCompanyName(for: reference), fromURLField: true)
    }

    private func validate(_ reference: JobBoardReference, suggestedCompanyName: String?, fromURLField: Bool = false) {
        guard !watchedKeys.contains(reference.key) else {
            inputMessage = "You're already watching this board."
            return
        }

        validatingKey = reference.key
        isCheckingURL = fromURLField
        Task {
            defer {
                validatingKey = nil
                isCheckingURL = false
            }
            do {
                let validation = try await coordinator.validate(reference)
                // Lever and Ashby don't report who owns a board, so their names must come from the user.
                let suggested = suggestedCompanyName
                    ?? (validation.reportsCompanyName ? validation.companyName : "")
                pendingBoard = PendingBoard(validation: validation, suggestedCompanyName: suggested)
            } catch JobBoardFetchError.notFound {
                inputMessage = "No \(reference.provider.displayName) board named “\(reference.slug)” was found."
            } catch {
                inputMessage = error.localizedDescription
            }
        }
    }

    private func confirm(_ pending: PendingBoard, companyName: String) {
        let reference = pending.validation.reference
        do {
            try coordinator.watch(reference, companyName: companyName, sharedContext: modelContext)
        } catch {
            inputMessage = error.localizedDescription
            return
        }

        coordinator.removeSuggestion(boardKey: reference.key)
        pendingBoard = nil
        urlText = ""
        greenhouseBoardName = ""
        needsGreenhouseBoardName = false

        Task {
            await coordinator.runIfDue(
                sharedContext: modelContext,
                settingsViewModel: settingsViewModel,
                force: true,
                onlyBoardKeys: [reference.key]
            )
            reloadScanStates()
        }
    }

    private func unwatch(_ company: CompanyProfile) {
        do {
            try coordinator.unwatch(company, sharedContext: modelContext)
        } catch {
            inputMessage = error.localizedDescription
        }
        reloadScanStates()
    }

    private func trackerCompanyName(for reference: JobBoardReference) -> String? {
        applications.first { application in
            application.jobURL.flatMap { JobBoardURLParser.parse($0)?.reference?.key } == reference.key
        }?.companyName
    }

    private func reloadScanStates() {
        scanStates = coordinator.scanStatesByBoardKey()
    }
}

private struct DiscoveryBoardConfirmationView: View {
    let pending: DiscoveryWatchlistView.PendingBoard
    let onConfirm: (String) -> Void
    @State private var companyName: String

    init(pending: DiscoveryWatchlistView.PendingBoard, onConfirm: @escaping (String) -> Void) {
        self.pending = pending
        self.onConfirm = onConfirm
        _companyName = State(initialValue: pending.suggestedCompanyName)
    }

    private var reference: JobBoardReference { pending.validation.reference }

    private var ownerNote: String {
        pending.validation.reportsCompanyName
            ? "\(reference.provider.displayName) lists this board as “\(pending.validation.companyName)”."
            : "\(reference.provider.displayName) doesn't say which company owns a board, and the board name can differ from the company. Check the postings below and confirm the name."
    }

    var body: some View {
        FormPage {
            FormCard(note: ownerNote) {
                FormField(label: "Company", prompt: "Company name", text: $companyName, kind: .name)
            }
            FormCard("\(pending.validation.jobCount) open posting\(pending.validation.jobCount == 1 ? "" : "s")") {
                if pending.validation.sampleTitles.isEmpty {
                    if reference.provider.reportsUnknownBoards {
                        ApplicationStateLine(text: "No open postings right now. The board is valid and will be checked on each refresh.").formRowFrame()
                    } else {
                        ApplicationStateLine(
                            text: "\(reference.provider.displayName) shows no open postings for “\(reference.slug)”. It can't tell an unknown company ID from one with no openings, so check the ID matches the company's careers page.",
                            tone: .warning
                        )
                        .formRowFrame()
                    }
                } else {
                    ForEach(Array(pending.validation.sampleTitles.enumerated()), id: \.offset) { index, title in
                        if index > 0 { Hairline() }
                        Text(title).typography(.body).foregroundStyle(DS.Colors.ink).formRowFrame()
                    }
                }
            }
        }
        .sheetFrame(
            "Watch this board?",
            detail: "\(reference.provider.displayName) · \(reference.slug)",
            action: SheetAction(title: "Watch", isEnabled: !companyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                onConfirm(companyName)
            }
        )
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 440)
        #endif
    }
}
