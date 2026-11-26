import Foundation

/// The resume-derived part of a search profile; eligibility fields are deliberately absent so a draft can never set them.
public struct DiscoveryProfileDraft: Equatable, Sendable {
    public let targetTitles: [String]
    public let excludedTitleTerms: [String]
    public let seniority: SeniorityBand?
    public let mustHaveSkills: [String]
    public let niceToHaveSkills: [String]

    public init(
        targetTitles: [String],
        excludedTitleTerms: [String] = [],
        seniority: SeniorityBand? = nil,
        mustHaveSkills: [String] = [],
        niceToHaveSkills: [String] = []
    ) {
        self.targetTitles = targetTitles
        self.excludedTitleTerms = excludedTitleTerms
        self.seniority = seniority
        self.mustHaveSkills = mustHaveSkills
        self.niceToHaveSkills = niceToHaveSkills
    }

    /// Replaces only the drafted fields; work authorization, sponsorship and the age limit always stay as the user set them.
    public func merged(into profile: DiscoverySearchProfile, resumeRevisionID: UUID, now: Date = Date()) -> DiscoverySearchProfile {
        var merged = profile
        merged.targetTitles = targetTitles
        merged.excludedTitleTerms = excludedTitleTerms
        merged.seniority = seniority
        merged.mustHaveSkills = mustHaveSkills
        merged.niceToHaveSkills = niceToHaveSkills
        merged.generatedFromResumeRevisionID = resumeRevisionID
        merged.updatedAt = now
        return merged
    }

    public func changes(from profile: DiscoverySearchProfile) -> [DiscoveryProfileFieldChange] {
        let list = { (values: [String]) in values.isEmpty ? "None" : values.joined(separator: ", ") }
        let candidates = [
            DiscoveryProfileFieldChange(field: "Target titles", current: list(profile.targetTitles), drafted: list(targetTitles)),
            DiscoveryProfileFieldChange(field: "Excluded title words", current: list(profile.excludedTitleTerms), drafted: list(excludedTitleTerms)),
            DiscoveryProfileFieldChange(field: "Seniority", current: profile.seniority?.title ?? "Any", drafted: seniority?.title ?? "Any"),
            DiscoveryProfileFieldChange(field: "Must-have skills", current: list(profile.mustHaveSkills), drafted: list(mustHaveSkills)),
            DiscoveryProfileFieldChange(field: "Nice-to-have skills", current: list(profile.niceToHaveSkills), drafted: list(niceToHaveSkills))
        ]
        return candidates.filter { $0.current != $0.drafted }
    }
}

public struct DiscoveryProfileFieldChange: Identifiable, Equatable, Sendable {
    public let field: String
    public let current: String
    public let drafted: String

    public var id: String { field }
}

public struct DiscoveryProfileGenerationResult: Sendable {
    public let draft: DiscoveryProfileDraft
    public let usage: AIUsageMetrics?
}

public enum DiscoveryProfileGenerationService {
    static let maxTitles = 12
    static let maxExcludedTerms = 12
    static let maxSkills = 15

    public static func generateDraft(
        provider: AIProvider,
        apiKey: String,
        model: String,
        resumeJSON: String
    ) async throws -> DiscoveryProfileGenerationResult {
        let trimmedResume = resumeJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedResume.isEmpty else {
            throw AIServiceError.parsingError("Save a master resume before drafting a search profile.")
        }

        let systemPrompt = """
        You turn a candidate's resume into a job-search profile used to filter job-board postings.

        Return exactly one valid JSON object with this schema:
        {
          "targetTitles": [string],
          "excludedTitleTerms": [string],
          "seniority": "intern" | "junior" | "mid" | "senior" | "staff" | "leadership" | null,
          "mustHaveSkills": [string],
          "niceToHaveSkills": [string]
        }

        Rules:
        - targetTitles: 3 to 8 job titles the candidate should search for, including common synonyms (for example "iOS Engineer", "iOS Developer", "Mobile Engineer"). Leave out seniority words.
        - excludedTitleTerms: up to 6 single words that mark titles the candidate clearly doesn't want, such as a different discipline. Use an empty list if unsure.
        - seniority: the level the resume supports for the next role.
        - mustHaveSkills: 3 to 8 core skills the candidate uses most, written as they appear in job postings.
        - niceToHaveSkills: up to 8 secondary skills.
        - Do not include locations, work authorization, visa or salary.
        - Output raw JSON only. No markdown fences. No prose outside the JSON.
        """

        let userPrompt = """
        Draft a job-search profile from this resume JSON:

        \(String(trimmedResume.prefix(16_000)))
        """

        let response = try await AICompletionClient.completeWithUsage(
            provider: provider,
            apiKey: apiKey,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: 8_000,
            temperature: 0.2
        )

        return DiscoveryProfileGenerationResult(draft: try parseDraft(response.text), usage: response.usage)
    }

    /// Only a profile drafted from an older resume is stale; a typed-in profile never is.
    public static func isStale(_ profile: DiscoverySearchProfile, currentResumeRevisionID: UUID?) -> Bool {
        guard let generatedFrom = profile.generatedFromResumeRevisionID, let currentResumeRevisionID else {
            return false
        }
        return generatedFrom != currentResumeRevisionID
    }

    static func parseDraft(_ rawText: String) throws -> DiscoveryProfileDraft {
        let cleaned = stripMarkdownFences(from: rawText)
        let json: [String: Any]
        if let data = cleaned.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json = object
        } else if let extracted = extractJSONObject(from: cleaned),
                  let data = extracted.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json = object
        } else {
            throw AIServiceError.parsingError("The search profile draft was not valid JSON.")
        }

        let titles = strings(json, keys: ["targetTitles", "target_titles", "titles"])
            + strings(json, keys: ["titleSynonyms", "title_synonyms", "synonyms"])
        let draft = DiscoveryProfileDraft(
            targetTitles: cleanedList(titles, limit: maxTitles),
            excludedTitleTerms: cleanedList(strings(json, keys: ["excludedTitleTerms", "excluded_title_terms", "excludedTerms"]), limit: maxExcludedTerms),
            seniority: seniority(from: json["seniority"]),
            mustHaveSkills: cleanedList(strings(json, keys: ["mustHaveSkills", "must_have_skills", "coreSkills"]), limit: maxSkills),
            niceToHaveSkills: cleanedList(strings(json, keys: ["niceToHaveSkills", "nice_to_have_skills", "secondarySkills"]), limit: maxSkills)
        )

        guard !draft.targetTitles.isEmpty || !draft.mustHaveSkills.isEmpty else {
            throw AIServiceError.parsingError("The search profile draft had no titles or skills.")
        }
        return draft
    }

    private static func strings(_ json: [String: Any], keys: [String]) -> [String] {
        for key in keys {
            if let values = json[key] as? [String] {
                return values
            }
            if let value = json[key] as? String {
                return DiscoverySearchProfile.parseList(value)
            }
        }
        return []
    }

    private static func cleanedList(_ values: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        return values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(limit)
            .map { $0 }
    }

    private static func seniority(from value: Any?) -> SeniorityBand? {
        guard let raw = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        return SeniorityBand(rawValue: raw)
            ?? SeniorityBand.allCases.first { $0.title.lowercased() == raw }
            ?? SeniorityBand.inferred(from: raw)
    }

    private static func stripMarkdownFences(from text: String) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.replacingOccurrences(of: #"^```[a-zA-Z0-9_-]*\s*"#, with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }

        var depth = 0
        var inString = false
        var escaped = false

        for index in text[start...].indices {
            let character = text[index]
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
                continue
            }

            if character == "\"" {
                inString = true
                continue
            }

            if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    return String(text[start...index])
                }
            }
        }

        return nil
    }
}
