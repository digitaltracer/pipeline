import Foundation
import SwiftData

@MainActor
public final class GoogleCalendarInterviewSyncCoordinator {
    public static let shared = GoogleCalendarInterviewSyncCoordinator()

    private enum MetadataKey {
        static let managedBy = "pipelineManagedBy"
        static let applicationID = "pipelineApplicationID"
        static let activityID = "pipelineActivityID"
        static let eventKind = "pipelineEventKind"
        static let sourceEvent = "pipelineSourceEvent"
    }

    private let calendarService: GoogleCalendarService
    private let connection: GoogleCalendarConnection
    private let notifications: () -> NotificationService
    private let accessTokenProvider: @Sendable () async throws -> String
    private var openWrites = 0

    /// True while a request to Google holds on to a link, which must not be folded away meanwhile.
    var isWriting: Bool { openWrites > 0 }

    init(
        calendarService: GoogleCalendarService = .shared,
        connection: GoogleCalendarConnection? = nil,
        notifications: @escaping () -> NotificationService = { .shared },
        accessTokenProvider: (@Sendable () async throws -> String)? = nil
    ) {
        self.notifications = notifications
        self.calendarService = calendarService
        self.connection = connection ?? .shared
        self.accessTokenProvider = accessTokenProvider ?? {
            try await GoogleOAuthService.shared.accessToken()
        }
    }

    public func syncActivity(
        _ activity: ApplicationActivity,
        for application: JobApplication,
        in context: ModelContext
    ) async {
        guard activity.kind == .interview else { return }
        openWrites += 1
        defer { openWrites -= 1 }

        let existingLink = fetchLink(activityID: activity.id, in: context)

        // Another device may be the connected one, so its link stays as it is.
        guard isConnected(in: context) else { return }

        guard activity.occurredAt > Date() else {
            await retireLink(existingLink, deleteRemoteInterview: existingLink?.ownership == .pipelineCreated, in: context)
            return
        }

        guard let writeTarget = fetchWriteTarget(in: context) else {
            mark(existingLink, as: .orphaned, in: context)
            return
        }
        let writeCalendarID = writeTarget.calendarID
        let writeCalendarName = writeTarget.title

        let accessToken: String
        do {
            accessToken = try await accessTokenProvider()
        } catch {
            mark(existingLink, as: .permissionError, in: context)
            return
        }

        do {
            let link = existingLink ?? GoogleCalendarInterviewLink(
                activityID: activity.id,
                applicationID: application.id,
                remoteCalendarID: writeTarget.calendarID,
                remoteCalendarName: writeTarget.title,
                prepCalendarID: writeTarget.calendarID,
                prepCalendarName: writeTarget.title,
                interviewEventID: "",
                ownership: .pipelineCreated
            )

            if link.modelContext == nil {
                context.insert(link)
            }

            if link.interviewEventID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let createdInterview = try await createEvent(
                    interviewDraft(for: activity, application: application),
                    id: GoogleCalendarEventID.interview(activityID: activity.id),
                    calendarID: writeCalendarID,
                    calendarName: writeCalendarName,
                    accessToken: accessToken
                )
                link.remoteCalendarID = writeCalendarID
                link.remoteCalendarName = writeCalendarName
                link.interviewEventID = createdInterview.eventID
                link.interviewEventETag = createdInterview.etag
                link.lastRemoteModifiedAt = Date()
            } else {
                let updatedInterview = try await calendarService.updateEvent(
                    calendarID: link.remoteCalendarID,
                    calendarName: link.remoteCalendarName,
                    eventID: link.interviewEventID,
                    accessToken: accessToken,
                    draft: interviewDraft(for: activity, application: application)
                )
                link.interviewEventETag = updatedInterview.etag
                link.lastRemoteModifiedAt = Date()
            }

            let prepTargetCalendarID = link.prepCalendarID ?? writeCalendarID
            let prepTargetCalendarName = link.prepCalendarName ?? writeCalendarName
            if let prepEventID = link.prepEventID,
               !prepEventID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let updatedPrep = try await calendarService.updateEvent(
                    calendarID: prepTargetCalendarID,
                    calendarName: prepTargetCalendarName,
                    eventID: prepEventID,
                    accessToken: accessToken,
                    draft: prepDraft(for: activity, application: application, link: link)
                )
                link.prepEventETag = updatedPrep.etag
            } else {
                let createdPrep = try await createEvent(
                    prepDraft(for: activity, application: application, link: link),
                    id: prepEventID(for: activity, application: application, link: link),
                    calendarID: writeCalendarID,
                    calendarName: writeCalendarName,
                    accessToken: accessToken
                )
                link.prepCalendarID = writeCalendarID
                link.prepCalendarName = writeCalendarName
                link.prepEventID = createdPrep.eventID
                link.prepEventETag = createdPrep.etag
            }

            link.syncStatus = .active
            link.lastSyncedAt = Date()
            link.updateTimestamp()
            try context.save()
        } catch {
            mark(existingLink, as: .permissionError, in: context)
        }
    }

    public func syncImportedInterview(
        _ activity: ApplicationActivity,
        application: JobApplication,
        remoteEvent: GoogleCalendarEventPayload,
        in context: ModelContext
    ) async throws {
        openWrites += 1
        defer { openWrites -= 1 }

        let link = fetchLink(activityID: activity.id, in: context) ?? GoogleCalendarInterviewLink(
            activityID: activity.id,
            applicationID: application.id,
            remoteCalendarID: remoteEvent.calendarID,
            remoteCalendarName: remoteEvent.calendarName,
            interviewEventID: remoteEvent.eventID,
            interviewEventETag: remoteEvent.etag,
            ownership: .importedExternal,
            syncStatus: .active,
            lastSyncedAt: Date(),
            lastRemoteModifiedAt: Date()
        )

        if link.modelContext == nil {
            context.insert(link)
        }

        link.remoteCalendarID = remoteEvent.calendarID
        link.remoteCalendarName = remoteEvent.calendarName
        link.interviewEventID = remoteEvent.eventID
        link.interviewEventETag = remoteEvent.etag
        link.lastRemoteModifiedAt = Date()
        link.syncStatus = .active
        link.updateTimestamp()

        try context.save()

        await syncPrepEventOnly(for: activity, application: application, link: link, in: context)
    }

    public func deleteActivity(
        _ activity: ApplicationActivity,
        application: JobApplication,
        in context: ModelContext
    ) async {
        guard let link = fetchLink(activityID: activity.id, in: context) else { return }
        openWrites += 1
        defer { openWrites -= 1 }

        await retireLink(link, deleteRemoteInterview: link.ownership == .pipelineCreated, in: context)
        context.delete(link)
        try? context.save()
    }

    public func applyRemoteEvent(
        _ event: GoogleCalendarEventPayload,
        to link: GoogleCalendarInterviewLink,
        in context: ModelContext
    ) async {
        if event.eventID == link.prepEventID {
            if event.status.lowercased() == "cancelled" {
                link.prepEventID = nil
                link.prepEventETag = nil
            } else {
                link.prepEventETag = event.etag
            }
            link.lastSyncedAt = Date()
            link.updateTimestamp()
            try? context.save()
            return
        }

        guard let activity = fetchActivity(id: link.activityID, in: context),
              let application = fetchApplication(id: link.applicationID, in: context) else {
            link.syncStatus = .orphaned
            link.updateTimestamp()
            try? context.save()
            return
        }

        if event.status.lowercased() == "cancelled" {
            link.syncStatus = .deletedUpstream
            link.lastRemoteModifiedAt = Date()
            link.lastSyncedAt = Date()
            link.updateTimestamp()
            try? context.save()
            await notifications().syncReminderState(for: application)
            return
        }

        activity.occurredAt = event.startDate
        activity.scheduledDurationMinutes = scheduledDurationMinutes(start: event.startDate, end: event.endDate)
        if let inferredStage = GoogleCalendarMatchingService.inferInterviewStage(for: event) {
            activity.interviewStage = inferredStage
        }
        activity.notes = mergedNotes(existing: activity.notes, event: event, ownership: link.ownership)
        activity.updateTimestamp()

        link.interviewEventETag = event.etag
        link.lastRemoteModifiedAt = Date()
        link.lastSyncedAt = Date()
        link.syncStatus = .active
        link.updateTimestamp()

        try? context.save()
        await notifications().syncReminderState(for: application)
    }

    public func fetchLink(activityID: UUID, in context: ModelContext) -> GoogleCalendarInterviewLink? {
        let descriptor = FetchDescriptor<GoogleCalendarInterviewLink>()
        return (try? context.fetch(descriptor))?.first(where: { $0.activityID == activityID })
    }

    public func fetchLinks(in context: ModelContext) -> [GoogleCalendarInterviewLink] {
        let descriptor = FetchDescriptor<GoogleCalendarInterviewLink>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func fetchLinks(forRemoteEventID eventID: String, in context: ModelContext) -> [GoogleCalendarInterviewLink] {
        let descriptor = FetchDescriptor<GoogleCalendarInterviewLink>()
        return ((try? context.fetch(descriptor)) ?? []).filter {
            $0.interviewEventID == eventID || $0.prepEventID == eventID
        }
    }

    func fetchLink(id: UUID, in context: ModelContext) -> GoogleCalendarInterviewLink? {
        let descriptor = FetchDescriptor<GoogleCalendarInterviewLink>()
        return (try? context.fetch(descriptor))?.first(where: { $0.id == id })
    }

    /// An event Pipeline wrote for an interview this device has; another device can write one before its link arrives here.
    func isOwnEvent(_ event: GoogleCalendarEventPayload, in context: ModelContext) -> Bool {
        guard event.privateMetadata[MetadataKey.eventKind] != "prep" else { return true }
        guard event.privateMetadata[MetadataKey.managedBy] == "Pipeline",
              let activityID = event.privateMetadata[MetadataKey.activityID].flatMap(UUID.init(uuidString:)) else { return false }
        return fetchActivity(id: activityID, in: context) != nil
    }

    private func isConnected(in context: ModelContext) -> Bool {
        connection.isConnected(to: GoogleCalendarAccount.followed(in: context))
    }

    /// Asks Google for an id of our choosing, so a second device writing the same event finds the first one's.
    private func createEvent(
        _ draft: GoogleCalendarEventDraft,
        id: String,
        calendarID: String,
        calendarName: String,
        accessToken: String
    ) async throws -> GoogleCalendarEventPayload {
        do {
            return try await calendarService.createEvent(
                calendarID: calendarID, calendarName: calendarName, accessToken: accessToken, draft: draft, eventID: id
            )
        } catch GoogleCalendarServiceError.transport(statusCode: 409, _) {
            if try await isSameEvent(id, as: draft, calendarID: calendarID, calendarName: calendarName, accessToken: accessToken) {
                return try await calendarService.updateEvent(
                    calendarID: calendarID, calendarName: calendarName, eventID: id, accessToken: accessToken, draft: draft
                )
            }
            // The id belongs to a deleted event, which Google never frees, or to something that isn't ours.
            return try await calendarService.createEvent(
                calendarID: calendarID, calendarName: calendarName, accessToken: accessToken, draft: draft
            )
        }
    }

    private func isSameEvent(
        _ eventID: String,
        as draft: GoogleCalendarEventDraft,
        calendarID: String,
        calendarName: String,
        accessToken: String
    ) async throws -> Bool {
        let event: GoogleCalendarEventPayload
        do {
            event = try await calendarService.fetchEvent(
                calendarID: calendarID, calendarName: calendarName, eventID: eventID, accessToken: accessToken
            )
        } catch let error as GoogleCalendarServiceError where error.isMissingEvent {
            return false
        }

        let theirs = event.privateMetadata
        let ours = draft.privateMetadata
        func matches(_ key: String) -> Bool { theirs[key] != nil && theirs[key] == ours[key] }
        return event.status.lowercased() != "cancelled"
            && matches(MetadataKey.managedBy)
            && matches(MetadataKey.eventKind)
            && matches(MetadataKey.applicationID)
            && (matches(MetadataKey.activityID) || matches(MetadataKey.sourceEvent))
    }

    private func sourceEvent(for link: GoogleCalendarInterviewLink) -> String? {
        guard link.ownership == .importedExternal, !link.interviewEventID.isEmpty else { return nil }
        return "\(link.remoteCalendarID)/\(link.interviewEventID)"
    }

    private func prepEventID(
        for activity: ApplicationActivity,
        application: JobApplication,
        link: GoogleCalendarInterviewLink
    ) -> String {
        guard let source = sourceEvent(for: link) else { return GoogleCalendarEventID.prep(activityID: activity.id) }
        return GoogleCalendarEventID.prep(sourceEvent: source, applicationID: application.id)
    }

    private func syncPrepEventOnly(
        for activity: ApplicationActivity,
        application: JobApplication,
        link: GoogleCalendarInterviewLink,
        in context: ModelContext
    ) async {
        guard isConnected(in: context),
              activity.occurredAt > Date(),
              let writeTarget = fetchWriteTarget(in: context) else {
            return
        }

        let writeCalendarID = writeTarget.calendarID
        let writeCalendarName = writeTarget.title
        let draft = prepDraft(for: activity, application: application, link: link)
        let accessToken: String
        do {
            accessToken = try await accessTokenProvider()
        } catch {
            mark(link, as: .permissionError, in: context)
            return
        }

        do {
            if let prepEventID = link.prepEventID, link.hasPrepEvent {
                do {
                    let updatedPrep = try await calendarService.updateEvent(
                        calendarID: link.prepCalendarID ?? writeCalendarID,
                        calendarName: link.prepCalendarName ?? writeCalendarName,
                        eventID: prepEventID,
                        accessToken: accessToken,
                        draft: draft
                    )
                    link.prepEventETag = updatedPrep.etag
                } catch let error as GoogleCalendarServiceError where error.isMissingEvent {
                    link.prepEventID = nil
                }
            }
            if !link.hasPrepEvent {
                let createdPrep = try await createEvent(
                    draft,
                    id: prepEventID(for: activity, application: application, link: link),
                    calendarID: writeCalendarID,
                    calendarName: writeCalendarName,
                    accessToken: accessToken
                )
                link.prepCalendarID = writeCalendarID
                link.prepCalendarName = writeCalendarName
                link.prepEventID = createdPrep.eventID
                link.prepEventETag = createdPrep.etag
            }
            link.lastSyncedAt = Date()
            link.updateTimestamp()
            try context.save()
        } catch {
            mark(link, as: .permissionError, in: context)
        }
    }

    private func retireLink(
        _ link: GoogleCalendarInterviewLink?,
        deleteRemoteInterview: Bool,
        in context: ModelContext
    ) async {
        guard let link else { return }

        let accessToken = try? await accessTokenProvider()

        if let prepEventID = link.prepEventID,
           let prepCalendarID = link.prepCalendarID ?? link.remoteCalendarID as String?,
           let accessToken {
            try? await calendarService.deleteEvent(
                calendarID: prepCalendarID,
                eventID: prepEventID,
                accessToken: accessToken
            )
            link.prepEventID = nil
            link.prepEventETag = nil
        }

        if deleteRemoteInterview,
           let accessToken,
           !link.interviewEventID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? await calendarService.deleteEvent(
                calendarID: link.remoteCalendarID,
                eventID: link.interviewEventID,
                accessToken: accessToken
            )
            link.interviewEventID = ""
            link.interviewEventETag = nil
        }

        link.syncStatus = .orphaned
        link.lastSyncedAt = Date()
        link.updateTimestamp()
        try? context.save()
    }

    private func mark(
        _ link: GoogleCalendarInterviewLink?,
        as status: GoogleCalendarInterviewLinkSyncStatus,
        in context: ModelContext
    ) {
        guard let link else { return }
        link.syncStatus = status
        link.lastSyncedAt = Date()
        link.updateTimestamp()
        try? context.save()
    }

    private func interviewDraft(
        for activity: ApplicationActivity,
        application: JobApplication
    ) -> GoogleCalendarEventDraft {
        let stageTitle = activity.interviewStage?.displayName ?? "Interview"
        let title = "Interview — \(application.companyName) — \(stageTitle)"
        return GoogleCalendarEventDraft(
            summary: title,
            details: eventDescription(for: activity, application: application, includePrepLink: true),
            startDate: activity.occurredAt,
            endDate: activity.scheduledEndAt,
            privateMetadata: [
                MetadataKey.managedBy: "Pipeline",
                MetadataKey.applicationID: application.id.uuidString,
                MetadataKey.activityID: activity.id.uuidString,
                MetadataKey.eventKind: "interview"
            ]
        )
    }

    private func prepDraft(
        for activity: ApplicationActivity,
        application: JobApplication,
        link: GoogleCalendarInterviewLink
    ) -> GoogleCalendarEventDraft {
        var metadata = [
            MetadataKey.managedBy: "Pipeline",
            MetadataKey.applicationID: application.id.uuidString,
            MetadataKey.activityID: activity.id.uuidString,
            MetadataKey.eventKind: "prep"
        ]
        metadata[MetadataKey.sourceEvent] = sourceEvent(for: link)
        let stageTitle = activity.interviewStage?.displayName ?? "Interview"
        let prepStart = Calendar.current.date(byAdding: .minute, value: -30, to: activity.occurredAt) ?? activity.occurredAt
        return GoogleCalendarEventDraft(
            summary: "Review Prep — \(application.companyName) — \(stageTitle)",
            details: eventDescription(for: activity, application: application, includePrepLink: true),
            startDate: prepStart,
            endDate: activity.occurredAt,
            privateMetadata: metadata
        )
    }

    private func eventDescription(
        for activity: ApplicationActivity,
        application: JobApplication,
        includePrepLink: Bool
    ) -> String {
        var sections: [String] = []

        sections.append("Tracked in Pipeline")
        sections.append("Application: \(PipelineDeepLinkService.applicationURL(applicationID: application.id).absoluteString)")
        if includePrepLink {
            sections.append(
                "Interview Prep: \(PipelineDeepLinkService.interviewPrepURL(applicationID: application.id, activityID: activity.id).absoluteString)"
            )
        }

        if let notes = activity.notes?.trimmingCharacters(in: .whitespacesAndNewlines),
           !notes.isEmpty {
            sections.append("")
            sections.append("Notes")
            sections.append(String(notes.prefix(1_200)))
        }

        let interviewerNames = application.sortedContactLinks
            .filter { $0.role == .interviewer }
            .compactMap(\.contact?.fullName)
        if !interviewerNames.isEmpty {
            sections.append("")
            sections.append("Interviewers: \(interviewerNames.joined(separator: ", "))")
        }

        return sections.joined(separator: "\n")
    }

    private func mergedNotes(
        existing: String?,
        event: GoogleCalendarEventPayload,
        ownership: GoogleCalendarInterviewLinkOwnership
    ) -> String? {
        let base = (existing ?? "")
            .components(separatedBy: ImportedInterview.syncBlockHeading)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var calendarSections: [String] = []
        if let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
            calendarSections.append("Location: \(location)")
        }
        if let organizerEmail = event.organizerEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !organizerEmail.isEmpty {
            calendarSections.append("Organizer: \(organizerEmail)")
        }
        if let details = event.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
            calendarSections.append(details)
        }

        guard !calendarSections.isEmpty else {
            return base.isEmpty ? nil : base
        }

        let auditLabel = ownership == .pipelineCreated ? "Created by Pipeline" : "Imported from Google"
        let calendarBlock = (["Google Calendar Sync", auditLabel] + calendarSections).joined(separator: "\n")

        if base.isEmpty {
            return calendarBlock
        }

        return "\(base)\n\n\(calendarBlock)"
    }

    private func fetchWriteTarget(in context: ModelContext) -> GoogleCalendarSubscription? {
        let descriptor = FetchDescriptor<GoogleCalendarSubscription>()
        return (try? context.fetch(descriptor))?.first(where: \.isWriteTarget)
    }

    private func fetchActivity(id: UUID, in context: ModelContext) -> ApplicationActivity? {
        let descriptor = FetchDescriptor<ApplicationActivity>()
        return (try? context.fetch(descriptor))?.first(where: { $0.id == id })
    }

    private func fetchApplication(id: UUID, in context: ModelContext) -> JobApplication? {
        let descriptor = FetchDescriptor<JobApplication>()
        return (try? context.fetch(descriptor))?.first(where: { $0.id == id })
    }

    private func scheduledDurationMinutes(start: Date, end: Date) -> Int? {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        guard minutes > 0 else { return nil }
        return min(max(minutes, 15), 8 * 60)
    }
}
