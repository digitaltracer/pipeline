import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

public enum ApplicationStatus: Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case saved
    case applied
    case interviewing
    case offered
    case rejected
    case archived
    case custom(String)

    public var id: String { rawValue }

    public var displayName: String { rawValue }

    public init(rawValue: String) {
        let normalized = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            self = .saved
            return
        }

        switch normalized.lowercased() {
        case "saved": self = .saved
        case "applied": self = .applied
        case "interviewing": self = .interviewing
        case "offered": self = .offered
        case "rejected": self = .rejected
        case "archived": self = .archived
        default: self = .custom(normalized)
        }
    }

    public var rawValue: String {
        switch self {
        case .saved: return "Saved"
        case .applied: return "Applied"
        case .interviewing: return "Interviewing"
        case .offered: return "Offered"
        case .rejected: return "Rejected"
        case .archived: return "Archived"
        case .custom(let value): return value
        }
    }

    public var icon: String {
        switch self {
        case .saved: return "bookmark.fill"
        case .applied: return "paperplane.fill"
        case .interviewing: return "person.2.fill"
        case .offered: return "gift.fill"
        case .rejected: return "xmark.circle.fill"
        case .archived: return "archivebox.fill"
        case .custom: return "tag.fill"
        }
    }

    #if canImport(SwiftUI)
    public var color: Color {
        switch self {
        case .saved: return Color(red: 0.580, green: 0.639, blue: 0.722)        // #94A3B8
        case .applied: return Color(red: 0.231, green: 0.510, blue: 0.965)      // #3B82F6
        case .interviewing: return Color(red: 0.961, green: 0.620, blue: 0.043) // #F59E0B
        case .offered: return Color(red: 0.133, green: 0.773, blue: 0.369)      // #22C55E
        case .rejected: return Color(red: 0.937, green: 0.267, blue: 0.267)     // #EF4444
        case .archived: return .secondary
        case .custom: return .purple
        }
    }
    #endif

    public var sortOrder: Int {
        switch self {
        case .saved: return 0
        case .applied: return 1
        case .interviewing: return 2
        case .offered: return 3
        case .rejected: return 4
        case .archived: return 5
        case .custom: return 999
        }
    }

    public static var allCases: [ApplicationStatus] {
        [.saved, .applied, .interviewing, .offered, .rejected, .archived]
    }

    // MARK: - Codable

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = ApplicationStatus(rawValue: try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
