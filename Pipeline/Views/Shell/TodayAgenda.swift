import Foundation
import PipelineKit

/// One thing to act on: a role in the apply queue, or a task or follow-up that is due.
enum TodayEntry: Identifiable {
    case queued(ApplyQueueItem, expired: Bool)
    case due(UpcomingItem)

    var id: String {
        switch self {
        case .queued(let item, _): return "queue-\(item.id)"
        case .due(let item): return item.id
        }
    }

    var application: JobApplication {
        switch self {
        case .queued(let item, _): return item.application
        case .due(let item): return item.application
        }
    }

    var title: String {
        switch self {
        case .queued(let item, _): return "Apply to \(item.application.companyName)"
        case .due(let item): return item.title
        }
    }
}

/// An interview in the next seven days.
struct TodayInterview: Identifiable {
    let activity: ApplicationActivity
    let application: JobApplication

    var id: UUID { activity.id }

    var title: String {
        activity.interviewStage?.displayName ?? "Interview"
    }

    var detail: String {
        var parts = [application.companyName, activity.occurredAt.formatted(date: .omitted, time: .shortened)]
        if let minutes = activity.scheduledDurationMinutes, minutes > 0 {
            parts.append("\(minutes) min")
        }
        return parts.joined(separator: " · ")
    }
}

/// Everything the Today screen shows, built from the same sources Upcoming used.
struct TodayAgenda {
    let doNow: [TodayEntry]
    let overdue: [TodayEntry]
    let soon: [TodayEntry]
    let later: [TodayEntry]
    let expired: [TodayEntry]
    let interviews: [TodayInterview]
    let todayQueue: [ApplyQueueItem]

    init(
        applications: [JobApplication],
        searchText: String,
        dailyTarget: Int,
        currentResumeRevisionID: UUID?,
        matchPreferences: JobMatchPreferences,
        now: Date = Date()
    ) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let queue = ApplyQueueService().snapshot(
            from: applications,
            dailyTarget: dailyTarget,
            currentResumeRevisionID: currentResumeRevisionID,
            matchPreferences: matchPreferences
        )
        let due = UpcomingItem.build(from: applications, searchText: searchText)

        func matches(_ item: ApplyQueueItem) -> Bool {
            guard !query.isEmpty else { return true }
            return [
                item.application.role,
                item.application.companyName,
                item.application.location,
                item.preparationStatus.missingPreparationTitles.joined(separator: " ")
            ].contains { $0.lowercased().contains(query) }
        }

        let today = queue.todayQueue.filter(matches)
        todayQueue = today
        doNow = today.map { .queued($0, expired: false) } + due.filter { $0.section == .today }.map { .due($0) }
        overdue = due.filter { $0.section == .overdue }.map { .due($0) }
        soon = queue.backlog.filter(matches).map { .queued($0, expired: false) } + due.filter { $0.section == .soon }.map { .due($0) }
        later = due.filter { $0.section == .later }.map { .due($0) }
        expired = queue.expired.filter(matches).map { .queued($0, expired: true) }

        let weekEnd = now.addingTimeInterval(7 * 24 * 60 * 60)
        interviews = applications
            .filter { $0.status != .archived }
            .flatMap { application in
                application.sortedInterviewActivities
                    .filter { $0.occurredAt >= now && $0.occurredAt < weekEnd }
                    .map { TodayInterview(activity: $0, application: application) }
            }
            .filter { query.isEmpty || $0.application.companyName.lowercased().contains(query) || $0.application.role.lowercased().contains(query) }
            .sorted { $0.activity.occurredAt < $1.activity.occurredAt }
    }

    var isEmpty: Bool {
        doNow.isEmpty && overdue.isEmpty && soon.isEmpty && later.isEmpty && expired.isEmpty && interviews.isEmpty
    }

    /// "Apply queue: 2 roles, about 65 minutes. 1 is ready now."
    var queueSummary: String? {
        guard !todayQueue.isEmpty else { return nil }
        let minutes = todayQueue.reduce(0) { $0 + $1.estimatedMinutes }
        let ready = todayQueue.filter(\.preparationStatus.isReadyToApply).count
        let roles = todayQueue.count == 1 ? "1 role" : "\(todayQueue.count) roles"
        return "Apply queue: \(roles), about \(TodayAgenda.duration(minutes)). \(ready) \(ready == 1 ? "is" : "are") ready now."
    }

    static func duration(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) minutes" }
        let hours = minutes / 60
        let rest = minutes % 60
        let hourText = hours == 1 ? "1 hour" : "\(hours) hours"
        return rest == 0 ? hourText : "\(hourText) \(rest) minutes"
    }
}
