import Foundation

public enum DiscoveryLocalScorer {
    /// Title 35, must-have skills 30, nice-to-have 15, seniority 10, recency 10; components the profile leaves empty drop out and the rest renormalize.
    static let weights = (title: 35.0, mustHave: 30.0, niceToHave: 15.0, seniority: 10.0, recency: 10.0)
    static let defaultRecencyWindowDays = 30
    private static let neutral = 0.5

    public static func score(_ posting: DiscoveredPostingPayload, profile: DiscoverySearchProfile, now: Date) -> Int {
        let searchableText = (posting.title + "\n" + posting.descriptionText).lowercased()
        var components: [(value: Double, weight: Double)] = []

        let targets = DiscoveryFilter.targetTokenSets(for: profile)
        if !targets.isEmpty {
            let titleTokens = Set(SeniorityBand.normalizedRoleTitle(from: posting.title).split(separator: " ").map(String.init))
            let best = targets
                .map { Double($0.intersection(titleTokens).count) / Double($0.count) }
                .max() ?? 0
            components.append((best, weights.title))
        }

        // An excerpt can't show a skill is missing, so misses there count as neutral rather than zero.
        let skillValue: (Double) -> Double = { hitRate in
            posting.descriptionIsSnippet ? neutral + (1 - neutral) * hitRate : hitRate
        }

        if let hitRate = skillHitRate(profile.mustHaveSkills, in: searchableText) {
            components.append((skillValue(hitRate), weights.mustHave))
        }

        if let hitRate = skillHitRate(profile.niceToHaveSkills, in: searchableText) {
            components.append((skillValue(hitRate), weights.niceToHave))
        }

        if let target = profile.seniority {
            components.append((seniorityMatch(target: target, title: posting.title), weights.seniority))
        }

        components.append((recency(of: posting, profile: profile, now: now), weights.recency))

        let totalWeight = components.reduce(0) { $0 + $1.weight }
        let weighted = components.reduce(0) { $0 + $1.value * $1.weight }
        return min(100, max(0, Int((weighted / totalWeight * 100).rounded())))
    }

    private static func skillHitRate(_ skills: [String], in lowercasedText: String) -> Double? {
        let terms = skills
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return nil }

        let hits = terms.filter { term in
            // Symbol-aware boundaries so "c++" and "node.js" match as written.
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: term) + "(?![\\p{L}\\p{N}])"
            return lowercasedText.range(of: pattern, options: .regularExpression) != nil
        }
        return Double(hits.count) / Double(terms.count)
    }

    private static func seniorityMatch(target: SeniorityBand, title: String) -> Double {
        guard let inferred = SeniorityBand.inferred(from: title),
              let targetIndex = SeniorityBand.allCases.firstIndex(of: target),
              let inferredIndex = SeniorityBand.allCases.firstIndex(of: inferred)
        else {
            return neutral
        }

        switch abs(targetIndex - inferredIndex) {
        case 0:
            return 1
        case 1:
            return 0.5
        default:
            return 0
        }
    }

    private static func recency(of posting: DiscoveredPostingPayload, profile: DiscoverySearchProfile, now: Date) -> Double {
        guard let postedAt = posting.postedAt else { return neutral }
        let windowDays = Double(max(1, profile.maxPostingAgeDays ?? defaultRecencyWindowDays))
        let ageDays = max(0, now.timeIntervalSince(postedAt)) / 86_400
        return max(0, 1 - ageDays / windowDays)
    }
}
