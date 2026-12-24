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

    private var pendingReviewCount: Int {
        importRecords.filter { $0.state == .pendingReview }.count
    }

    private var updatePendingCount: Int {
        importRecords.filter { $0.state == .updatePending }.count
    }

    private var upstreamDeletedCount: Int {
        importRecords.filter { $0.state == .upstreamDeleted }.count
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

    private var connectionStateText: String {
        if !GoogleCalendarConfiguration.isConfigured {
            return "Configuration required"
        }
        if connectedAccount != nil {
            return "Connected"
        }
        return "Ready to connect"
    }

    private var connectionStateTint: Color {
        if !GoogleCalendarConfiguration.isConfigured {
            return DesignSystem.Colors.warning
        }
        if connectedAccount != nil {
            return DesignSystem.Colors.ink
        }
        return DesignSystem.Colors.ink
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

    private var calendarRefreshDetail: String {
        if let refreshedAt = connectedAccount?.lastCalendarListRefreshAt {
            return "Catalog refreshed \(refreshedAt.integrationRelativeDescription)"
        }
        if connectedAccount != nil {
            return "Refresh calendars to load available sources."
        }
        return "Connect first to load calendars."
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
            providerHeading(.scheduled, "Google Calendar")
            googleAccountSection
            googleCalendarCoverageSection
            googleReviewQueueSection
            googleLinkedInterviewsSection
            Hairline().padding(.vertical, 4)
            providerHeading(.contacts, "LinkedIn CSV")
            linkedInImportSection
            linkedInAliasSection
            linkedInConnectionsSection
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

    private var googleAccountSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                sectionHeader(
                    title: "Account",
                    subtitle: "Authenticate once, keep credentials in Keychain, and separate provider connection health from downstream import work.",
                    systemImage: "person.crop.circle.badge.checkmark",
                    badge: connectionStateText,
                    badgeTint: connectionStateTint
                )

                if !GoogleCalendarConfiguration.isConfigured {
                    IntegrationEmptyState(
                        title: "Google Calendar is not configured for this build",
                        message: "Add `GOOGLE_CLIENT_ID` and `GOOGLE_REVERSED_CLIENT_ID` to the Pipeline app target so the callback URL scheme is registered before sign-in starts.",
                        systemImage: "wrench.and.screwdriver.fill",
                        tint: DesignSystem.Colors.warning
                    )
                } else if let connectedAccount {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .center, spacing: 14) {
                            IntegrationAvatarView(
                                name: connectedAccount.displayName ?? connectedAccount.email,
                                imageURLString: connectedAccount.avatarURLString
                            )

                            VStack(alignment: .leading, spacing: 4) {
                                Text(connectedAccount.displayName ?? connectedAccount.email)
                                    .typography(.headline)
                                Text(connectedAccount.email)
                                    .foregroundStyle(DS.Colors.ink2)

                                if let refreshedAt = connectedAccount.lastCalendarListRefreshAt {
                                    Text("Calendar catalog refreshed \(refreshedAt.integrationRelativeDescription)")
                                        .typography(.caption)
                                        .foregroundStyle(DS.Colors.ink2)
                                }

                                #if os(iOS)
                                if let lastSyncedAt = connectedAccount.lastSyncedAt {
                                    Text("Events synced \(lastSyncedAt.integrationRelativeDescription)")
                                        .typography(.caption)
                                        .foregroundStyle(DS.Colors.ink2)
                                }
                                #endif
                            }

                            Spacer(minLength: 0)

                            #if os(macOS)
                            VStack(alignment: .trailing, spacing: 6) {
                                IntegrationPill(text: "Read-only access", systemImage: "lock.shield", tint: DesignSystem.Colors.ink)
                                if let lastSyncedAt = connectedAccount.lastSyncedAt {
                                    Text("Events synced \(lastSyncedAt.integrationRelativeDescription)")
                                        .typography(.caption)
                                        .foregroundStyle(DS.Colors.ink2)
                                }
                            }
                            #endif
                        }

                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) {
                                refreshCalendarsButton
                                refreshEventsButton
                                disconnectButton
                            }

                            VStack(alignment: .leading, spacing: 10) {
                                refreshCalendarsButton
                                refreshEventsButton
                                disconnectButton
                            }
                        }

                        Text("Disconnect signs out this device only. To remove Pipeline's access on every device, open your Google Account's settings and look under third-party apps and services.")
                            .typography(.footnote)
                            .foregroundStyle(DS.Colors.ink2)

                        Text("Pipeline reads selected calendars, writes Pipeline-managed interview events to one chosen calendar, and still holds unmatched external events in a review queue.")
                            .typography(.body)
                            .foregroundStyle(DS.Colors.ink2)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        IntegrationEmptyState(
                            title: account == nil ? "No Google account connected" : "Not connected on this device",
                            message: account.map { "Pipeline follows \($0.email). Connect with that account to sync from this device too. Another account takes its place on every device." } ?? "Connect Google Calendar to start importing interview events. Pipeline reads only the calendars you select and holds each event in a review queue first.",
                            systemImage: "person.crop.circle.badge.plus",
                            tint: DesignSystem.Colors.ink
                        )

                        connectButton
                    }
                }
            }
        }
    }

    private var googleCalendarCoverageSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                sectionHeader(
                    title: "Calendars watched",
                    subtitle: "Choose which Google calendars Pipeline can scan for interview activity. Only selected calendars participate in sync.",
                    systemImage: "calendar",
                    badge: subscriptions.isEmpty ? "Not loaded" : "\(selectedSubscriptions.count) Read • \(writeTargetSubscription == nil ? "No write target" : "Write ready")",
                    badgeTint: subscriptions.isEmpty ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink
                )

                if subscriptions.isEmpty {
                    IntegrationEmptyState(
                        title: connectedAccount != nil ? "No calendars loaded yet" : "Connect Google Calendar to load calendars",
                        message: connectedAccount != nil ? "Refresh calendars to discover the sources available under this Google account." : "Once connected, Pipeline will list each Google calendar here so you can explicitly control import coverage.",
                        systemImage: "calendar.badge.exclamationmark",
                        tint: connectedAccount != nil ? DesignSystem.Colors.ink : DesignSystem.Colors.ink2
                    )
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("\(selectedSubscriptions.count) read calendar\(selectedSubscriptions.count == 1 ? "" : "s") selected")
                                .typography(.body)
                            Spacer()
                            Text(calendarRefreshDetail)
                                .typography(.caption)
                                .foregroundStyle(DS.Colors.ink2)
                        }

                        ForEach(subscriptions) { subscription in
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
        }
    }

    private var googleLinkedInterviewsSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                sectionHeader(
                    title: "Linked interviews",
                    subtitle: "Track Pipeline-managed interview links separately from the external review queue so drift, deletions, and permission issues are visible.",
                    systemImage: "link",
                    badge: interviewLinks.isEmpty ? "None" : "\(interviewLinks.count) Linked",
                    badgeTint: interviewLinks.isEmpty ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink
                )

                if interviewLinks.isEmpty {
                    IntegrationEmptyState(
                        title: "No managed interview links yet",
                        message: "Once Pipeline creates or accepts synced interview events, their link health will appear here.",
                        systemImage: "link.badge.plus",
                        tint: DesignSystem.Colors.ink2
                    )
                } else {
                    ForEach(interviewLinks.prefix(8)) { link in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: link.syncStatus.icon)
                                .foregroundStyle(link.syncStatus == .active ? DesignSystem.Colors.ink : DesignSystem.Colors.warning)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(link.remoteCalendarName)
                                    .typography(.headline)
                                Text(link.ownership.displayName)
                                    .typography(.caption)
                                    .foregroundStyle(DS.Colors.ink2)
                            }

                            Spacer()

                            IntegrationPill(
                                text: link.syncStatus.displayName,
                                systemImage: link.syncStatus.icon,
                                tint: link.syncStatus == .active ? DesignSystem.Colors.ink : DesignSystem.Colors.warning
                            )
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(DesignSystem.Colors.ink2.opacity(0.07))
                        )
                    }
                }
            }
        }
    }

    private var googleReviewQueueSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                sectionHeader(
                    title: "Review queue",
                    subtitle: "Every Google Calendar event is held here until you decide whether Pipeline should create, update, or ignore the corresponding application activity.",
                    systemImage: "tray.full",
                    badge: reviewItems.isEmpty ? "Clear" : "\(reviewItems.count) Waiting",
                    badgeTint: reviewItems.isEmpty ? DesignSystem.Colors.ink : DesignSystem.Colors.warning
                )

                if reviewItems.isEmpty {
                    IntegrationEmptyState(
                        title: "No calendar events need review right now",
                        message: connectedAccount != nil ? "New imports, updates, or cancelled calendar events will appear here for approval." : "Once Google Calendar is connected and calendars are selected, pending interview events will appear here for review.",
                        systemImage: "checkmark.seal.fill",
                        tint: DesignSystem.Colors.ink
                    )
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            if pendingReviewCount > 0 {
                                IntegrationPill(text: "\(pendingReviewCount) new", systemImage: "tray.and.arrow.down", tint: DesignSystem.Colors.warning)
                            }
                            if updatePendingCount > 0 {
                                IntegrationPill(text: "\(updatePendingCount) updates", systemImage: "arrow.triangle.2.circlepath", tint: DesignSystem.Colors.ink)
                            }
                            if upstreamDeletedCount > 0 {
                                IntegrationPill(text: "\(upstreamDeletedCount) removed upstream", systemImage: "trash.slash", tint: DesignSystem.Colors.destructive)
                            }
                        }

                        ForEach(reviewItems) { record in
                            GoogleCalendarImportRecordRow(
                                record: record,
                                applications: applications,
                                onAccept: { application in
                                    runTask("Importing interview event…") {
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
            }
        }
    }

    private var linkedInImportSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                sectionHeader(
                    title: "Import connections",
                    subtitle: "Bring in the official LinkedIn connections CSV, preserve it as a separate network layer, and keep your contact book curated.",
                    systemImage: "square.and.arrow.down",
                    badge: importedConnections.isEmpty ? "Ready" : "\(importedConnections.count) Imported",
                    badgeTint: importedConnections.isEmpty ? DesignSystem.Colors.ink : DesignSystem.Colors.ink
                )

                if let latestNetworkImportBatch {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(latestNetworkImportBatch.sourceFileName)
                                    .typography(.headline)
                                Text("Imported \(latestNetworkImportBatch.importedAt.integrationRelativeDescription)")
                                    .typography(.caption)
                                    .foregroundStyle(DS.Colors.ink2)
                            }

                            Spacer()

                            IntegrationPill(text: latestNetworkImportBatch.provider.displayName, tint: DesignSystem.Colors.ink)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                            IntegrationMetricCard(
                                title: "New rows",
                                value: "\(latestNetworkImportBatch.importedCount)",
                                detail: "Fresh LinkedIn connections added during the last import.",
                                systemImage: "plus.circle",
                                tint: DesignSystem.Colors.ink
                            )
                            IntegrationMetricCard(
                                title: "Updated rows",
                                value: "\(latestNetworkImportBatch.updatedCount)",
                                detail: "Existing network rows refreshed from the latest file.",
                                systemImage: "arrow.triangle.2.circlepath",
                                tint: DesignSystem.Colors.ink
                            )
                            IntegrationMetricCard(
                                title: "Skipped rows",
                                value: "\(latestNetworkImportBatch.skippedCount)",
                                detail: "Rows skipped because required identity data was missing.",
                                systemImage: "forward",
                                tint: DesignSystem.Colors.ink2
                            )
                        }

                        if let notes = latestNetworkImportBatch.notes, !notes.isEmpty {
                            Text(notes)
                                .typography(.caption)
                                .foregroundStyle(DS.Colors.ink2)
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.primary.opacity(0.04))
                                )
                        }
                    }
                } else {
                    IntegrationEmptyState(
                        title: "No LinkedIn CSV imported yet",
                        message: "Export your first-degree connections from LinkedIn, then import the CSV here to let Pipeline suggest referral opportunities when company matches appear.",
                        systemImage: "tray.and.arrow.down",
                        tint: DesignSystem.Colors.ink
                    )
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        importLinkedInButton
                        clearLinkedInImportButton
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        importLinkedInButton
                        clearLinkedInImportButton
                    }
                }
            }
        }
    }

    private var linkedInAliasSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                sectionHeader(
                    title: "Company aliases",
                    subtitle: "Use exact normalized matching by default, then confirm aliases when imported company names vary from the names used in your applications.",
                    systemImage: "arrow.left.arrow.right.square",
                    badge: potentialAliasSuggestions.isEmpty ? "No suggestions" : "\(potentialAliasSuggestions.count) Suggested",
                    badgeTint: potentialAliasSuggestions.isEmpty ? DesignSystem.Colors.ink2 : DesignSystem.Colors.warning
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text("Add alias manually")
                        .typography(.headline)

                    TextField("Application company name", text: $aliasCanonicalName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Imported company alias", text: $aliasName)
                        .textFieldStyle(.roundedBorder)

                    Button("Add alias") {
                        runTask("Saving company alias…") {
                            try await addCompanyAlias()
                        }
                    }
                    .buttonStyle(.ink)
                    .disabled(aliasCanonicalName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || aliasName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !potentialAliasSuggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Suggested aliases")
                            .typography(.headline)

                        ForEach(potentialAliasSuggestions) { suggestion in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(suggestion.canonicalName) ↔ \(suggestion.aliasName)")
                                        .typography(.headline)
                                    Text(suggestion.reason)
                                        .typography(.caption)
                                        .foregroundStyle(DS.Colors.ink2)
                                }

                                Spacer()

                                HStack(spacing: 8) {
                                    Button("Dismiss") {
                                        runTask("Dismissing suggestion…") {
                                            try NetworkReferralMatchingService.dismissAliasSuggestion(
                                                canonicalName: suggestion.canonicalName,
                                                aliasName: suggestion.aliasName,
                                                in: modelContext
                                            )
                                        }
                                    }
                                    .buttonStyle(.quiet)
                                    .help("Hide this suggestion. These names will not be suggested again.")

                                    Button("Confirm") {
                                        runTask("Saving company alias…") {
                                            try NetworkReferralMatchingService.addAlias(
                                                canonicalName: suggestion.canonicalName,
                                                aliasName: suggestion.aliasName,
                                                in: modelContext
                                            )
                                        }
                                    }
                                    .buttonStyle(.ink)
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(DesignSystem.Colors.ink2.opacity(0.07))
                            )
                        }
                    }
                }

                if !companyAliases.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Confirmed aliases")
                            .typography(.headline)

                        ForEach(companyAliases) { alias in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(alias.canonicalName)
                                        .typography(.headline)
                                    Text(alias.aliasName)
                                        .typography(.caption)
                                        .foregroundStyle(DS.Colors.ink2)
                                }

                                Spacer()
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(DesignSystem.Colors.ink2.opacity(0.07))
                            )
                        }
                    }
                }
            }
        }
    }

    private var linkedInConnectionsSection: some View {
        IntegrationSurfaceCard {
            VStack(alignment: .leading, spacing: 18) {
                sectionHeader(
                    title: "Imported connections",
                    subtitle: "Search the imported LinkedIn network, promote the right people into your contact book, and ignore rows that should stop influencing referral suggestions.",
                    systemImage: "person.3",
                    badge: filteredImportedConnections.isEmpty ? "Empty" : "\(filteredImportedConnections.count) Visible",
                    badgeTint: filteredImportedConnections.isEmpty ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink
                )

                if importedConnections.isEmpty {
                    IntegrationEmptyState(
                        title: "Import a LinkedIn CSV to populate the network directory",
                        message: "Once imported, you can review individual rows here, promote useful people into saved contacts, and hide irrelevant matches.",
                        systemImage: "person.crop.circle.badge.plus",
                        tint: DesignSystem.Colors.ink2
                    )
                } else {
                    TextField("Search by name, company, or email", text: $linkedInSearchText)
                        .textFieldStyle(.roundedBorder)

                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(filteredLinkedInRowData) { rowData in
                            LinkedInImportedConnectionRow(
                                data: rowData,
                                onPromote: {
                                    let connection = rowData.connection
                                    runTask("Promoting contact…") {
                                        _ = try NetworkReferralMatchingService.promote(
                                            connection: connection,
                                            in: modelContext
                                        )
                                    }
                                },
                                onToggleIgnored: {
                                    let connection = rowData.connection
                                    let isIgnored = rowData.status == .ignored
                                    runTask(isIgnored ? "Restoring network row…" : "Ignoring network row…") {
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
    }

    private var connectButton: some View {
        Button("Connect Google Calendar") {
            runTask("Connecting Google Calendar…") {
                try await GoogleCalendarImportCoordinator.shared.connect(in: modelContext)
            }
        }
        .buttonStyle(.ink)
        .controlSize(.regular)
        .disabled(!GoogleCalendarConfiguration.isConfigured || isBusy)
    }

    private var refreshCalendarsButton: some View {
        Button("Refresh calendars") {
            runTask("Refreshing calendar list…") {
                try await GoogleCalendarImportCoordinator.shared.refreshCalendarList(in: modelContext)
            }
        }
        .buttonStyle(.quiet)
        .disabled(isBusy)
    }

    private var refreshEventsButton: some View {
        Button("Refresh events") {
            runTask("Refreshing calendar events…") {
                try await GoogleCalendarImportCoordinator.shared.syncNow(in: modelContext)
            }
        }
        .buttonStyle(.ink)
        .disabled(isBusy)
    }

    private var disconnectButton: some View {
        Button("Disconnect", role: .destructive) {
            runTask("Disconnecting Google Calendar…") {
                GoogleCalendarImportCoordinator.shared.disconnect()
            }
        }
        .buttonStyle(.quiet)
        .disabled(isBusy)
    }

    private var importLinkedInButton: some View {
        Button("Import CSV") {
            showingLinkedInImporter = true
        }
        .buttonStyle(.ink)
        .controlSize(.regular)
        .disabled(isBusy)
    }

    private var clearLinkedInImportButton: some View {
        Button("Clear imported network", role: .destructive) {
            runTask("Removing imported LinkedIn data…") {
                try LinkedInCSVImportService.shared.clearImportedConnections(in: modelContext)
            }
        }
        .buttonStyle(.quiet)
        .disabled(isBusy || importedConnections.isEmpty)
    }

    private func sectionHeader(
        title: String,
        subtitle: String,
        systemImage: String,
        badge: String,
        badgeTint: Color
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
                Text(subtitle).typography(.footnote).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            IntegrationPill(text: badge, tint: badgeTint)
        }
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
                    text: "This event was removed or cancelled in Google Calendar. Keep the existing Pipeline activity only if it should remain in the application timeline.",
                    tint: DesignSystem.Colors.destructive
                )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Link to application")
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
                        Text("Pipeline preselected the most likely matching application. You can change it before importing.")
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
            Button(record.state == .updatePending ? "Apply update" : "Import activity") {
                onAccept(targetApplication)
            }
            .buttonStyle(.ink)
        }
    }

    private var secondaryActionButton: some View {
        Button(record.state == .upstreamDeleted ? "Keep local activity" : "Ignore") {
            onIgnore()
        }
        .buttonStyle(.quiet)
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
        return subscription.isSelected ? DesignSystem.Colors.ink : DesignSystem.Colors.ink2
    }

    var body: some View {
        content
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DesignSystem.Colors.ink2.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(subscription.isSelected ? tint.opacity(0.35) : Color.primary.opacity(0.05))
                )
        )
    }

    #if os(macOS)
    private var content: some View {
        HStack(spacing: 14) {
            swatch

            VStack(alignment: .leading, spacing: 5) {
                titleRow

                HStack(spacing: 12) {
                    ForEach(statusParts, id: \.self) { Text($0) }
                }
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink2)
            }

            Spacer()

            HStack(spacing: 10) {
                writeTargetButton
                readToggle
            }
        }
    }
    #else
    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                swatch
                titleRow
                Spacer(minLength: 0)
                readToggle
            }
            Text(statusParts.joined(separator: " · "))
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink2)
            writeTargetButton
        }
    }
    #endif

    private var swatch: some View {
        Circle()
            .fill(tint)
            .frame(width: 10, height: 10)
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            Text(subscription.title)
                .typography(.headline)
                .layoutPriority(1)

            if subscription.isPrimary {
                IntegrationPill(text: "Primary", tint: DesignSystem.Colors.ink2)
                    .fixedSize()
            }
        }
    }

    private var statusParts: [String] {
        var parts = [subscription.isSelected ? "Read enabled" : "Read disabled"]
        if subscription.isWriteTarget { parts.append("Write target") }
        if let lastSyncedAt = subscription.lastSyncedAt {
            parts.append("Last synced \(lastSyncedAt.integrationRelativeDescription)")
        }
        return parts
    }

    @ViewBuilder
    private var writeTargetButton: some View {
        if subscription.isWriteTarget {
            Button("Write target") {
                onSetWriteTarget()
            }
            .buttonStyle(.ink)
            .disabled(!isConnected || isBusy)
        } else {
            Button("Use for writes") {
                onSetWriteTarget()
            }
            .buttonStyle(.quiet)
            .disabled(!isConnected || isBusy)
        }
    }

    private var readToggle: some View {
        Toggle("", isOn: Binding(
            get: { subscription.isSelected },
            set: onSelectionChange
        ))
        .labelsHidden()
        .accessibilityLabel("Read \(subscription.title)")
        .disabled(!isConnected || isBusy)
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
                Button(data.hasLinkedContact ? "Refresh contact" : "Promote to contact") {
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


private struct IntegrationMetricCard: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).typography(.title).monospacedDigit().foregroundStyle(DS.Colors.ink)
            Text(title).typography(.footnote).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
            Text(detail).typography(.caption).foregroundStyle(DS.Colors.ink3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(DS.Spacing.ms)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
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


private struct IntegrationEmptyState: View {
    let title: String
    let message: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(tint == DesignSystem.Colors.warning ? DS.Colors.warning : DS.Colors.ink)
            Text(message).typography(.footnote).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
