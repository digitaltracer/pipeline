import Foundation

/// `filtered` is set by the search-profile filter and re-evaluated every run; `dismissed` is only ever the user's choice.
public enum DiscoveredJobState: String, Codable, CaseIterable, Identifiable, Sendable {
    case new
    case filtered
    case dismissed
    case saved

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .new:
            return "New"
        case .filtered:
            return "Filtered"
        case .dismissed:
            return "Dismissed"
        case .saved:
            return "Saved"
        }
    }
}
