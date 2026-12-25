import Foundation
import SwiftData

/// Folds rows that two devices each made before iCloud brought them together.
/// The oldest row always survives, so every device picks the same one. Nothing here reaches Google.
@MainActor
enum GoogleCalendarDuplicateMerger {
    /// An import makes the interview and its link together; an interview typed by hand is older than its link.
    private static let importWindow: TimeInterval = 10

    /// Saves only when something was folded.
    static func merge(in context: ModelContext) throws {
        var pass = Pass(context: context)
        try pass.mergeAccounts()
        try pass.mergeSubscriptions()
        try pass.mergeInterviews()
        try pass.mergeLinks()
        try pass.mergeRecords()
        try pass.settleRecords()
        if pass.changed { try context.save() }
    }

    static func oldestFirst<Row>(_ rows: [Row], _ createdAt: KeyPath<Row, Date>, _ id: KeyPath<Row, UUID>) -> [Row] {
        rows.sorted {
            ($0[keyPath: createdAt], $0[keyPath: id].uuidString) < ($1[keyPath: createdAt], $1[keyPath: id].uuidString)
        }
    }

    private struct EventKey: Hashable {
        let calendarID: String
        let eventID: String

        init?(_ calendarID: String, _ eventID: String) {
            guard !eventID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            self.calendarID = calendarID
            self.eventID = eventID
        }
    }

    @MainActor
    private struct Pass {
        let context: ModelContext
        var changed = false

        private mutating func set<Row: AnyObject, Value: Equatable>(
            _ row: Row, _ path: ReferenceWritableKeyPath<Row, Value>, _ value: Value
        ) {
            guard row[keyPath: path] != value else { return }
            row[keyPath: path] = value
            changed = true
        }

        private mutating func delete(_ row: some PersistentModel) {
            context.delete(row)
            changed = true
        }

        mutating func mergeAccounts() throws {
            let rows = oldestFirst(try context.fetch(FetchDescriptor<GoogleCalendarAccount>()), \.createdAt, \.id)
            guard let survivor = rows.first, rows.count > 1 else { return }
            set(survivor, \.isConnected, rows.contains(where: \.isConnected))
            rows.dropFirst().forEach { delete($0) }
        }

        /// The survivor keeps its own choices: they come from the device that was set up first.
        mutating func mergeSubscriptions() throws {
            let rows = oldestFirst(try context.fetch(FetchDescriptor<GoogleCalendarSubscription>()), \.createdAt, \.id)
            var seen: Set<String> = []
            var hasWriteTarget = false
            for row in rows {
                guard seen.insert(row.calendarID).inserted else {
                    delete(row)
                    continue
                }
                guard row.isWriteTarget else { continue }
                if hasWriteTarget { set(row, \.isWriteTarget, false) }
                hasWriteTarget = true
            }
        }

        /// Two interviews become one only when both came from the same event into the same application
        /// and the newer one holds nothing but what the import wrote.
        mutating func mergeInterviews() throws {
            let links = oldestFirst(try context.fetch(FetchDescriptor<GoogleCalendarInterviewLink>()), \.createdAt, \.id)
            let imported = links.filter { $0.ownership == .importedExternal }
            let linksByEvent = Dictionary(grouping: imported) { EventKey($0.remoteCalendarID, $0.interviewEventID) }
            guard linksByEvent.contains(where: { $0.key != nil && Set($0.value.map(\.activityID)).count > 1 }) else { return }

            let activities = Dictionary(
                try context.fetch(FetchDescriptor<ApplicationActivity>()).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let records = try context.fetch(FetchDescriptor<GoogleCalendarImportRecord>())

            for (event, eventLinks) in linksByEvent {
                guard let event else { continue }
                var born: [UUID: ApplicationActivity] = [:]
                for link in eventLinks {
                    guard let activity = activities[link.activityID],
                          abs(link.createdAt.timeIntervalSince(activity.createdAt)) <= importWindow else { continue }
                    born[activity.id] = activity
                }
                let eventRecords = records.filter { EventKey($0.remoteCalendarID, $0.remoteEventID) == event }
                let byApplication = Dictionary(grouping: born.values) { $0.application?.id }

                for (applicationID, candidates) in byApplication where applicationID != nil {
                    let ordered = oldestFirst(candidates, \.createdAt, \.id)
                    guard let survivor = ordered.first else { continue }
                    let importedValues = [ImportedInterview(survivor)] + eventRecords.map(ImportedInterview.init)
                    for newer in ordered.dropFirst()
                    where hasNothingOfItsOwn(newer) && importedValues.contains(ImportedInterview(newer)) {
                        try fold(newer, into: survivor, links: links, records: records)
                    }
                }
            }
        }

        private func hasNothingOfItsOwn(_ activity: ApplicationActivity) -> Bool {
            activity.kind == .interview
                && !activity.isSystemGenerated
                && activity.importOrigin == nil
                && activity.debrief == nil
                && activity.rejectionLog == nil
                && activity.referralAttempt == nil
                && activity.contact == nil
                && activity.rating == nil
                && activity.emailSubject == nil
                && activity.emailBodySnapshot == nil
                && activity.legacyInterviewLogID == nil
        }

        private mutating func fold(
            _ newer: ApplicationActivity,
            into survivor: ApplicationActivity,
            links: [GoogleCalendarInterviewLink],
            records: [GoogleCalendarImportRecord]
        ) throws {
            for link in links where link.activityID == newer.id { set(link, \.activityID, survivor.id) }
            for record in records where record.importedActivity?.id == newer.id {
                record.importedActivity = survivor.importRecord == nil ? survivor : nil
            }
            let briefs = try context.fetch(FetchDescriptor<InterviewBriefSnapshot>())
            let survivorHasBrief = briefs.contains { $0.activityID == survivor.id }
            for brief in briefs where brief.activityID == newer.id {
                if survivorHasBrief { delete(brief) } else { set(brief, \.activityID, survivor.id) }
            }
            newer.application?.activities?.removeAll { $0.id == newer.id }
            delete(newer)
        }

        /// One link per interview. When two point at different Google events, the survivor's stays and the other event is left alone.
        mutating func mergeLinks() throws {
            let rows = oldestFirst(try context.fetch(FetchDescriptor<GoogleCalendarInterviewLink>()), \.createdAt, \.id)
            var survivors: [UUID: GoogleCalendarInterviewLink] = [:]
            for row in rows {
                guard let survivor = survivors[row.activityID] else {
                    survivors[row.activityID] = row
                    continue
                }
                if EventKey("", survivor.interviewEventID) == nil, EventKey("", row.interviewEventID) != nil {
                    set(survivor, \.remoteCalendarID, row.remoteCalendarID)
                    set(survivor, \.remoteCalendarName, row.remoteCalendarName)
                    set(survivor, \.interviewEventID, row.interviewEventID)
                    set(survivor, \.interviewEventETag, row.interviewEventETag)
                    set(survivor, \.ownership, row.ownership)
                    set(survivor, \.syncStatus, row.syncStatus)
                }
                if !survivor.hasPrepEvent, row.hasPrepEvent {
                    set(survivor, \.prepCalendarID, row.prepCalendarID)
                    set(survivor, \.prepCalendarName, row.prepCalendarName)
                    set(survivor, \.prepEventID, row.prepEventID)
                    set(survivor, \.prepEventETag, row.prepEventETag)
                }
                delete(row)
            }
        }

        /// One row per event, with the decision made on either device and the event as last seen.
        mutating func mergeRecords() throws {
            let rows = oldestFirst(try context.fetch(FetchDescriptor<GoogleCalendarImportRecord>()), \.createdAt, \.id)
            for (event, group) in Dictionary(grouping: rows, by: { EventKey($0.remoteCalendarID, $0.remoteEventID) }) {
                guard event != nil, group.count > 1, let survivor = group.first else { continue }
                let latest = group.dropFirst().reduce(survivor) { $1.lastSeenAt > $0.lastSeenAt ? $1 : $0 }
                let state = group.dropFirst().reduce(survivor.state) { $1.state.mergeRank > $0.mergeRank ? $1.state : $0 }
                let activity = group.lazy.compactMap(\.importedActivity).first
                let application = group.lazy.compactMap(\.suggestedApplication).first

                copyEvent(from: latest, to: survivor)
                set(survivor, \.state, state)
                for row in group.dropFirst() {
                    row.importedActivity = nil
                    row.suggestedApplication = nil
                    delete(row)
                }
                if survivor.importedActivity == nil, let activity { survivor.importedActivity = activity }
                if survivor.suggestedApplication == nil, let application { survivor.suggestedApplication = application }
            }
        }

        private mutating func copyEvent(from source: GoogleCalendarImportRecord, to record: GoogleCalendarImportRecord) {
            guard source !== record else { return }
            set(record, \.remoteCalendarName, source.remoteCalendarName)
            set(record, \.remoteETag, source.remoteETag)
            set(record, \.remoteStatus, source.remoteStatus)
            set(record, \.htmlLink, source.htmlLink)
            set(record, \.summary, source.summary)
            set(record, \.location, source.location)
            set(record, \.details, source.details)
            set(record, \.organizerEmail, source.organizerEmail)
            set(record, \.startDate, source.startDate)
            set(record, \.endDate, source.endDate)
            set(record, \.isAllDay, source.isAllDay)
            set(record, \.lastSeenAt, source.lastSeenAt)
        }

        /// Takes events off the review queue that the other device has since imported, or that Pipeline wrote itself.
        mutating func settleRecords() throws {
            let waiting = try context.fetch(FetchDescriptor<GoogleCalendarImportRecord>())
                .filter { $0.importedActivity == nil && $0.needsReview }
            guard !waiting.isEmpty else { return }
            let links = oldestFirst(try context.fetch(FetchDescriptor<GoogleCalendarInterviewLink>()), \.createdAt, \.id)
            let activities = Dictionary(
                try context.fetch(FetchDescriptor<ApplicationActivity>()).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            for record in waiting {
                let isOwn = GoogleCalendarEventID.interviewActivityID(from: record.remoteEventID).map { activities[$0] != nil } ?? false
                    || links.contains {
                        $0.prepEventID == record.remoteEventID
                            || ($0.ownership == .pipelineCreated && $0.interviewEventID == record.remoteEventID)
                    }
                if isOwn {
                    delete(record)
                    continue
                }
                guard record.state == .pendingReview,
                      let activity = links.lazy
                          .filter({
                              $0.ownership == .importedExternal
                                  && $0.remoteCalendarID == record.remoteCalendarID
                                  && $0.interviewEventID == record.remoteEventID
                          })
                          .compactMap({ activities[$0.activityID] })
                          .first
                else { continue }
                if activity.importRecord == nil { record.importedActivity = activity }
                set(record, \.state, .imported)
            }
        }
    }
}

private extension GoogleCalendarImportState {
    /// A decision made on one device outranks an event still waiting on the other.
    var mergeRank: Int {
        switch self {
        case .pendingReview: return 0
        case .updatePending: return 1
        case .upstreamDeleted: return 2
        case .ignored: return 3
        case .imported: return 4
        }
    }
}
