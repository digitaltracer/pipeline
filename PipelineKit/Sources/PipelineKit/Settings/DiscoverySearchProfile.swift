import Foundation

public struct DiscoverySearchProfile: Codable, Equatable, Sendable {
    public var targetTitles: [String]
    public var excludedTitleTerms: [String]
    public var seniority: SeniorityBand?
    public var mustHaveSkills: [String]
    public var niceToHaveSkills: [String]
    public var workAuthorizationCountries: [String]
    public var requiresSponsorship: Bool?
    public var maxPostingAgeDays: Int?
    public var generatedFromResumeRevisionID: UUID?
    public var updatedAt: Date?

    public init(
        targetTitles: [String] = [],
        excludedTitleTerms: [String] = [],
        seniority: SeniorityBand? = nil,
        mustHaveSkills: [String] = [],
        niceToHaveSkills: [String] = [],
        workAuthorizationCountries: [String] = [],
        requiresSponsorship: Bool? = nil,
        maxPostingAgeDays: Int? = nil,
        generatedFromResumeRevisionID: UUID? = nil,
        updatedAt: Date? = nil
    ) {
        self.targetTitles = targetTitles
        self.excludedTitleTerms = excludedTitleTerms
        self.seniority = seniority
        self.mustHaveSkills = mustHaveSkills
        self.niceToHaveSkills = niceToHaveSkills
        self.workAuthorizationCountries = workAuthorizationCountries
        self.requiresSponsorship = requiresSponsorship
        self.maxPostingAgeDays = maxPostingAgeDays
        self.generatedFromResumeRevisionID = generatedFromResumeRevisionID
        self.updatedAt = updatedAt
    }

    /// Tolerates missing keys so a profile written by an older or newer build still loads.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            targetTitles: try container.decodeIfPresent([String].self, forKey: .targetTitles) ?? [],
            excludedTitleTerms: try container.decodeIfPresent([String].self, forKey: .excludedTitleTerms) ?? [],
            seniority: try? container.decodeIfPresent(SeniorityBand.self, forKey: .seniority),
            mustHaveSkills: try container.decodeIfPresent([String].self, forKey: .mustHaveSkills) ?? [],
            niceToHaveSkills: try container.decodeIfPresent([String].self, forKey: .niceToHaveSkills) ?? [],
            workAuthorizationCountries: try container.decodeIfPresent([String].self, forKey: .workAuthorizationCountries) ?? [],
            requiresSponsorship: try container.decodeIfPresent(Bool.self, forKey: .requiresSponsorship),
            maxPostingAgeDays: try container.decodeIfPresent(Int.self, forKey: .maxPostingAgeDays),
            generatedFromResumeRevisionID: try container.decodeIfPresent(UUID.self, forKey: .generatedFromResumeRevisionID),
            updatedAt: try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        )
    }

    /// True when nothing narrows the search, so every posting would pass the title filter.
    public var isEmpty: Bool {
        targetTitles.isEmpty
            && excludedTitleTerms.isEmpty
            && seniority == nil
            && mustHaveSkills.isEmpty
            && niceToHaveSkills.isEmpty
    }

    public init?(storageData: Data?) {
        guard let storageData,
              let decoded = try? JSONDecoder().decode(DiscoverySearchProfile.self, from: storageData)
        else {
            return nil
        }
        self = decoded
    }

    public func storageData() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    /// Splits comma, semicolon or newline separated input, dropping blanks and case-insensitive duplicates.
    public static func parseList(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
