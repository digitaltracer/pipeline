import Foundation
import PipelineKit

/// The five top-level sections: the iPhone dock and the top of the Mac sidebar.
enum AppSection: String, CaseIterable, Identifiable {
    case today
    case pipeline
    case discover
    case insights
    case toolkit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .pipeline: return "Pipeline"
        case .discover: return "Discover"
        case .insights: return "Insights"
        case .toolkit: return "Toolkit"
        }
    }

    var icon: AppIcon {
        switch self {
        case .today: return .today
        case .pipeline: return .pipeline
        case .discover: return .discover
        case .insights: return .insights
        case .toolkit: return .toolkit
        }
    }
}

/// The three views Insights switches between.
enum InsightsTab: String, CaseIterable, Identifiable {
    case search
    case thisWeek
    case aiSpend

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Search"
        case .thisWeek: return "This week"
        case .aiSpend: return "AI spend"
        }
    }
}

/// Pipeline's filter: everything shown under All, or one status, including custom ones and Archived.
enum PipelineFilter: Hashable {
    case all
    case status(ApplicationStatus)

    var status: ApplicationStatus? {
        if case .status(let status) = self { return status }
        return nil
    }

    var title: String {
        status?.displayName ?? "All"
    }
}

enum MainDestination: Hashable {
    case today
    case applications(PipelineFilter)
    case discover
    case insights(InsightsTab)
    /// The iPhone Toolkit hub; the Mac lists the tools in its sidebar instead.
    case toolkit
    case resume
    case prep
    case contacts
    case offerComparison

    var applicationFilter: PipelineFilter? {
        if case .applications(let filter) = self {
            return filter
        }
        return nil
    }

    var section: AppSection {
        switch self {
        case .today: return .today
        case .applications: return .pipeline
        case .discover: return .discover
        case .insights: return .insights
        case .toolkit, .resume, .prep, .contacts, .offerComparison: return .toolkit
        }
    }

    /// A tool opened from the Toolkit hub.
    var isTool: Bool {
        switch self {
        case .resume, .prep, .contacts, .offerComparison: return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .today:
            return "Today"
        case .applications:
            return "Pipeline"
        case .discover:
            return "Discover"
        case .insights:
            return "Insights"
        case .toolkit:
            return "Toolkit"
        case .resume:
            return "Resume"
        case .prep:
            return "Prep"
        case .contacts:
            return "Contacts"
        case .offerComparison:
            return "Compare Offers"
        }
    }
}
