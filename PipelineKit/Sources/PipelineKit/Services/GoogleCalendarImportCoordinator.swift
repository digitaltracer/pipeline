import Foundation
import SwiftData

@MainActor
public final class GoogleCalendarImportCoordinator {
    public static let shared = GoogleCalendarImportCoordinator()

    private let oauthService: GoogleOAuthService
    private let calendarService: GoogleCalendarService
    private let interviewSyncCoordinator: GoogleCalendarInterviewSyncCoordinator
    private let notifications: () -> NotificationService
    private var syncing: Task<Void, Error>?

    init(
        oauthService: GoogleOAuthService? = nil,
        calendarService: GoogleCalendarService = .shared,
        interviewSyncCoordinator: GoogleCalendarInterviewSyncCoordinator? = nil,
        notifications: @escaping () -> NotificationService = { .shared }
    ) {
        self.notifications = notifications
        self.oauthService = oauthService ?? .shared
        self.calendarService = calendarService
        self.interviewSyncCoordinator = interviewSyncCoordinator ?? .shared
    }

    private var connection: GoogleCalendarConnection { oauthService.connection }

    /// Call once at launch, before any screen asks whether Google Calendar is connected.
    public func loadSavedSignIn() {
        oauthService.loadSavedSignIn()
    }

    public func restoreSessionIfPossible(in context: ModelContext) async {
        tidy(in: context)
        // iCloud can remove an interview without this device's reminders for it.
        if let activities = try? context.fetch(FetchDescriptor<ApplicationActivity>()) {
            await notifications().removeInterviewNotifications(exceptFor: Set(activities.map(\.id)))
        }

        guard case .restored(let credentials) = await oauthService.restorePreviousSession() else { return }
        // Another device may have moved Pipeline to a different Google account; signing in here again is up to the person.
        if let account = fetchAccount(in: context), !connection.isConnected(to: account) { return }

        do {
            try upsertAccount(with: credentials, in: context)
        } catch {
            context.rollback()
        }
    }

    /// Folds duplicates that iCloud brought in, unless a sync is holding on to rows.
    private func tidy(in context: ModelContext) {
        guard syncing == nil else { return }
        try? foldDuplicates(in: context)
    }

    private func foldDuplicates(in context: ModelContext) throws {
        guard !interviewSyncCoordinator.isWriting else { return }
        try GoogleCalendarDuplicateMerger.merge(in: context)
    }

    public func connect(in context: ModelContext) async throws {
        let credentials = try await oauthService.signIn()
        try upsertAccount(with: credentials, in: context)
        try await refreshCalendarList(in: context)
        try await syncNow(in: context)
    }

    /// Signs out this device only; other devices stay connected.
    public func disconnect() {
        oauthService.disconnect()
    }

    public func refreshCalendarList(in context: ModelContext) async throws {
        let accessToken = try await oauthService.accessToken()
        let calendars = try await calendarService.fetchCalendars(accessToken: accessToken)
        try upsertSubscriptions(calendars, in: context)
    }

    public func syncIfNeeded(in context: ModelContext) async {
        guard let account = fetchAccount(in: context), connection.isConnected(to: account) else { return }
        do {
            if account.lastSyncedAt == nil || abs(account.lastSyncedAt?.timeIntervalSinceNow ?? 0) > 60 {
                try await syncNow(in: context)
            }
        } catch {
            // Ignore transient sync failures during passive refresh.
        }
    }

    /// One sync at a time, so an earlier answer can't overwrite a later sync position.
    public func syncNow(in context: ModelContext, referenceDate: Date = Date()) async throws {
        while let syncing { _ = await syncing.result }
        let task = Task {
            defer { syncing = nil }
            try await performSync(in: context, referenceDate: referenceDate)
        }
        syncing = task
        try await task.value
    }

    private func performSync(in context: ModelContext, referenceDate: Date) async throws {
        guard connection.isConnected(to: fetchAccount(in: context)) else { return }

        let accessToken = try await oauthService.accessToken()
        try foldDuplicates(in: context)
        let calendarIDs = fetchSelectedSubscriptions(in: context).map(\.calendarID)
        guard !calendarIDs.isEmpty else { return }

        for calendarID in calendarIDs {
            guard let subscription = fetchSubscription(calendarID, in: context) else { continue }
            let title = subscription.title
            let syncToken = subscription.syncToken

            let response: GoogleCalendarSyncResponse
            do {
                response = try await calendarService.syncEvents(
                    calendarID: calendarID,
                    calendarName: title,
                    accessToken: accessToken,
                    syncToken: syncToken,
                    referenceDate: referenceDate
                )
            } catch let error as GoogleCalendarServiceError where error == .invalidSyncToken {
                response = try await calendarService.syncEvents(
                    calendarID: calendarID,
                    calendarName: title,
                    accessToken: accessToken,
                    syncToken: nil,
                    referenceDate: referenceDate
                )
            }
            await apply(response.events, calendarID: calendarID, calendarName: title, in: context)

            // iCloud may have replaced the row while Google was answering.
            guard let subscription = fetchSubscription(calendarID, in: context) else { continue }
            subscription.syncToken = response.nextSyncToken
            subscription.lastSyncedAt = referenceDate
            subscription.updateTimestamp()
        }

        if let account = fetchAccount(in: context) {
            account.lastSyncedAt = referenceDate
            account.updateTimestamp()
        }
        try context.save()
        try foldDuplicates(in: context)
    }

    public func setCalendarSelection(
        _ subscription: GoogleCalendarSubscription,
        isSelected: Bool,
        in context: ModelContext
    ) throws {
        subscription.isSelected = isSelected
        if !isSelected {
            subscription.syncToken = nil
        }
        subscription.updateTimestamp()
        try context.save()
    }

    public func setWriteTarget(
        _ subscription: GoogleCalendarSubscription,
        in context: ModelContext
    ) throws {
        for candidate in fetchSubscriptions(in: context) {
            candidate.isWriteTarget = candidate.id == subscription.id
            candidate.updateTimestamp()
        }
        try context.save()
    }

    public func acceptImport(
        _ record: GoogleCalendarImportRecord,
        into application: JobApplication,
        in context: ModelContext
    ) async throws {
        let activity: ApplicationActivity
        let eventPayload = record.eventPayload

        if let importedActivity = record.importedActivity {
            activity = importedActivity
        } else if let alreadyImported = importedInterview(for: record, in: application, context: context) {
            activity = alreadyImported
            if alreadyImported.importRecord == nil { record.importedActivity = alreadyImported }
        } else if let existingNearby = dedupeCandidate(for: application, event: eventPayload) {
            activity = existingNearby
            record.importedActivity = existingNearby
        } else {
            activity = ApplicationActivity(kind: .interview, application: application)
            context.insert(activity)
            application.addActivity(activity)
            record.importedActivity = activity
        }

        let imported = ImportedInterview(record)
        activity.kind = .interview
        activity.occurredAt = imported.occurredAt
        activity.scheduledDurationMinutes = imported.durationMinutes
        activity.interviewStage = imported.stage
        activity.notes = imported.notes
        activity.emailSubject = nil
        activity.emailBodySnapshot = nil
        activity.updateTimestamp()

        record.suggestedApplication = application
        record.state = .imported
        record.updateTimestamp()

        syncInterviewState(for: application, context: context)

        try context.save()
        try await interviewSyncCoordinator.syncImportedInterview(
            activity,
            application: application,
            remoteEvent: eventPayload,
            in: context
        )
        tidy(in: context)
    }

    /// The interview another row for the same event already became, on this device or another.
    private func importedInterview(
        for record: GoogleCalendarImportRecord,
        in application: JobApplication,
        context: ModelContext
    ) -> ApplicationActivity? {
        let linkedIDs = Set(
            interviewSyncCoordinator.fetchLinks(forRemoteEventID: record.remoteEventID, in: context)
                .filter { $0.ownership == .importedExternal && $0.remoteCalendarID == record.remoteCalendarID }
                .map(\.activityID)
        )
        return application.sortedInterviewActivities.first { linkedIDs.contains($0.id) }
    }

    public func ignoreImport(_ record: GoogleCalendarImportRecord, in context: ModelContext) throws {
        record.state = record.importedActivity == nil ? .ignored : .imported
        record.updateTimestamp()
        try context.save()
    }

    /// `isConnected` syncs and is only read by versions before sign-in was kept per device: set on success, never cleared.
    private func upsertAccount(with credentials: GoogleOAuthCredentialBundle, in context: ModelContext) throws {
        let account: GoogleCalendarAccount
        if let existing = fetchAccount(in: context) {
            guard !existing.isConnected
                || existing.googleUserID != credentials.googleUserID
                || existing.email != credentials.email
                || existing.displayName != credentials.displayName
                || existing.avatarURLString != credentials.avatarURLString
            else { return }
            account = existing
        } else {
            account = GoogleCalendarAccount(googleUserID: credentials.googleUserID, email: credentials.email)
            context.insert(account)
        }

        account.googleUserID = credentials.googleUserID
        account.email = credentials.email
        account.displayName = credentials.displayName
        account.avatarURLString = credentials.avatarURLString
        account.isConnected = true
        account.updateTimestamp()
        try context.save()
    }

    private func upsertSubscriptions(_ calendars: [GoogleCalendarListEntry], in context: ModelContext) throws {
        let existing = fetchSubscriptions(in: context)
        let existingByID = Dictionary(existing.map { ($0.calendarID, $0) }, uniquingKeysWith: { first, _ in first })
        let hasSelection = existing.contains(where: \.isSelected)
        let hasWriteTarget = existing.contains(where: \.isWriteTarget)

        for entry in calendars {
            let subscription = existingByID[entry.id] ?? GoogleCalendarSubscription(
                calendarID: entry.id,
                title: entry.title
            )
            if subscription.modelContext == nil {
                context.insert(subscription)
            }
            subscription.title = entry.title
            subscription.colorHex = entry.colorHex
            subscription.isPrimary = entry.isPrimary
            if !hasSelection {
                subscription.isSelected = entry.isPrimary
            }
            if !hasWriteTarget {
                subscription.isWriteTarget = entry.isPrimary
            }
            subscription.updateTimestamp()
        }

        let incomingIDs = Set(calendars.map(\.id))
        for subscription in existing where !incomingIDs.contains(subscription.calendarID) {
            context.delete(subscription)
        }

        if let account = fetchAccount(in: context) {
            account.lastCalendarListRefreshAt = Date()
            account.updateTimestamp()
        }

        try context.save()
    }

    private func apply(
        _ events: [GoogleCalendarEventPayload],
        calendarID: String,
        calendarName: String,
        in context: ModelContext
    ) async {
        // Rows are looked up after the last wait, since iCloud can remove one during any of them.
        var unlinked: [GoogleCalendarEventPayload] = []
        for event in events {
            let links = interviewSyncCoordinator.fetchLinks(forRemoteEventID: event.eventID, in: context)
            guard !links.isEmpty else {
                unlinked.append(event)
                continue
            }
            for linkID in links.map(\.id) {
                guard let link = interviewSyncCoordinator.fetchLink(id: linkID, in: context) else { continue }
                await interviewSyncCoordinator.applyRemoteEvent(event, to: link, in: context)
            }
        }
        queue(unlinked, calendarID: calendarID, calendarName: calendarName, in: context)
    }

    private func queue(
        _ events: [GoogleCalendarEventPayload],
        calendarID: String,
        calendarName: String,
        in context: ModelContext
    ) {
        guard !events.isEmpty else { return }
        let applications = fetchApplications(in: context)
        let aliases = fetchCompanyAliases(in: context)
        let recordsByID = Dictionary(
            fetchImportRecords(for: calendarID, in: context).map { ($0.remoteEventID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for event in events {
            if interviewSyncCoordinator.isOwnEvent(event, in: context) {
                continue
            }

            if event.status.lowercased() == "cancelled", recordsByID[event.eventID] == nil {
                continue
            }

            let suggestion = GoogleCalendarMatchingService.bestMatch(
                for: event,
                among: applications,
                aliases: aliases
            )?.application
            let record = recordsByID[event.eventID] ?? GoogleCalendarImportRecord(
                remoteCalendarID: calendarID,
                remoteCalendarName: calendarName,
                remoteEventID: event.eventID,
                startDate: event.startDate,
                endDate: event.endDate,
                suggestedApplication: suggestion
            )

            let previousETag = record.remoteETag
            // A device reading from an older sync position sees events that were already decided.
            let isDecided = record.state == .ignored || (record.state == .imported && record.importedActivity != nil)
            let isUnchanged = record.modelContext != nil && previousETag == event.etag

            if record.modelContext == nil {
                context.insert(record)
            }

            record.remoteCalendarID = calendarID
            record.remoteCalendarName = calendarName
            record.remoteETag = event.etag
            record.remoteStatus = event.status
            record.htmlLink = event.htmlLink
            record.summary = event.summary
            record.location = event.location
            record.details = event.details
            record.organizerEmail = event.organizerEmail
            record.startDate = event.startDate
            record.endDate = event.endDate
            record.isAllDay = event.isAllDay
            record.lastSeenAt = Date()
            record.suggestedApplication = record.importedActivity?.application ?? suggestion

            if isDecided, isUnchanged {
                // The decision stands.
            } else if event.status.lowercased() == "cancelled" {
                record.state = .upstreamDeleted
            } else if record.importedActivity == nil {
                record.state = .pendingReview
            } else if previousETag != nil, previousETag != event.etag {
                record.state = .updatePending
            }

            record.updateTimestamp()
        }
    }

    private func syncInterviewState(for application: JobApplication, context: ModelContext) {
        let latestInterviewStage = application.sortedActivities
            .filter { $0.kind == .interview }
            .compactMap(\.interviewStage)
            .sorted { $0.sortOrder > $1.sortOrder }
            .first

        application.interviewStage = latestInterviewStage

        if latestInterviewStage != nil && (application.status == .saved || application.status == .applied) {
            let previousStatus = application.status
            application.status = .interviewing
            ApplicationTimelineRecorderService.recordStatusChange(
                for: application,
                from: previousStatus,
                to: application.status,
                in: context
            )
        }
    }

    private func fetchAccount(in context: ModelContext) -> GoogleCalendarAccount? {
        GoogleCalendarAccount.followed(in: context)
    }

    private func fetchSubscription(_ calendarID: String, in context: ModelContext) -> GoogleCalendarSubscription? {
        GoogleCalendarDuplicateMerger.oldestFirst(
            fetchSubscriptions(in: context).filter { $0.calendarID == calendarID }, \.createdAt, \.id
        ).first
    }

    private func fetchSubscriptions(in context: ModelContext) -> [GoogleCalendarSubscription] {
        let descriptor = FetchDescriptor<GoogleCalendarSubscription>(
            sortBy: [SortDescriptor(\.title)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    private func fetchSelectedSubscriptions(in context: ModelContext) -> [GoogleCalendarSubscription] {
        fetchSubscriptions(in: context).filter { $0.isSelected || $0.isWriteTarget }
    }

    private func fetchImportRecords(for calendarID: String, in context: ModelContext) -> [GoogleCalendarImportRecord] {
        let descriptor = FetchDescriptor<GoogleCalendarImportRecord>()
        return ((try? context.fetch(descriptor)) ?? []).filter { $0.remoteCalendarID == calendarID }
    }

    private func fetchApplications(in context: ModelContext) -> [JobApplication] {
        let descriptor = FetchDescriptor<JobApplication>()
        return (try? context.fetch(descriptor)) ?? []
    }

    private func fetchCompanyAliases(in context: ModelContext) -> [CompanyAlias] {
        let descriptor = FetchDescriptor<CompanyAlias>()
        return (try? context.fetch(descriptor)) ?? []
    }

    private func dedupeCandidate(
        for application: JobApplication,
        event: GoogleCalendarEventPayload
    ) -> ApplicationActivity? {
        application.sortedInterviewActivities.first { activity in
            let delta = abs(activity.occurredAt.timeIntervalSince(event.startDate))
            return delta <= 2 * 60 * 60
        }
    }
}
