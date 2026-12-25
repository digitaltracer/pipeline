import CryptoKit
import Foundation

/// What an import writes into an interview, so a merge can tell an untouched one from one the person edited.
struct ImportedInterview: Equatable {
    static let syncBlockHeading = "\n\nGoogle Calendar Sync\n"

    let occurredAt: Date
    let durationMinutes: Int?
    let stage: InterviewStage?
    let notes: String

    init(_ activity: ApplicationActivity) {
        occurredAt = activity.occurredAt
        durationMinutes = activity.scheduledDurationMinutes
        stage = activity.interviewStage
        // Later syncs append a block of their own below the imported notes.
        notes = activity.notes?.components(separatedBy: Self.syncBlockHeading).first ?? ""
    }

    @MainActor
    init(_ record: GoogleCalendarImportRecord) {
        occurredAt = record.startDate
        durationMinutes = Self.durationMinutes(start: record.startDate, end: record.endDate)
        stage = GoogleCalendarMatchingService.inferInterviewStage(for: record.eventPayload)
        notes = Self.notes(for: record)
    }

    private static func durationMinutes(start: Date, end: Date) -> Int? {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        guard minutes > 0 else { return nil }
        return min(max(minutes, 15), 8 * 60)
    }

    private static func notes(for record: GoogleCalendarImportRecord) -> String {
        var sections: [String] = []

        sections.append("Imported from Google Calendar")
        sections.append("Calendar: \(record.remoteCalendarName)")

        if let location = record.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
            sections.append("Location: \(location)")
        }

        if let organizerEmail = record.organizerEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !organizerEmail.isEmpty {
            sections.append("Organizer: \(organizerEmail)")
        }

        if let htmlLink = record.htmlLink?.trimmingCharacters(in: .whitespacesAndNewlines), !htmlLink.isEmpty {
            sections.append("Join Link: \(htmlLink)")
        }

        if let details = record.details?.trimmingCharacters(in: .whitespacesAndNewlines), !details.isEmpty {
            sections.append("")
            sections.append(details)
        }

        return sections.joined(separator: "\n")
    }
}

extension GoogleCalendarImportRecord {
    var eventPayload: GoogleCalendarEventPayload {
        GoogleCalendarEventPayload(
            calendarID: remoteCalendarID,
            calendarName: remoteCalendarName,
            eventID: remoteEventID,
            etag: remoteETag,
            status: remoteStatus,
            htmlLink: htmlLink,
            summary: summary,
            location: location,
            details: details,
            organizerEmail: organizerEmail,
            startDate: startDate,
            endDate: endDate,
            isAllDay: isAllDay,
            privateMetadata: [:]
        )
    }
}

/// Ids Pipeline gives its own Google events, so two devices writing the same one ask for the same id.
/// Google allows only 0-9 and a-v.
enum GoogleCalendarEventID {
    private static let interviewPrefix = "pipelineint"
    private static let prepPrefix = "pipelineprep"

    static func interview(activityID: UUID) -> String {
        interviewPrefix + hex(activityID)
    }

    static func prep(activityID: UUID) -> String {
        prepPrefix + hex(activityID)
    }

    /// Two devices that import one event make two interviews, so its prep event is named after the event.
    static func prep(sourceEvent: String, applicationID: UUID) -> String {
        let digest = SHA256.hash(data: Data("\(applicationID.uuidString)/\(sourceEvent)".utf8))
        return prepPrefix + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func interviewActivityID(from eventID: String) -> UUID? {
        guard eventID.hasPrefix(interviewPrefix) else { return nil }
        let digits = Array(eventID.dropFirst(interviewPrefix.count))
        guard digits.count == 32 else { return nil }
        let groups = [digits[0..<8], digits[8..<12], digits[12..<16], digits[16..<20], digits[20..<32]]
        return UUID(uuidString: groups.map { String($0) }.joined(separator: "-"))
    }

    private static func hex(_ id: UUID) -> String {
        id.uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}
