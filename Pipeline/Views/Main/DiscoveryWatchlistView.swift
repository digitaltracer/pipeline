import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

struct DiscoveryWatchlistView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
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
        NavigationStack {
            Form {
                addByURLSection
                trackerSection
                DiscoverySuggestionsSection(settingsViewModel: settingsViewModel) { suggestion in
                    let validation = suggestion.validation
                    // Lever and Ashby don't report who owns a board, so their names must come from the user.
                    let suggested = validation.reportsCompanyName ? validation.companyName : ""
                    pendingBoard = PendingBoard(validation: validation, suggestedCompanyName: suggested)
                }
                watchedSection
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(DS.Colors.ground.ignoresSafeArea())
            .navigationTitle("Watchlist")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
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
        Section {
            // Verbatim, so the example link isn't styled as a link.
            TextField("", text: $urlText, prompt: Text(verbatim: "https://jobs.lever.co/company").foregroundColor(DS.Colors.ink3))
                .onSubmit(checkURL)

            if needsGreenhouseBoardName {
                TextField("Greenhouse board name", text: $greenhouseBoardName)
                    .onSubmit(checkURL)
            }

            HStack {
                if let inputMessage {
                    Text(inputMessage)
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.warning)
                }
                Spacer()
                if isCheckingURL {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Check board", action: checkURL)
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || validatingKey != nil)
            }
        } header: {
            Text("Add by link")
        } footer: {
            Text("Paste a careers page or posting link from boards.greenhouse.io, job-boards.greenhouse.io, jobs.lever.co, jobs.ashbyhq.com, apply.workable.com, jobs.smartrecruiters.com or careers.smartrecruiters.com. Pages with a gh_jid link need the Greenhouse board name.")
        }
    }

    @ViewBuilder
    private var trackerSection: some View {
        let candidates = trackerCandidates
        if !candidates.isEmpty {
            Section {
                ForEach(candidates) { candidate in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.companyName)
                                .typography(.body)
                                .foregroundStyle(DS.Colors.ink)
                            Text("\(candidate.reference.provider.displayName) · \(candidate.reference.slug)")
                                .typography(.caption)
                                .foregroundStyle(DS.Colors.ink3)
                        }
                        Spacer()
                        if validatingKey == candidate.id {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Button("Check") {
                                validate(candidate.reference, suggestedCompanyName: candidate.companyName)
                            }
                            .buttonStyle(.quiet)
                            .controlSize(.small)
                            .disabled(validatingKey != nil)
                        }
                    }
                }
            } header: {
                Text("From your tracker")
            } footer: {
                Text("Job boards found in your saved applications, including browser captures.")
            }
        }
    }

    private var watchedSection: some View {
        Section {
            if watchedCompanies.isEmpty {
                Text("No companies watched yet.")
                    .typography(.body)
                    .foregroundStyle(DS.Colors.ink2)
            }

            ForEach(watchedCompanies) { company in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(company.name)
                            .typography(.body)
                            .foregroundStyle(DS.Colors.ink)
                        if let reference = company.jobBoardReference {
                            Text("\(reference.provider.displayName) · \(reference.slug)")
                                .typography(.caption)
                                .foregroundStyle(DS.Colors.ink3)
                            scanStatusText(for: reference.key)
                        }
                    }
                    Spacer()
                    Button("Unwatch", role: .destructive) {
                        unwatch(company)
                    }
                    .buttonStyle(.plain)
                    .typography(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.destructive)
                }
            }
        } header: {
            Text("Watched companies")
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
    @Environment(\.dismiss) private var dismiss
    @State private var companyName: String

    init(pending: DiscoveryWatchlistView.PendingBoard, onConfirm: @escaping (String) -> Void) {
        self.pending = pending
        self.onConfirm = onConfirm
        _companyName = State(initialValue: pending.suggestedCompanyName)
    }

    private var reference: JobBoardReference { pending.validation.reference }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Company name", text: $companyName)
                } header: {
                    Text("\(reference.provider.displayName) board “\(reference.slug)”")
                } footer: {
                    if pending.validation.reportsCompanyName {
                        Text("\(reference.provider.displayName) lists this board as “\(pending.validation.companyName)”.")
                    } else {
                        Text("\(reference.provider.displayName) doesn't say which company owns a board, and the board name can differ from the company. Check the sample titles below and confirm the company name.")
                    }
                }

                Section {
                    if pending.validation.sampleTitles.isEmpty {
                        if reference.provider.reportsUnknownBoards {
                            Text("No open postings right now. The board is valid and will be checked on each refresh.")
                                .foregroundStyle(DS.Colors.ink2)
                        } else {
                            Text("\(reference.provider.displayName) shows no open postings for “\(reference.slug)”. It can't tell an unknown company ID from one with no openings, so check the ID matches the company's careers page.")
                                .foregroundStyle(DS.Colors.warning)
                        }
                    } else {
                        ForEach(pending.validation.sampleTitles, id: \.self) { title in
                            Text(title)
                        }
                    }
                } header: {
                    Text("\(pending.validation.jobCount) open posting\(pending.validation.jobCount == 1 ? "" : "s")")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(DS.Colors.ground.ignoresSafeArea())
            .navigationTitle("Watch this board?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Watch") {
                        onConfirm(companyName)
                    }
                    .disabled(companyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }
}
