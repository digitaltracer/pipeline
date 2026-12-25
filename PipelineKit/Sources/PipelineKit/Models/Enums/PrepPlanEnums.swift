import Foundation

public enum PrepPlanStatus: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Gap table exists and waits for the user's review.
    case gapsReady
    /// Study plan has been generated.
    case planReady

    public var id: String { rawValue }
}

public enum PrepRequirementCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case technical
    case domain
    case experience
    case tooling
    case soft
    case credential
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .technical: return "Technical"
        case .domain: return "Domain"
        case .experience: return "Experience"
        case .tooling: return "Tooling"
        case .soft: return "Soft skill"
        case .credential: return "Credential"
        case .other: return "Other"
        }
    }
}

public enum PrepRequirementImportance: String, Codable, CaseIterable, Sendable, Identifiable {
    case required
    case preferred

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .required: return "Must-have"
        case .preferred: return "Nice-to-have"
        }
    }
}

public enum PrepMatchStatus: String, Codable, CaseIterable, Sendable, Identifiable {
    case covered
    case partial
    case missing

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .covered: return "Covered"
        case .partial: return "Partly covered"
        case .missing: return "Missing"
        }
    }

    public var icon: String {
        switch self {
        case .covered: return "checkmark.circle.fill"
        case .partial: return "circle.lefthalf.filled"
        case .missing: return "xmark.circle.fill"
        }
    }
}

/// The user's own read of a gap. A resume is an incomplete record, so this overrides the resume match.
public enum PrepUserLevel: String, Codable, CaseIterable, Sendable, Identifiable {
    case unreviewed
    case knowIt
    case someExposure
    case newToMe
    case skip

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .unreviewed: return "Not reviewed"
        case .knowIt: return "I know this"
        case .someExposure: return "Some exposure"
        case .newToMe: return "New to me"
        case .skip: return "Skip"
        }
    }
}

public enum PrepStrategy: String, Codable, CaseIterable, Sendable, Identifiable {
    case learn
    case practise
    case reframe
    case skip
    /// The user already has the skill; the fix is to put it on the resume.
    case resumeFix

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .learn: return "Learn"
        case .practise: return "Practise"
        case .reframe: return "Reframe"
        case .skip: return "Skip"
        case .resumeFix: return "Add to resume"
        }
    }
}

public enum PrepStepKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case study
    case exercise
    case project
    case mock

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .study: return "Study"
        case .exercise: return "Exercise"
        case .project: return "Project"
        case .mock: return "Mock interview"
        }
    }

    public var icon: String {
        switch self {
        case .study: return "book"
        case .exercise: return "hammer"
        case .project: return "shippingbox"
        case .mock: return "person.wave.2"
        }
    }
}
