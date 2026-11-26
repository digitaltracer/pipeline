import Foundation

/// Where a discovered posting came from; only `board` postings follow watchlist and miss-count rules.
public enum DiscoveryOrigin: String, Codable, CaseIterable, Identifiable, Sendable {
    case board
    case search
    case alert

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .board:
            return "Company board"
        case .search:
            return "Job search"
        case .alert:
            return "Job alert"
        }
    }
}
