import Foundation

/// One reviewed gap handed to plan generation. `id` is echoed back by the model to line replies up.
public struct PrepGapInput: Sendable, Equatable {
    public let id: Int
    public let requirementID: UUID
    public let text: String
    public let category: PrepRequirementCategory
    public let importance: PrepRequirementImportance
    public let matchStatus: PrepMatchStatus
    public let userLevel: PrepUserLevel
    public let note: String

    public init(
        id: Int,
        requirementID: UUID,
        text: String,
        category: PrepRequirementCategory,
        importance: PrepRequirementImportance,
        matchStatus: PrepMatchStatus,
        userLevel: PrepUserLevel,
        note: String
    ) {
        self.id = id
        self.requirementID = requirementID
        self.text = text
        self.category = category
        self.importance = importance
        self.matchStatus = matchStatus
        self.userLevel = userLevel
        self.note = note
    }
}

public struct PrepStepDraft: Sendable, Equatable {
    public let title: String
    public let detail: String
    public let kind: PrepStepKind
    public let hours: Double

    public init(title: String, detail: String, kind: PrepStepKind, hours: Double) {
        self.title = title
        self.detail = detail
        self.kind = kind
        self.hours = hours
    }
}

public struct PrepGapPlanDraft: Sendable, Equatable {
    public let id: Int
    public let strategy: PrepStrategy
    public let targetLevel: String
    public let steps: [PrepStepDraft]
    public let proofProject: String
    public let likelyQuestions: [String]
    public let honestAnswer: String

    public init(
        id: Int,
        strategy: PrepStrategy,
        targetLevel: String,
        steps: [PrepStepDraft],
        proofProject: String,
        likelyQuestions: [String],
        honestAnswer: String
    ) {
        self.id = id
        self.strategy = strategy
        self.targetLevel = targetLevel
        self.steps = steps
        self.proofProject = proofProject
        self.likelyQuestions = likelyQuestions
        self.honestAnswer = honestAnswer
    }
}

public struct PrepPlanDraft: Sendable, Equatable {
    public let summary: String
    public let gaps: [PrepGapPlanDraft]
    public let usage: AIUsageMetrics?

    public init(summary: String, gaps: [PrepGapPlanDraft], usage: AIUsageMetrics? = nil) {
        self.summary = summary
        self.gaps = gaps
        self.usage = usage
    }
}

/// Turns reviewed gaps into study steps, practice questions and an honest answer for each gap.
public enum PrepPlanGenerationService {
    static let maxStepsPerGap = 8
    static let stepHoursRange: ClosedRange<Double> = 0.5...40
    private static let responseMaxTokens = 20_000

    static let systemPrompt = """
    You are an interview coach. You build a study plan that closes the gaps between a candidate and a job posting within a fixed time budget.

    Return exactly one valid JSON object with this schema:
    {
      "summary": string,
      "gaps": [
        {
          "id": number,
          "strategy": "learn" | "practise" | "reframe" | "skip",
          "targetLevel": "can discuss" | "can do with docs" | "fluent",
          "steps": [
            { "title": string, "detail": string, "kind": "study" | "exercise" | "project" | "mock", "hours": number }
          ],
          "proofProject": string,
          "likelyQuestions": [string],
          "honestAnswer": string
        }
      ]
    }

    Rules:
    - Return one entry for every gap id you are given. Do not add gaps.
    - Total step hours must fit the time budget. When they cannot, spend hours on required gaps first and use "reframe" or "skip" for preferred ones.
    - "learn" suits a gap that is new to the candidate and learnable in the budget. "practise" suits a gap where the candidate has some exposure. "reframe" suits a gap that study cannot close in time, such as years of experience or a credential; its steps prepare how to present nearby experience. "skip" is only for preferred gaps not worth the time, and has no steps.
    - Give 2 to 6 steps for a learn or practise gap, ordered from concepts to hands-on work to interview practice. Each step must be concrete enough to start without more research: name the topic, the exercise and what done looks like.
    - `hours` is between 0.5 and 8 per step.
    - Name resources in words, such as the official documentation section or a well-known book chapter. Never include URLs or links.
    - `proofProject` is one small project or artifact that proves the skill and could become a resume bullet. Leave it empty for reframe and skip.
    - `likelyQuestions` holds 2 to 4 questions an interviewer would ask about this gap.
    - `honestAnswer` is 2 to 3 sentences the candidate can say when asked about the gap before it is closed. It must be truthful and must not claim experience the candidate lacks.
    - `summary` is 2 to 3 sentences on where to focus and what will not fit the budget.
    - Output raw JSON only. No markdown fences. No prose outside the JSON.
    """

    static func userPrompt(
        role: String,
        company: String,
        gaps: [PrepGapInput],
        weeks: Int,
        hoursPerWeek: Int,
        growthAreas: [String]
    ) -> String {
        var prompt = "Role: \(role)\nCompany: \(company)"
        prompt += "\nTime budget: \(weeks) weeks at \(hoursPerWeek) hours per week, \(weeks * hoursPerWeek) hours in total."

        if !growthAreas.isEmpty {
            let list = growthAreas.prefix(6).map { "- \($0)" }.joined(separator: "\n")
            prompt += "\n\nGrowth areas from the candidate's past interviews:\n\(list)"
        }

        prompt += "\n\nGaps:"
        for gap in gaps {
            prompt += "\n- id \(gap.id): \(gap.text) [\(gap.importance.rawValue), \(gap.category.rawValue), resume: \(gap.matchStatus.rawValue), candidate says: \(levelDescription(gap.userLevel))]"
            if !gap.note.isEmpty {
                prompt += " \(gap.note)"
            }
        }
        return prompt
    }

    public static func generate(
        provider: AIProvider,
        apiKey: String,
        model: String,
        role: String,
        company: String,
        gaps: [PrepGapInput],
        weeks: Int,
        hoursPerWeek: Int,
        growthAreas: [String] = []
    ) async throws -> PrepPlanDraft {
        guard !gaps.isEmpty else {
            return PrepPlanDraft(summary: "", gaps: [])
        }

        let response = try await AICompletionClient.completeWithUsage(
            provider: provider,
            apiKey: apiKey,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt(
                role: role,
                company: company,
                gaps: gaps,
                weeks: weeks,
                hoursPerWeek: hoursPerWeek,
                growthAreas: growthAreas
            ),
            maxTokens: responseMaxTokens,
            temperature: 0.3
        )

        return try parse(response.text, gaps: gaps, usage: response.usage)
    }

    static func parse(_ rawResponse: String, gaps: [PrepGapInput], usage: AIUsageMetrics? = nil) throws -> PrepPlanDraft {
        guard let json = AIJSONObjectExtractor.object(from: rawResponse) else {
            throw AIServiceError.parsingError("Prep plan response was not valid JSON.")
        }

        let knownIDs = Set(gaps.map(\.id))
        let idsByText = Dictionary(
            gaps.map { (PrepPlanService.normalizedKey($0.text), $0.id) },
            uniquingKeysWith: { first, _ in first }
        )
        let rawGaps = (json["gaps"] as? [[String: Any]]) ?? (json["plan"] as? [[String: Any]]) ?? []

        var seen = Set<Int>()
        var drafts: [PrepGapPlanDraft] = []

        for item in rawGaps {
            let id = int(item["id"])
                ?? idsByText[PrepPlanService.normalizedKey(string(item["requirement"] ?? item["text"]))]
            guard let id, knownIDs.contains(id), seen.insert(id).inserted else { continue }

            let strategy = strategy(from: string(item["strategy"]))
            let rawSteps = (item["steps"] as? [[String: Any]]) ?? []
            let steps: [PrepStepDraft] = strategy == .skip ? [] : rawSteps.prefix(maxStepsPerGap).compactMap { step in
                let title = withoutURLs(string(step["title"]))
                guard !title.isEmpty else { return nil }
                let hours = double(step["hours"]) ?? 1
                return PrepStepDraft(
                    title: title,
                    detail: withoutURLs(string(step["detail"] ?? step["description"])),
                    kind: PrepStepKind(rawValue: string(step["kind"]).lowercased()) ?? .study,
                    hours: min(max(hours, stepHoursRange.lowerBound), stepHoursRange.upperBound)
                )
            }

            drafts.append(
                PrepGapPlanDraft(
                    id: id,
                    strategy: strategy,
                    targetLevel: string(item["targetLevel"] ?? item["target_level"]),
                    steps: steps,
                    proofProject: withoutURLs(string(item["proofProject"] ?? item["proof_project"])),
                    likelyQuestions: strings(item["likelyQuestions"] ?? item["likely_questions"]),
                    honestAnswer: withoutURLs(string(item["honestAnswer"] ?? item["honest_answer"]))
                )
            )
        }

        guard !drafts.isEmpty else {
            throw AIServiceError.parsingError("Prep plan response did not cover any of the gaps.")
        }

        return PrepPlanDraft(summary: withoutURLs(string(json["summary"])), gaps: drafts, usage: usage)
    }

    /// Models invent links, so the plan carries none.
    static func withoutURLs(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\(?\b(?:https?://|www\.)[^\s)\]]+\)?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #" +([.,;:])"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func levelDescription(_ level: PrepUserLevel) -> String {
        switch level {
        case .someExposure: return "some exposure"
        case .newToMe: return "new to me"
        case .unreviewed: return "not stated"
        case .knowIt: return "already knows it"
        case .skip: return "skip"
        }
    }

    private static func strategy(from raw: String) -> PrepStrategy {
        switch raw.lowercased() {
        case "practise", "practice": return .practise
        case "reframe": return .reframe
        case "skip": return .skip
        default: return .learn
        }
    }

    private static func string(_ value: Any?) -> String {
        ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func strings(_ value: Any?) -> [String] {
        ((value as? [Any]) ?? []).map { string($0) }.filter { !$0.isEmpty }
    }

    private static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}
