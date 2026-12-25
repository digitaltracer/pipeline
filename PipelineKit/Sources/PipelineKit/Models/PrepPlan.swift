import Foundation
import SwiftData

/// A study plan for one job posting. Stands alone; the link to a tracked application is optional.
@Model
public final class PrepPlan {
    public var id: UUID = UUID()
    public var companyName: String = ""
    public var role: String = ""
    public var jobURL: String?
    public var jobDescription: String = ""
    public var jobDescriptionHash: String?
    public var resumeRevisionID: UUID?
    private var statusRawValue: String = PrepPlanStatus.gapsReady.rawValue
    public var targetDate: Date?
    public var hoursPerWeek: Int = 6
    public var roleSummary: String?
    public var planSummary: String?
    public var analysisVersion: String = ""
    public var gapsAnalyzedAt: Date?
    public var planGeneratedAt: Date?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public var application: JobApplication?

    @Relationship(deleteRule: .cascade, inverse: \PrepRequirement.plan)
    public var requirements: [PrepRequirement]?

    public init(
        id: UUID = UUID(),
        companyName: String = "",
        role: String = "",
        jobURL: String? = nil,
        jobDescription: String = "",
        jobDescriptionHash: String? = nil,
        resumeRevisionID: UUID? = nil,
        status: PrepPlanStatus = .gapsReady,
        targetDate: Date? = nil,
        hoursPerWeek: Int = 6,
        roleSummary: String? = nil,
        analysisVersion: String = "",
        gapsAnalyzedAt: Date? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.companyName = companyName
        self.role = role
        self.jobURL = jobURL
        self.jobDescription = jobDescription
        self.jobDescriptionHash = jobDescriptionHash
        self.resumeRevisionID = resumeRevisionID
        self.statusRawValue = status.rawValue
        self.targetDate = targetDate
        self.hoursPerWeek = hoursPerWeek
        self.roleSummary = roleSummary
        self.analysisVersion = analysisVersion
        self.gapsAnalyzedAt = gapsAnalyzedAt
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    public var status: PrepPlanStatus {
        get { PrepPlanStatus(rawValue: statusRawValue) ?? .gapsReady }
        set {
            guard statusRawValue != newValue.rawValue else { return }
            statusRawValue = newValue.rawValue
            touch()
        }
    }

    public var sortedRequirements: [PrepRequirement] {
        (requirements ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    /// Requirements the resume does not fully cover.
    public var gaps: [PrepRequirement] {
        sortedRequirements.filter { $0.matchStatus != .covered }
    }

    public var displayTitle: String {
        let trimmedRole = role.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCompany = companyName.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (trimmedRole.isEmpty, trimmedCompany.isEmpty) {
        case (false, false): return "\(trimmedRole) at \(trimmedCompany)"
        case (false, true): return trimmedRole
        case (true, false): return trimmedCompany
        case (true, true): return "Untitled role"
        }
    }

    public func touch() {
        updatedAt = Date()
    }
}

/// One requirement from the posting, with how the resume covers it and what the user plans to do about it.
@Model
public final class PrepRequirement {
    public var id: UUID = UUID()
    public var text: String = ""
    private var categoryRawValue: String = PrepRequirementCategory.other.rawValue
    private var importanceRawValue: String = PrepRequirementImportance.required.rawValue
    private var matchStatusRawValue: String = PrepMatchStatus.missing.rawValue
    public var jobQuote: String?
    public var resumeEvidence: String?
    /// False when the evidence phrase could not be found in the resume.
    public var evidenceVerified: Bool = true
    public var note: String?
    private var userLevelRawValue: String = PrepUserLevel.unreviewed.rawValue
    private var strategyRawValue: String?
    public var targetLevel: String?
    public var proofProject: String?
    public var likelyQuestions: [String] = []
    public var honestAnswer: String?
    public var orderIndex: Int = 0
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public var plan: PrepPlan?

    @Relationship(deleteRule: .cascade, inverse: \PrepStep.requirement)
    public var steps: [PrepStep]?

    public init(
        id: UUID = UUID(),
        text: String = "",
        category: PrepRequirementCategory = .other,
        importance: PrepRequirementImportance = .required,
        matchStatus: PrepMatchStatus = .missing,
        jobQuote: String? = nil,
        resumeEvidence: String? = nil,
        evidenceVerified: Bool = true,
        note: String? = nil,
        userLevel: PrepUserLevel = .unreviewed,
        orderIndex: Int = 0
    ) {
        self.id = id
        self.text = text
        self.categoryRawValue = category.rawValue
        self.importanceRawValue = importance.rawValue
        self.matchStatusRawValue = matchStatus.rawValue
        self.jobQuote = jobQuote
        self.resumeEvidence = resumeEvidence
        self.evidenceVerified = evidenceVerified
        self.note = note
        self.userLevelRawValue = userLevel.rawValue
        self.orderIndex = orderIndex
    }

    public var category: PrepRequirementCategory {
        get { PrepRequirementCategory(rawValue: categoryRawValue) ?? .other }
        set { categoryRawValue = newValue.rawValue }
    }

    public var importance: PrepRequirementImportance {
        get { PrepRequirementImportance(rawValue: importanceRawValue) ?? .required }
        set { importanceRawValue = newValue.rawValue }
    }

    public var matchStatus: PrepMatchStatus {
        get { PrepMatchStatus(rawValue: matchStatusRawValue) ?? .missing }
        set { matchStatusRawValue = newValue.rawValue }
    }

    public var userLevel: PrepUserLevel {
        get { PrepUserLevel(rawValue: userLevelRawValue) ?? .unreviewed }
        set {
            guard userLevelRawValue != newValue.rawValue else { return }
            userLevelRawValue = newValue.rawValue
            updatedAt = Date()
        }
    }

    public var strategy: PrepStrategy? {
        get { strategyRawValue.flatMap(PrepStrategy.init(rawValue:)) }
        set { strategyRawValue = newValue?.rawValue }
    }

    public var sortedSteps: [PrepStep] {
        (steps ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }
}

/// One unit of study inside a requirement.
@Model
public final class PrepStep {
    public var id: UUID = UUID()
    public var title: String = ""
    public var detail: String?
    private var kindRawValue: String = PrepStepKind.study.rawValue
    public var hours: Double = 1
    /// Zero-based week of the plan, assigned by `PrepPlanScheduler`.
    public var weekIndex: Int = 0
    public var orderIndex: Int = 0
    public var isCompleted: Bool = false
    public var completedAt: Date?
    public var createdAt: Date = Date()

    public var requirement: PrepRequirement?

    public init(
        id: UUID = UUID(),
        title: String = "",
        detail: String? = nil,
        kind: PrepStepKind = .study,
        hours: Double = 1,
        weekIndex: Int = 0,
        orderIndex: Int = 0
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.kindRawValue = kind.rawValue
        self.hours = hours
        self.weekIndex = weekIndex
        self.orderIndex = orderIndex
    }

    public var kind: PrepStepKind {
        get { PrepStepKind(rawValue: kindRawValue) ?? .study }
        set { kindRawValue = newValue.rawValue }
    }

    public func setCompleted(_ value: Bool) {
        guard isCompleted != value else { return }
        isCompleted = value
        completedAt = value ? Date() : nil
    }
}
