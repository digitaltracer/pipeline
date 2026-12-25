import Foundation

public enum GoogleCalendarInterviewLinkSyncStatus: String, Codable, CaseIterable, Sendable {
    case active
    case deletedUpstream
    case permissionError
    case orphaned

    public var displayName: String {
        switch self {
        case .active:
            return "In sync"
        case .deletedUpstream:
            return "Deleted in Google"
        case .permissionError:
            return "No permission"
        case .orphaned:
            return "No longer linked"
        }
    }

    public var icon: String {
        switch self {
        case .active:
            return "checkmark.circle.fill"
        case .deletedUpstream:
            return "trash.slash"
        case .permissionError:
            return "exclamationmark.lock.fill"
        case .orphaned:
            return "link.badge.minus"
        }
    }
}
