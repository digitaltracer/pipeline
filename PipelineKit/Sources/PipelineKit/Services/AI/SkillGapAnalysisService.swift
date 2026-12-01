import Foundation

public struct SkillGapRequirementDraft: Sendable, Equatable {
    public let text: String
    public let category: PrepRequirementCategory
    public let importance: PrepRequirementImportance
    public let jobQuote: String
    public let status: PrepMatchStatus
    public let resumeEvidence: String
    /// False when `resumeEvidence` could not be found in the resume.
    public let evidenceVerified: Bool
    public let note: String

    public init(
        text: String,
        category: PrepRequirementCategory,
        importance: PrepRequirementImportance,
        jobQuote: String,
        status: PrepMatchStatus,
        resumeEvidence: String,
        evidenceVerified: Bool,
        note: String
    ) {
        self.text = text
        self.category = category
        self.importance = importance
        self.jobQuote = jobQuote
        self.status = status
        self.resumeEvidence = resumeEvidence
        self.evidenceVerified = evidenceVerified
        self.note = note
    }
}

public struct SkillGapAnalysisDraft: Sendable, Equatable {
    public let roleSummary: String
    public let requirements: [SkillGapRequirementDraft]
    public let usage: AIUsageMetrics?

    public init(roleSummary: String, requirements: [SkillGapRequirementDraft], usage: AIUsageMetrics? = nil) {
        self.roleSummary = roleSummary
        self.requirements = requirements
        self.usage = usage
    }
}

/// Compares the master resume with a job posting, one requirement at a time.
public enum SkillGapAnalysisService {
    public static let analysisVersion = "skill-gap-v1"
    static let resumeCharacterLimit = 16_000
    static let jobDescriptionCharacterLimit = 12_000
    static let maxRequirements = 30
    private static let responseMaxTokens = 20_000

    static let systemPrompt = """
    You compare a candidate's resume with a job posting, one requirement at a time.

    Return exactly one valid JSON object with this schema:
    {
      "roleSummary": string,
      "requirements": [
        {
          "text": string,
          "category": "technical" | "domain" | "experience" | "tooling" | "soft" | "credential",
          "importance": "required" | "preferred",
          "jobQuote": string,
          "status": "covered" | "partial" | "missing",
          "resumeEvidence": string,
          "note": string
        }
      ]
    }

    Rules:
    - List every distinct requirement the posting states or clearly implies, 10 to 25 in total. Merge duplicates. One skill or qualification per requirement.
    - `text` is a short phrase naming the requirement, for example "Production Kubernetes experience".
    - `importance` is "required" unless the posting marks it as preferred, a plus, a bonus or nice to have.
    - `jobQuote` is an exact phrase copied from the posting.
    - `status` is "covered" only when the resume shows direct evidence, "partial" when it shows related or weaker evidence, "missing" when it shows none.
    - `resumeEvidence` is an exact phrase copied from the resume, character for character. Leave it empty when status is "missing". Never invent or paraphrase evidence.
    - `note` is one sentence on what is missing or weaker than asked. Leave it empty when status is "covered".
    - `roleSummary` is two sentences on what the role is and what it weighs most.
    - Order requirements with required ones first, then by how much the posting stresses them.
    - Output raw JSON only. No markdown fences. No prose outside the JSON.
    """

    /// `knownRequirements` carries wording from an earlier analysis so a re-check lines up with it.
    static func userPrompt(
        role: String,
        company: String,
        jobDescription: String,
        resumeJSON: String,
        knownRequirements: [String]
    ) -> String {
        var prompt = "Role: \(role)\nCompany: \(company)"
        if !knownRequirements.isEmpty {
            let list = knownRequirements.map { "- \($0)" }.joined(separator: "\n")
            prompt += "\n\nAn earlier analysis used these requirement names. Reuse the exact same `text` for any of them the posting still asks for:\n\(list)"
        }
        prompt += "\n\nJob posting:\n\(String(jobDescription.prefix(jobDescriptionCharacterLimit)))"
        prompt += "\n\nResume JSON:\n\(String(resumeJSON.prefix(resumeCharacterLimit)))"
        return prompt
    }

    public static func analyze(
        provider: AIProvider,
        apiKey: String,
        model: String,
        role: String,
        company: String,
        jobDescription: String,
        resumeJSON: String,
        knownRequirements: [String] = []
    ) async throws -> SkillGapAnalysisDraft {
        let response = try await AICompletionClient.completeWithUsage(
            provider: provider,
            apiKey: apiKey,
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt(
                role: role,
                company: company,
                jobDescription: jobDescription,
                resumeJSON: resumeJSON,
                knownRequirements: knownRequirements
            ),
            maxTokens: responseMaxTokens,
            temperature: 0.1
        )

        return try parse(response.text, resumeJSON: resumeJSON, usage: response.usage)
    }

    static func parse(_ rawResponse: String, resumeJSON: String, usage: AIUsageMetrics? = nil) throws -> SkillGapAnalysisDraft {
        guard let json = AIJSONObjectExtractor.object(from: rawResponse) else {
            throw AIServiceError.parsingError("Gap analysis response was not valid JSON.")
        }

        let rawRequirements = (json["requirements"] as? [[String: Any]]) ?? (json["gaps"] as? [[String: Any]]) ?? []
        let resumeText = ResumeEvidenceMatcher.searchableText(fromResumeJSON: resumeJSON)

        var seen = Set<String>()
        var requirements: [SkillGapRequirementDraft] = []

        for item in rawRequirements {
            let text = string(item["text"] ?? item["requirement"] ?? item["name"])
            guard !text.isEmpty else { continue }
            guard seen.insert(PrepPlanService.normalizedKey(text)).inserted else { continue }

            var status = PrepMatchStatus(rawValue: string(item["status"]).lowercased()) ?? .missing
            var evidence = string(item["resumeEvidence"] ?? item["resume_evidence"] ?? item["evidence"])
            var verified = true

            if status == .missing {
                evidence = ""
            } else if evidence.isEmpty || !ResumeEvidenceMatcher.contains(evidence, in: resumeText) {
                // The model credited experience the resume does not show.
                verified = false
                if status == .covered {
                    status = .partial
                }
            }

            requirements.append(
                SkillGapRequirementDraft(
                    text: text,
                    category: PrepRequirementCategory(rawValue: string(item["category"]).lowercased()) ?? .other,
                    importance: importance(from: string(item["importance"])),
                    jobQuote: string(item["jobQuote"] ?? item["job_quote"]),
                    status: status,
                    resumeEvidence: evidence,
                    evidenceVerified: verified,
                    note: string(item["note"])
                )
            )

            if requirements.count == maxRequirements { break }
        }

        guard !requirements.isEmpty else {
            throw AIServiceError.parsingError("Gap analysis did not list any requirements.")
        }

        return SkillGapAnalysisDraft(
            roleSummary: string(json["roleSummary"] ?? json["role_summary"] ?? json["summary"]),
            requirements: requirements,
            usage: usage
        )
    }

    private static func importance(from raw: String) -> PrepRequirementImportance {
        switch raw.lowercased() {
        case "preferred", "nice-to-have", "nice to have", "optional", "bonus", "plus":
            return .preferred
        default:
            return .required
        }
    }

    private static func string(_ value: Any?) -> String {
        ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Checks that a phrase the model quoted as evidence really appears in the resume.
enum ResumeEvidenceMatcher {
    /// Every string in the resume JSON, lowercased, with punctuation flattened to spaces.
    static func searchableText(fromResumeJSON resumeJSON: String) -> String {
        guard let data = resumeJSON.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return normalize(resumeJSON)
        }

        var parts: [String] = []
        collectStrings(from: root, into: &parts)
        return normalize(parts.joined(separator: " "))
    }

    /// True when the phrase appears as written, or when every significant word of it does.
    static func contains(_ evidence: String, in searchableText: String) -> Bool {
        let normalized = normalize(evidence)
        guard !normalized.isEmpty else { return false }
        if searchableText.contains(normalized) {
            return true
        }

        let words = normalized.components(separatedBy: " ").filter { $0.count > 2 }
        guard words.count >= 2 else { return false }
        let resumeWords = Set(searchableText.components(separatedBy: " "))
        return words.allSatisfy { resumeWords.contains($0) }
    }

    static func normalize(_ text: String) -> String {
        let lowered = text.lowercased()
        let flattened = lowered.unicodeScalars.map { scalar -> Character in
            // "+" and "#" stay so "c++" and "c#" remain distinct words.
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "+" || scalar == "#" {
                return Character(scalar)
            }
            return " "
        }
        return String(flattened).split(separator: " ").joined(separator: " ")
    }

    private static func collectStrings(from value: Any, into parts: inout [String]) {
        if let string = value as? String {
            parts.append(string)
        } else if let array = value as? [Any] {
            array.forEach { collectStrings(from: $0, into: &parts) }
        } else if let dictionary = value as? [String: Any] {
            for key in dictionary.keys.sorted() {
                parts.append(key)
                if let nested = dictionary[key] {
                    collectStrings(from: nested, into: &parts)
                }
            }
        }
    }
}
