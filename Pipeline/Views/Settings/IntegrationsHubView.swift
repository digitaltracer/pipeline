import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import PipelineKit

private typealias DS = DesignSystem

public struct GoogleCalendarWorkspaceView: View {
    public init() {}

    public var body: some View {
        IntegrationsWorkspaceView()
    }
}

public struct GoogleCalendarSettingsContentView: View {
    public init() {}

    public var body: some View {
        IntegrationsSettingsContentView()
    }
}

public struct IntegrationsWorkspaceView: View {
    public init() {}

    public var body: some View {
        IntegrationsHubView(showHeader: true)
    }
}

public struct IntegrationsSettingsContentView: View {
    public init() {}

    public var body: some View {
        IntegrationsHubView(showHeader: false)
    }
}

private struct IntegrationsHubView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \GoogleCalendarAccount.createdAt) private var accounts: [GoogleCalendarAccount]
    @Query(sort: \GoogleCalendarSubscription.title) private var subscriptions: [GoogleCalendarSubscription]
    @Query(sort: \GoogleCalendarImportRecord.startDate) private var importRecords: [GoogleCalendarImportRecord]
    @Query(sort: \GoogleCalendarInterviewLink.updatedAt, order: .reverse) private var interviewLinks: [GoogleCalendarInterviewLink]
    @Query(sort: \NetworkImportBatch.importedAt, order: .reverse) private var networkImportBatches: [NetworkImportBatch]
    @Query(sort: \ImportedNetworkConnection.updatedAt, order: .reverse) private var importedConnections: [ImportedNetworkConnection]
    @Query(sort: \CompanyAlias.updatedAt, order: .reverse) private var companyAliases: [CompanyAlias]
    @Query(sort: \DismissedAliasSuggestion.dismissedAt, order: .reverse) private var dismissedAliasSuggestions: [DismissedAliasSuggestion]
    @Query(sort: \JobApplication.updatedAt, order: .reverse) private var applications: [JobApplication]

    let showHeader: Bool

    @State private var isBusy = false
    @State private var busyMessage: String?
    @State private var errorMessage: String?
    @State private var selectedProvider: IntegrationProviderID = .googleCalendar
    @State private var showingLinkedInImporter = false
    @State private var linkedInSearchText = ""
    @State private var aliasCanonicalName = ""
    @State private var aliasName = ""
    @State private var linkedInImportProgress: LinkedInCSVImportProgress?
    @State private var linkedInImportTask: Task<Void, Never>?

    private var account: GoogleCalendarAccount? {
        accounts.first
    }

    private var connectedAccount: GoogleCalendarAccount? {
        guard GoogleCalendarConnection.shared.isConnected(to: account) else { return nil }
        return account
    }

    private var reviewItems: [GoogleCalendarImportRecord] {
        importRecords.filter(\.needsReview)
    }

    private var selectedSubscriptions: [GoogleCalendarSubscription] {
        subscriptions.filter(\.isSelected)
    }

    private var writeTargetSubscription: GoogleCalendarSubscription? {
        subscriptions.first(where: \.isWriteTarget)
    }

    private var activeInterviewLinks: [GoogleCalendarInterviewLink] {
        interviewLinks.filter { $0.syncStatus == .active }
    }

    private var latestNetworkImportBatch: NetworkImportBatch? {
        networkImportBatches.first
    }

    private var activeImportedConnections: [ImportedNetworkConnection] {
        importedConnections.filter { $0.status != .ignored }
    }

    private var filteredImportedConnections: [ImportedNetworkConnection] {
        let query = linkedInSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return importedConnections }

        return importedConnections.filter { connection in
            connection.fullName.lowercased().contains(query) ||
            connection.displayCompanyName.lowercased().contains(query) ||
            (connection.email?.lowercased().contains(query) ?? false)
        }
    }

    /// Snapshot everything `LinkedInImportedConnectionRow` needs into plain value types, so the
    /// LazyVStack can diff and render rows without touching SwiftData. All fields are scalars
    /// already hydrated by the `@Query` fetch — we deliberately avoid `connection.linkedContact`
    /// here because that relationship is lazy-faulted and accessing it 911 times on main-thread
    /// view open is what we're trying to eliminate. `status == .promoted` is the invariant mirror
    /// for the "has a linked contact" UI concern.
    private var filteredLinkedInRowData: [LinkedInConnectionRowViewData] {
        filteredImportedConnections.map { connection in
            LinkedInConnectionRowViewData(
                id: connection.id,
                fullName: connection.fullName,
                displayCompanyName: connection.displayCompanyName,
                title: connection.title,
                email: connection.email,
                status: connection.status,
                hasLinkedContact: connection.status == .promoted,
                connection: connection
            )
        }
    }

    /// Memoized output of `NetworkReferralMatchingService.potentialAliasSuggestions`. The
    /// underlying computation is O(applications × connections) and the computed property it
    /// replaced was being read 6+ times per body eval (provider summary × 3, queue count,
    /// overview summary, section badge). With 911 connections that cost dominated tab-open
    /// and provider-switch latency. Now populated once per input-count change via `.task(id:)`.
    @State private var cachedAliasSuggestions: [PotentialCompanyAliasSuggestion] = []

    private var potentialAliasSuggestions: [PotentialCompanyAliasSuggestion] {
        cachedAliasSuggestions
    }

    private var aliasSuggestionsInputKey: [Int] {
        [applications.count, importedConnections.count, companyAliases.count, dismissedAliasSuggestions.count]
    }

    private var overviewSummary: String {
        if !GoogleCalendarConfiguration.isConfigured {
            return "Complete the Google OAuth client configuration so Pipeline can securely receive the calendar sign-in callback."
        }

        if let connectedAccount {
            if reviewItems.isEmpty {
                let writeSummary = writeTargetSubscription?.title ?? "No write target selected"
                return "Google Calendar is connected for \(connectedAccount.email). Pipeline is monitoring \(selectedSubscriptions.count) read calendar\(selectedSubscriptions.count == 1 ? "" : "s"), writing interviews to \(writeSummary), and tracking \(activeInterviewLinks.count) linked interview\(activeInterviewLinks.count == 1 ? "" : "s")."
            }

            return "Google Calendar is connected for \(connectedAccount.email). \(reviewItems.count) event\(reviewItems.count == 1 ? "" : "s") need review before Pipeline creates or updates interview activities."
        }

        return "Connect Google Calendar to import interview events, choose exactly which calendars Pipeline can read, assign one writable calendar for synced interview events, and keep external events behind a manual review queue."
    }

    private var lastSyncValue: String {
        if let lastSyncedAt = connectedAccount?.lastSyncedAt {
            return lastSyncedAt.integrationRelativeDescription
        }
        return "Not yet"
    }

    private var lastSyncDetail: String {
        if let lastSyncedAt = connectedAccount?.lastSyncedAt {
            return lastSyncedAt.formatted(date: .abbreviated, time: .shortened)
        }
        return connectedAccount != nil ? "Run an event refresh after connecting." : "Available after Google Calendar is connected."
    }

    private var googleCalendarProviderSummary: IntegrationProviderSummary {
        let status: IntegrationProviderStatus

        if !GoogleCalendarConfiguration.isConfigured {
            status = .configurationRequired
        } else if connectedAccount != nil {
            status = .connected
        } else {
            status = .available
        }

        return IntegrationProviderSummary(
            id: .googleCalendar,
            title: "Google Calendar",
            category: "Calendar sync",
            description: "Read selected calendars, write Pipeline-managed interview events to one calendar, and keep external changes visible through review and sync state.",
            status: status,
            accountLabel: connectedAccount?.email ?? "No account connected",
            sourceSummary: subscriptions.isEmpty
                ? "No calendars loaded"
                : "\(selectedSubscriptions.count) read • \(writeTargetSubscription?.title ?? "no write target")",
            queueSummary: reviewItems.isEmpty ? "Queue clear" : "\(reviewItems.count) events waiting",
            pendingReviewCount: reviewItems.count,
            enabledSourceCount: selectedSubscriptions.count,
            totalSourceCount: subscriptions.count,
            capabilities: [
                "Interview event sync",
                "Source-level controls",
                "Review queue",
                "Linked interview tracking"
            ],
            note: !GoogleCalendarConfiguration.isConfigured
                ? "Finish the OAuth callback configuration before enabling this provider."
                    : connectedAccount != nil
                    ? "Manage authentication, read coverage, outbound write target, and interview sync decisions for this provider."
                    : "This provider is ready to connect and can be managed without redesigning the rest of the page."
        )
    }

    private var linkedInCSVProviderSummary: IntegrationProviderSummary {
        let status: IntegrationProviderStatus = importedConnections.isEmpty ? .available : .connected
        let latestLabel = latestNetworkImportBatch?.sourceFileName ?? "No CSV imported"
        let queueSummary = potentialAliasSuggestions.isEmpty
            ? "Alias review clear"
            : "\(potentialAliasSuggestions.count) alias suggestion\(potentialAliasSuggestions.count == 1 ? "" : "s")"

        return IntegrationProviderSummary(
            id: .linkedInCSV,
            title: "LinkedIn CSV",
            category: "Network import",
            description: "Import your LinkedIn connections export, keep the raw network separate from your curated contact book, and surface referral opportunities when company matches appear.",
            status: status,
            accountLabel: latestLabel,
            sourceSummary: importedConnections.isEmpty
                ? "No connections imported"
                : "\(activeImportedConnections.count) active of \(importedConnections.count) imported",
            queueSummary: queueSummary,
            pendingReviewCount: potentialAliasSuggestions.count,
            enabledSourceCount: activeImportedConnections.count,
            totalSourceCount: importedConnections.count,
            capabilities: [
                "CSV import",
                "Referral matching",
                "Contact promotion"
            ],
            note: importedConnections.isEmpty
                ? "Import the official LinkedIn connections CSV to start building Pipeline's internal network layer."
                : "Review import health, confirm company aliases, and promote useful network rows into first-class contacts."
        )
    }

    private var providerSummaries: [IntegrationProviderSummary] {
        [googleCalendarProviderSummary, linkedInCSVProviderSummary]
    }

    private var selectedProviderSummary: IntegrationProviderSummary {
        providerSummaries.first(where: { $0.id == selectedProvider }) ?? googleCalendarProviderSummary
    }

    private var connectedProviderCount: Int {
        providerSummaries.filter(\.isConnected).count
    }

    private var providerAttentionCount: Int {
        providerSummaries.filter(\.needsAttention).count
    }

    private var enabledSourceCount: Int {
        providerSummaries.reduce(0) { $0 + $1.enabledSourceCount }
    }

    private var integrationQueueCount: Int {
        reviewItems.count + potentialAliasSuggestions.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(20, mac: 18)) {
            busyBanner
            if connectedAccount == nil || importedConnections.isEmpty { connectCard }
            if connectedAccount != nil {
                providerHeading(.scheduled, "Google Calendar")
                googleAccountSection
                googleCalendarCoverageSection
            }
            if !reviewItems.isEmpty { googleReviewQueueSection }
            if !interviewLinks.isEmpty { googleLinkedInterviewsSection }
            if !importedConnections.isEmpty {
                if connectedAccount != nil { Hairline().padding(.vertical, 4) }
                providerHeading(.contacts, "LinkedIn connections")
                linkedInImportSection
                linkedInAliasSection
                linkedInConnectionsSection
            }
        }
        .task {
            await GoogleCalendarImportCoordinator.shared.restoreSessionIfPossible(in: modelContext)
        }
        .task(id: aliasSuggestionsInputKey) {
            cachedAliasSuggestions = NetworkReferralMatchingService.potentialAliasSuggestions(
                applications: applications,
                connections: importedConnections,
                aliases: companyAliases,
                dismissed: dismissedAliasSuggestions
            )
        }
        .alert("Integrations", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "An unknown error occurred.")
        }
        .fileImporter(
            isPresented: $showingLinkedInImporter,
            allowedContentTypes: [.commaSeparatedText, .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                startLinkedInImport(url: url)
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startLinkedInImport(url: URL) {
        guard !isBusy else { return }
        let container = modelContext.container

        isBusy = true
        busyMessage = "Importing LinkedIn connections…"
        linkedInImportProgress = LinkedInCSVImportProgress(processed: 0, total: 0)

        linkedInImportTask = Task { @MainActor in
            defer {
                isBusy = false
                busyMessage = nil
                linkedInImportProgress = nil
                linkedInImportTask = nil
            }

            do {
                _ = try await LinkedInCSVImportService.shared.importFile(
                    at: url,
                    container: container,
                    progress: { progress in
                        Task { @MainActor in
                            linkedInImportProgress = progress
                        }
                    }
                )
            } catch is CancellationError {
                // Silent cancel
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func cancelLinkedInImport() {
        linkedInImportTask?.cancel()
    }

    private func providerHeading(_ icon: AppIcon, _ title: String) -> some View {
        HStack(spacing: 10) {
            Icon(icon, size: DS.dense(22, mac: 17)).foregroundStyle(DS.Colors.ink)
            Text(title).typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var busyBanner: some View {
        if let busyMessage {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if linkedInImportTask == nil { ProgressView().controlSize(.small) }
                    Text(busyMessage).typography(.body).foregroundStyle(DS.Colors.ink)
                    Spacer()
                    if linkedInImportTask != nil {
                        Button("Cancel", action: cancelLinkedInImport).buttonStyle(.quiet).controlSize(.small)
                    }
                }
                if let progress = linkedInImportProgress, linkedInImportTask != nil {
                    if progress.total > 0 {
                        ProgressBar(value: progress.fraction)
                        Text("Imported \(progress.processed) of \(progress.total)").typography(.caption).foregroundStyle(DS.Colors.ink3)
                    } else {
                        Text("Preparing rows…").typography(.caption).foregroundStyle(DS.Colors.ink3)
                    }
                }
            }
            .padding(DS.Spacing.ms)
            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        }
    }

    /// What isn't connected yet: a row for each, with what it does and the button that starts it.
    private var connectCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            VStack(spacing: 0) {
                if connectedAccount == nil {
                    connectRow(.scheduled, "Google Calendar", calendarOffer, isWarning: !GoogleCalendarConfiguration.isConfigured) { connectButton }
                }
                if connectedAccount == nil && importedConnections.isEmpty { Hairline() }
                if importedConnections.isEmpty {
                    connectRow(.contacts, "LinkedIn connections", "Shows who you already know at a company. Export your connections from LinkedIn, then import the file.") { importLinkedInButton }
                }
            }
            .appCard(cornerRadius: DS.Radius.card, shadow: true)
            if connectedAccount == nil && importedConnections.isEmpty {
                SettingsFootnote("Your calendars, events to check and company names to match show here once something is connected.")
            }
        }
    }

    private var calendarOffer: String {
        if !GoogleCalendarConfiguration.isConfigured { return "This build has no Google client ID, so it can't sign in. Add GOOGLE_CLIENT_ID and GOOGLE_REVERSED_CLIENT_ID to the app target." }
        if let account { return "Connected with \(account.email) on another device. Connect here with the same account to sync from this device too." }
        return "Adds interviews from the calendars you pick, after you check them."
    }

    private func connectRow<Control: View>(_ icon: AppIcon, _ title: String, _ detail: String, isWarning: Bool = false, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: DS.Spacing.ms) {
            Icon(icon, size: DS.dense(24, mac: 20)).foregroundStyle(DS.Colors.ink2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Text(detail).typography(.footnote).foregroundStyle(isWarning ? DS.Colors.warning : DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.vertical, 14)
        .padding(.horizontal, DS.dense(DS.Spacing.md, mac: 14))
    }

    @ViewBuilder
    private var googleAccountSection: some View {
        if let connectedAccount {
            IntegrationSurfaceCard {
                VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    HStack(spacing: DS.Spacing.ms) {
                        IntegrationAvatarView(
                            name: connectedAccount.displayName ?? connectedAccount.email,
                            imageURLString: connectedAccount.avatarURLString
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(connectedAccount.displayName ?? connectedAccount.email).typography(.headline).foregroundStyle(DS.Colors.ink)
                            Text(connectedAccount.email).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                            if let lastSyncedAt = connectedAccount.lastSyncedAt {
                                Text("Checked \(lastSyncedAt.integrationRelativeDescription)").typography(.caption).foregroundStyle(DS.Colors.ink3)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: DS.Spacing.sm) { refreshEventsButton; refreshCalendarsButton; disconnectButton }
                        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                            refreshEventsButton
                            HStack(spacing: DS.Spacing.sm) { refreshCalendarsButton; disconnectButton }
                        }
                    }
                    Text("Disconnect signs out this device only. To end access everywhere, remove Pipeline in your Google Account under third-party apps and services.")
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var googleCalendarCoverageSection: some View {
        SettingsSection("Calendars", footer: subscriptions.isEmpty ? nil : "Pipeline looks for interviews in the calendars that are on, and puts the interviews you add in the one you choose.") {
            if subscriptions.isEmpty {
                SettingsRow { Text("No calendars loaded yet. Refresh calendars to list them.").typography(.body).foregroundStyle(DS.Colors.ink2) }
            } else {
                ForEach(Array(subscriptions.enumerated()), id: \.element.id) { index, subscription in
                    if index > 0 { Hairline() }
                    GoogleCalendarSubscriptionRow(
                        subscription: subscription,
                        isConnected: connectedAccount != nil,
                        isBusy: isBusy,
                        onSelectionChange: { isSelected in
                            do {
                                try GoogleCalendarImportCoordinator.shared.setCalendarSelection(
                                    subscription,
                                    isSelected: isSelected,
                                    in: modelContext
                                )
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        },
                        onSetWriteTarget: {
                            do {
                                try GoogleCalendarImportCoordinator.shared.setWriteTarget(
                                    subscription,
                                    in: modelContext
                                )
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    )
                }
            }
        }
    }

    private var googleLinkedInterviewsSection: some View {
        SettingsSection("Interviews in your calendar") {
            ForEach(Array(interviewLinks.prefix(8).enumerated()), id: \.element.id) { index, link in
                if index > 0 { Hairline() }
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(link.remoteCalendarName).typography(.body).foregroundStyle(DS.Colors.ink)
                        Text(link.ownership.displayName).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(link.syncStatus.displayName)
                        .typography(.footnote)
                        .foregroundStyle(link.syncStatus == .active ? DS.Colors.ink2 : DS.Colors.warning)
                }
            }
        }
    }

    private var googleReviewQueueSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text(reviewItems.count == 1 ? "1 event to check" : "\(reviewItems.count) events to check")
                .typography(.section)
                .foregroundStyle(DS.Colors.ink3)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(reviewItems) { record in
                GoogleCalendarImportRecordRow(
                    record: record,
                    applications: applications,
                    onAccept: { application in
                        runTask("Adding the interview…") {
                            try await GoogleCalendarImportCoordinator.shared.acceptImport(
                                record,
                                into: application,
                                in: modelContext
                            )
                        }
                    },
                    onIgnore: {
                        do {
                            try GoogleCalendarImportCoordinator.shared.ignoreImport(record, in: modelContext)
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                )
            }
        }
    }

    private var linkedInImportSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(importedConnections.count == 1 ? "1 connection" : "\(importedConnections.count) connections").typography(.headline).foregroundStyle(DS.Colors.ink)
                    if let batch = latestNetworkImportBatch {
                        Text("From \(batch.sourceFileName), imported \(batch.importedAt.integrationRelativeDescription). \(importCounts(batch))")
                            .typography(.footnote)
                            .foregroundStyle(DS.Colors.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                        if let notes = batch.notes, !notes.isEmpty {
                            Text(notes).typography(.caption).foregroundStyle(DS.Colors.ink3)
                        }
                    }
                }
                HStack(spacing: DS.Spacing.sm) {
                    importLinkedInButton
                    clearLinkedInImportButton
                }
            }
        }
    }

    private func importCounts(_ batch: NetworkImportBatch) -> String {
        var parts = ["\(batch.importedCount) new", "\(batch.updatedCount) updated"]
        if batch.skippedCount > 0 { parts.append("\(batch.skippedCount) skipped because a name or company was missing") }
        return parts.joined(separator: ", ") + "."
    }

    private var linkedInAliasSection: some View {
        VStack(alignment: .leading, spacing: DS.dense(20, mac: 18)) {
            if !potentialAliasSuggestions.isEmpty {
                SettingsSection("Same company?", footer: "Say yes when two names mean one company, so Pipeline can tell who you know there.") {
                    ForEach(Array(potentialAliasSuggestions.enumerated()), id: \.element.id) { index, suggestion in
                        if index > 0 { Hairline() }
                        SettingsRow {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(suggestion.canonicalName) and \(suggestion.aliasName)").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                                Text(suggestion.reason).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button("No") {
                                runTask("Dismissing suggestion…") {
                                    try NetworkReferralMatchingService.dismissAliasSuggestion(
                                        canonicalName: suggestion.canonicalName,
                                        aliasName: suggestion.aliasName,
                                        in: modelContext
                                    )
                                }
                            }
                            .buttonStyle(.ghost)
                            .controlSize(.small)
                            .help("These names will not be suggested again.")
                            Button("Yes") {
                                runTask("Saving company name…") {
                                    try NetworkReferralMatchingService.addAlias(
                                        canonicalName: suggestion.canonicalName,
                                        aliasName: suggestion.aliasName,
                                        in: modelContext
                                    )
                                }
                            }
                            .buttonStyle(.quiet)
                            .controlSize(.small)
                        }
                    }
                }
            }
            FormCard("Other names for a company", note: "For when LinkedIn and your applications call the same company different things.") {
                ForEach(companyAliases) { alias in
                    FormRow(alias.canonicalName) { Text(alias.aliasName).typography(.body).foregroundStyle(DS.Colors.ink) }
                    Hairline()
                }
                FormField(label: "In Pipeline", prompt: "The name on your application", text: $aliasCanonicalName, kind: .name)
                Hairline()
                FormField(label: "On LinkedIn", prompt: "The name your contacts have", text: $aliasName, kind: .name)
                Hairline()
                HStack {
                    Spacer()
                    Button("Add") {
                        runTask("Saving company name…") {
                            try await addCompanyAlias()
                        }
                    }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .disabled(aliasCanonicalName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || aliasName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .formRowFrame()
            }
        }
    }

    private var linkedInConnectionsSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                    Text("People").typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                    InsetField(icon: .search, prompt: "Search name, company or email", text: $linkedInSearchText)

                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(filteredLinkedInRowData) { rowData in
                            LinkedInImportedConnectionRow(
                                data: rowData,
                                onPromote: {
                                    let connection = rowData.connection
                                    runTask("Adding to contacts…") {
                                        _ = try NetworkReferralMatchingService.promote(
                                            connection: connection,
                                            in: modelContext
                                        )
                                    }
                                },
                                onToggleIgnored: {
                                    let connection = rowData.connection
                                    let isIgnored = rowData.status == .ignored
                                    runTask(isIgnored ? "Restoring…" : "Ignoring…") {
                                        try NetworkReferralMatchingService.setIgnored(
                                            !isIgnored,
                                            for: connection,
                                            in: modelContext
                                        )
                                    }
                                }
                            )
                        }
                    }
            }
        }
    }

    private var connectButton: some View {
        Button("Connect") {
            runTask("Connecting Google Calendar…") {
                try await GoogleCalendarImportCoordinator.shared.connect(in: modelContext)
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .fixedSize()
        .disabled(!GoogleCalendarConfiguration.isConfigured || isBusy)
        .accessibilityLabel("Connect Google Calendar")
    }

    private var refreshCalendarsButton: some View {
        Button("Refresh calendars") {
            runTask("Refreshing calendar list…") {
                try await GoogleCalendarImportCoordinator.shared.refreshCalendarList(in: modelContext)
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .disabled(isBusy)
    }

    private var refreshEventsButton: some View {
        Button("Check for interviews") {
            runTask("Checking your calendars…") {
                try await GoogleCalendarImportCoordinator.shared.syncNow(in: modelContext)
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .disabled(isBusy)
    }

    private var disconnectButton: some View {
        Button("Disconnect", role: .destructive) {
            runTask("Disconnecting Google Calendar…") {
                GoogleCalendarImportCoordinator.shared.disconnect()
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .disabled(isBusy)
    }

    private var importLinkedInButton: some View {
        Button(importedConnections.isEmpty ? "Import" : "Import again") {
            showingLinkedInImporter = true
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel("Import LinkedIn connections")
        .disabled(isBusy)
    }

    private var clearLinkedInImportButton: some View {
        Button("Remove all", role: .destructive) {
            runTask("Removing imported LinkedIn data…") {
                try LinkedInCSVImportService.shared.clearImportedConnections(in: modelContext)
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .disabled(isBusy || importedConnections.isEmpty)
    }

    private func runTask(_ message: String, _ operation: @escaping () async throws -> Void) {
        guard !isBusy else { return }

        Task { @MainActor in
            isBusy = true
            busyMessage = message
            defer {
                isBusy = false
                busyMessage = nil
            }

            do {
                try await operation()
            } catch is CancellationError {
                // The person closed the sign-in page.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func addCompanyAlias() async throws {
        try NetworkReferralMatchingService.addAlias(
            canonicalName: aliasCanonicalName,
            aliasName: aliasName,
            in: modelContext
        )
        aliasCanonicalName = ""
        aliasName = ""
    }
}

private enum IntegrationProviderID: String, Identifiable {
    case googleCalendar
    case linkedInCSV

    var id: String { rawValue }
}

private enum IntegrationProviderStatus: Equatable {
    case available
    case connected
    case configurationRequired

    var label: String {
        switch self {
        case .available:
            return "Available"
        case .connected:
            return "Connected"
        case .configurationRequired:
            return "Configuration required"
        }
    }

    var tint: Color {
        switch self {
        case .available:
            return DesignSystem.Colors.ink
        case .connected:
            return DesignSystem.Colors.ink
        case .configurationRequired:
            return DesignSystem.Colors.warning
        }
    }

    var icon: String {
        switch self {
        case .available:
            return "bolt.horizontal.circle"
        case .connected:
            return "checkmark.circle.fill"
        case .configurationRequired:
            return "wrench.and.screwdriver.fill"
        }
    }
}

private struct IntegrationProviderSummary: Identifiable {
    let id: IntegrationProviderID
    let title: String
    let category: String
    let description: String
    let status: IntegrationProviderStatus
    let accountLabel: String
    let sourceSummary: String
    let queueSummary: String
    let pendingReviewCount: Int
    let enabledSourceCount: Int
    let totalSourceCount: Int
    let capabilities: [String]
    let note: String

    var needsAttention: Bool {
        status == .configurationRequired || pendingReviewCount > 0
    }

    var isConnected: Bool {
        status == .connected
    }
}

private struct GoogleCalendarImportRecordRow: View {
    let record: GoogleCalendarImportRecord
    let applications: [JobApplication]
    let onAccept: (JobApplication) -> Void
    let onIgnore: () -> Void

    @State private var selectedApplicationID: UUID?

    private var suggestedApplication: JobApplication? {
        record.importedActivity?.application ??
        record.suggestedApplication ??
        applications.first(where: { $0.id == selectedApplicationID })
    }

    private var activeApplicationID: UUID? {
        selectedApplicationID ?? suggestedApplication?.id
    }

    private var stateTint: Color {
        switch record.state {
        case .pendingReview:
            return DesignSystem.Colors.warning
        case .imported:
            return DesignSystem.Colors.ink
        case .ignored:
            return DesignSystem.Colors.ink2
        case .upstreamDeleted:
            return DesignSystem.Colors.destructive
        case .updatePending:
            return DesignSystem.Colors.ink
        }
    }

    private var targetApplication: JobApplication? {
        applications.first(where: { $0.id == activeApplicationID })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(stateTint.opacity(0.14))
                        .frame(width: 42, height: 42)

                    Image(systemName: record.state.icon)
                        .typography(.headline)
                        .foregroundStyle(stateTint)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(record.displayTitle)
                        .typography(.headline)

                    #if os(iOS)
                    statePill
                    #endif

                    eventDetailLayout {
                        Label(record.scheduleSummary, systemImage: "calendar")
                            .fixedSize(horizontal: false, vertical: true)
                        Label(record.remoteCalendarName, systemImage: "tray")
                    }
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink2)

                    if let suggestedApplication {
                        AppLabel("\(suggestedApplication.companyName) · \(suggestedApplication.role)", icon: .ai)
                            .typography(.caption)
                            .foregroundStyle(DS.Colors.ink2)
                    }
                }

                Spacer(minLength: 0)

                #if os(macOS)
                statePill
                #endif
            }

            if let location = record.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
                Label(location, systemImage: "mappin.and.ellipse")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink2)
            }

            if let organizerEmail = record.organizerEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !organizerEmail.isEmpty {
                Label(organizerEmail, systemImage: "person.crop.circle")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink2)
            }

            if let details = record.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
                Text(details)
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink2)
                    .lineLimit(4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    )
            }

            if record.state == .upstreamDeleted {
                callout(
                    text: "This event was removed or cancelled in Google Calendar. Keep it only if the interview still belongs on the timeline.",
                    tint: DesignSystem.Colors.destructive
                )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Application")
                        .typography(.caption).fontWeight(.semibold)
                        .foregroundStyle(DS.Colors.ink2)

                    Picker("Application", selection: Binding(
                        get: { activeApplicationID },
                        set: { selectedApplicationID = $0 }
                    )) {
                        ForEach(applications) { application in
                            Text("\(application.companyName) · \(application.role)").tag(Optional(application.id))
                        }
                    }
                    .pickerStyle(.menu)

                    if suggestedApplication != nil {
                        Text("This is the closest match. Change it if it is wrong.")
                            .typography(.caption)
                            .foregroundStyle(DS.Colors.ink2)
                    }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    primaryActionButton
                    secondaryActionButton
                }

                VStack(alignment: .leading, spacing: 10) {
                    primaryActionButton
                    secondaryActionButton
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(DesignSystem.Colors.ink2.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06))
                )
        )
    }

    private var statePill: some View {
        IntegrationPill(text: record.state.displayName, systemImage: record.state.icon, tint: stateTint)
    }

    /// Side by side on the Mac, stacked on a phone.
    private var eventDetailLayout: AnyLayout {
        #if os(macOS)
        AnyLayout(HStackLayout(spacing: 12))
        #else
        AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        #endif
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        if record.state != .upstreamDeleted, let targetApplication {
            Button(record.state == .updatePending ? "Update it" : "Add interview") {
                onAccept(targetApplication)
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
        }
    }

    private var secondaryActionButton: some View {
        Button(record.state == .upstreamDeleted ? "Keep it in Pipeline" : "Ignore") {
            onIgnore()
        }
        .buttonStyle(.ghost)
        .controlSize(.small)
    }

    private func callout(text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(.warning, size: 16)
                .foregroundStyle(tint)

            Text(text)
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink2)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.10))
        )
    }
}

private struct GoogleCalendarSubscriptionRow: View {
    let subscription: GoogleCalendarSubscription
    let isConnected: Bool
    let isBusy: Bool
    let onSelectionChange: (Bool) -> Void
    let onSetWriteTarget: () -> Void

    private var tint: Color {
        if let colorHex = subscription.colorHex, let parsed = Color(googleCalendarHex: colorHex) {
            return parsed
        }
        return subscription.isSelected ? DS.Colors.ink : DS.Colors.ink3
    }

    var body: some View {
        SettingsRow {
            Circle().fill(tint).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(subscription.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(2)
                if subscription.isWriteTarget {
                    HStack(spacing: 5) {
                        Icon(.check, size: 11)
                        Text("Interviews go here")
                    }
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                } else {
                    Button("Put interviews here", action: onSetWriteTarget)
                        .buttonStyle(.plain)
                        .typography(.footnote)
                        .fontWeight(.medium)
                        .foregroundStyle(DS.Colors.ink2)
                        .disabled(!isConnected || isBusy)
                        .interactiveHandCursor()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: Binding(get: { subscription.isSelected }, set: onSelectionChange))
                .labelsHidden()
                .toggleStyle(.inkSwitch)
                .fixedSize()
                .accessibilityLabel("Look for interviews in \(subscription.title)")
                .disabled(!isConnected || isBusy)
        }
        .padding(.vertical, 4)
    }
}

private struct LinkedInConnectionRowViewData: Identifiable {
    let id: UUID
    let fullName: String
    let displayCompanyName: String
    let title: String?
    let email: String?
    let status: ImportedNetworkConnectionStatus
    let hasLinkedContact: Bool
    let connection: ImportedNetworkConnection
}

private struct LinkedInImportedConnectionRow: View {
    let data: LinkedInConnectionRowViewData
    let onPromote: () -> Void
    let onToggleIgnored: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .fill((data.status == .ignored ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink).opacity(0.14))
                    .frame(width: 40, height: 40)
                    .overlay {
                        Text(initials)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(data.status == .ignored ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink)
                    }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(data.fullName)
                            .typography(.headline)

                        IntegrationPill(
                            text: data.status.displayName,
                            systemImage: data.status.icon,
                            tint: data.status.color
                        )
                    }

                    Text(data.displayCompanyName)
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink2)

                    if let title = data.title, !title.isEmpty {
                        Text(title)
                            .typography(.caption)
                            .foregroundStyle(DS.Colors.ink2)
                    }
                }

                Spacer()
            }

            if let email = data.email, !email.isEmpty {
                Label(email, systemImage: "envelope")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink2)
            }

            HStack(spacing: 10) {
                Button(data.hasLinkedContact ? "Update contact" : "Add to contacts") {
                    onPromote()
                }
                .buttonStyle(.quiet)

                Button(data.status == .ignored ? "Restore" : "Ignore") {
                    onToggleIgnored()
                }
                .buttonStyle(.quiet)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DesignSystem.Colors.ink2.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(data.status.color.opacity(0.25))
                )
        )
    }

    private var initials: String {
        let words = data.fullName.split(whereSeparator: \.isWhitespace)
        let letters = words.prefix(2).compactMap { $0.first.map(String.init) }.joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

private struct IntegrationProviderCard: View {
    let summary: IntegrationProviderSummary
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(summary.category)
                            .typography(.caption).fontWeight(.semibold)
                            .foregroundStyle(DS.Colors.ink2)

                        Text(summary.title)
                            .typography(.headline)

                        Text(summary.description)
                            .typography(.body)
                            .foregroundStyle(DS.Colors.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    IntegrationPill(text: summary.status.label, systemImage: summary.status.icon, tint: summary.status.tint)
                }

                VStack(alignment: .leading, spacing: 10) {
                    providerFactRow("Account", value: summary.accountLabel)
                    providerFactRow("Sources", value: summary.sourceSummary)
                    providerFactRow("Queue", value: summary.queueSummary)
                }

                HStack(spacing: 8) {
                    ForEach(summary.capabilities, id: \.self) { capability in
                        IntegrationPill(text: capability, tint: DesignSystem.Colors.ink2)
                    }
                }

                HStack {
                    Text(isSelected ? "Selected" : "Manage provider")
                        .typography(.headline)
                        .foregroundStyle(isSelected ? summary.status.tint : DesignSystem.Colors.ink)
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "arrow.right.circle")
                        .foregroundStyle(isSelected ? summary.status.tint : DesignSystem.Colors.ink)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(DesignSystem.Colors.ink2.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(isSelected ? summary.status.tint.opacity(0.45) : Color.primary.opacity(0.05))
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func providerFactRow(_ label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .typography(.caption).fontWeight(.semibold)
                .foregroundStyle(DS.Colors.ink2)
                .frame(width: 54, alignment: .leading)
            Text(value)
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
    }
}

private struct IntegrationSurfaceCard<Content: View>: View {
    let prominent: Bool
    let content: Content

    init(prominent: Bool = false, @ViewBuilder content: () -> Content) {
        self.prominent = prominent
        self.content = content()
    }

    var body: some View {
        content
            .padding(DS.dense(DS.Spacing.md, mac: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }
}

/// A status word on an inset capsule; amber or red only for a warning or a failure.
private struct IntegrationPill: View {
    let text: String
    var systemImage: String? = nil
    var tint: Color = DesignSystem.Colors.ink2

    var body: some View {
        Text(text)
            .typography(.caption)
            .fontWeight(.semibold)
            .foregroundStyle(tint == DesignSystem.Colors.warning ? DS.Colors.warning : (tint == DesignSystem.Colors.destructive ? DS.Colors.destructive : DS.Colors.ink2))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(DS.Colors.inset, in: Capsule())
    }
}

private struct IntegrationAvatarView: View {
    let name: String
    let imageURLString: String?

    var body: some View {
        Group {
            if let imageURLString, let url = URL(string: imageURLString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        avatarFallback
                    }
                }
            } else {
                avatarFallback
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(Circle())
    }

    private var avatarFallback: some View {
        ZStack {
            Circle()
                .fill(DesignSystem.Colors.ink.opacity(0.16))
            Text(initials)
                .typography(.headline).fontWeight(.semibold)
                .foregroundStyle(DesignSystem.Colors.ink)
        }
    }

    private var initials: String {
        let parts = name.split(separator: " ")
        let prefix = parts.prefix(2).compactMap { $0.first }
        let value = String(prefix)
        return value.isEmpty ? "GC" : value.uppercased()
    }
}

private extension GoogleCalendarImportRecord {
    var scheduleSummary: String {
        if isAllDay {
            return "\(startDate.formatted(date: .abbreviated, time: .omitted)) · All day"
        }

        return "\(startDate.formatted(date: .abbreviated, time: .shortened)) to \(endDate.formatted(date: .omitted, time: .shortened))"
    }
}

private extension Date {
    var integrationRelativeDescription: String {
        guard abs(timeIntervalSinceNow) >= 60 else { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: self, relativeTo: .now)
    }
}

private extension Color {
    init?(googleCalendarHex hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: "#", with: "")

        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }

        let red = Double((value & 0xFF0000) >> 16) / 255
        let green = Double((value & 0x00FF00) >> 8) / 255
        let blue = Double(value & 0x0000FF) / 255

        self = Color(red: red, green: green, blue: blue)
    }
}
