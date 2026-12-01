import Foundation
import PipelineKit

/// Everything a Today row can do; the same actions the Upcoming screen offered.
enum TodayAction: Hashable {
    case open
    case prepare
    case reviewResume
    case markApplied
    case removeFromQueue
    case completeTask
    case editTask
    case deleteTask
    case draftFollowUp
    case snooze(days: Int)
    case markFollowUpDone
    case clearFollowUp
    case archiveApplication
    case dismissFollowUp

    var menuTitle: String {
        switch self {
        case .open: return "Open application"
        case .prepare: return "Prepare now"
        case .reviewResume: return "Review resume changes"
        case .markApplied: return "Mark applied"
        case .removeFromQueue: return "Remove from queue"
        case .completeTask: return "Complete task"
        case .editTask: return "Edit task"
        case .deleteTask: return "Delete task"
        case .draftFollowUp: return "Draft follow-up"
        case .snooze(let days): return "Snooze \(days) days"
        case .markFollowUpDone: return "Mark done"
        case .clearFollowUp: return "Clear follow-up"
        case .archiveApplication: return "Archive application"
        case .dismissFollowUp: return "Dismiss suggestion"
        }
    }

    /// Short label for the row's button.
    var buttonTitle: String {
        switch self {
        case .prepare: return "Prepare"
        case .reviewResume: return "Review"
        case .draftFollowUp: return "Draft"
        default: return "Open"
        }
    }

    var isDestructive: Bool {
        self == .deleteTask || self == .removeFromQueue
    }
}

extension TodayEntry {
    /// What ticking the circle does.
    var checkAction: TodayAction {
        switch self {
        case .queued:
            return .markApplied
        case .due(let item):
            if item.task != nil { return .completeTask }
            return item.followUpStep == nil ? .clearFollowUp : .markFollowUpDone
        }
    }

    var checkLabel: String {
        switch checkAction {
        case .markApplied: return "Mark applied: \(title)"
        case .completeTask: return "Complete: \(title)"
        default: return "Mark done: \(title)"
        }
    }

    var primaryAction: TodayAction {
        switch self {
        case .queued(let item, let expired):
            if item.preparationStatus.resumeReviewPending { return .reviewResume }
            if !item.preparationStatus.isReadyToApply && !expired { return .prepare }
            return .open
        case .due(let item):
            return item.followUpStep?.kind.supportsDraftGeneration == true ? .draftFollowUp : .open
        }
    }

    var menuActions: [TodayAction] {
        switch self {
        case .queued(let item, let expired):
            var actions: [TodayAction] = [.open]
            if item.preparationStatus.resumeReviewPending { actions.append(.reviewResume) }
            if !item.preparationStatus.isReadyToApply && !expired { actions.append(.prepare) }
            actions += [.markApplied, .removeFromQueue]
            return actions
        case .due(let item):
            if item.task != nil { return [.open, .completeTask, .editTask, .deleteTask] }
            guard let step = item.followUpStep else { return [.open, .clearFollowUp] }
            var actions: [TodayAction] = [.open]
            if step.kind.supportsDraftGeneration { actions.append(.draftFollowUp) }
            actions += [.snooze(days: item.snoozeDays), .markFollowUpDone, .clearFollowUp]
            if step.kind == .archiveSuggestion { actions += [.archiveApplication, .dismissFollowUp] }
            return actions
        }
    }

    /// The stage colour for the row's dot.
    var stage: DesignSystem.Stage? {
        DesignSystem.Stage(application.status)
    }

    var subtitle: String {
        switch self {
        case .queued(let item, let expired):
            var parts = [item.application.role]
            if expired {
                parts.append("expired from the queue")
            } else if item.preparationStatus.resumeReviewPending {
                parts.append("resume changes ready")
            } else if item.preparationStatus.isReadyToApply {
                parts.append("ready")
            } else {
                parts.append("prep needed: " + item.preparationStatus.missingPreparationTitles.joined(separator: ", ").lowercased())
            }
            parts.append("about \(item.estimatedMinutes) min")
            if let deadline = item.applicationDeadline {
                parts.append("closes " + deadline.formatted(.dateTime.weekday(.wide)))
            }
            return parts.joined(separator: " · ")
        case .due(let item):
            var parts = [item.application.companyName, item.application.role]
            if item.task != nil { parts.append("task") }
            return parts.joined(separator: " · ")
        }
    }

    var matchScore: Int? {
        if case .queued(let item, _) = self { return item.freshMatchScore }
        return nil
    }
}
