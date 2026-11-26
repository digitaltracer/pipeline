import Foundation

public enum DiscoveryEligibility: String, Codable, CaseIterable, Identifiable, Sendable {
    case pass
    case fail
    case unknown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .pass:
            return "Eligible"
        case .fail:
            return "Not eligible"
        case .unknown:
            return "Check eligibility"
        }
    }
}

public struct DiscoveryFilterEvaluation: Equatable, Sendable {
    public let passesTitle: Bool
    public let eligibility: DiscoveryEligibility
    public let isTooOld: Bool

    public init(passesTitle: Bool, eligibility: DiscoveryEligibility, isTooOld: Bool) {
        self.passesTitle = passesTitle
        self.eligibility = eligibility
        self.isTooOld = isTooOld
    }

    public var entersInbox: Bool {
        passesTitle && !isTooOld && eligibility != .fail
    }
}

public enum DiscoveryFilter {
    public static func evaluate(
        _ posting: DiscoveredPostingPayload,
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        now: Date
    ) -> DiscoveryFilterEvaluation {
        DiscoveryFilterEvaluation(
            passesTitle: passesTitle(posting.title, profile: profile),
            eligibility: eligibility(for: posting, profile: profile, preferences: preferences),
            isTooOld: isTooOld(posting, profile: profile, now: now)
        )
    }

    // MARK: - Title

    static func passesTitle(_ title: String, profile: DiscoverySearchProfile) -> Bool {
        let normalizedTitle = SeniorityBand.normalizedRoleTitle(from: title)
        let titleTokens = Set(normalizedTitle.split(separator: " ").map(String.init))

        let isExcluded = profile.excludedTitleTerms.contains { term in
            let normalizedTerm = SeniorityBand.normalizedRoleTitle(from: term)
            return !normalizedTerm.isEmpty && DiscoveryText.containsPhrase(normalizedTerm, in: normalizedTitle)
        }
        guard !isExcluded else { return false }

        let targets = targetTokenSets(for: profile)
        guard !targets.isEmpty else { return true }
        return targets.contains { $0.isSubset(of: titleTokens) }
    }

    /// Seniority words are dropped so "Senior iOS Engineer" also matches "iOS Engineer II".
    static func targetTokenSets(for profile: DiscoverySearchProfile) -> [Set<String>] {
        profile.targetTitles.compactMap { target in
            let family = SeniorityBand.normalizedRoleFamily(from: target)
            let phrase = family.isEmpty ? SeniorityBand.normalizedRoleTitle(from: target) : family
            let tokens = Set(phrase.split(separator: " ").map(String.init)).subtracting(DiscoveryText.stopWords)
            return tokens.isEmpty ? nil : tokens
        }
    }

    // MARK: - Age

    static func isTooOld(_ posting: DiscoveredPostingPayload, profile: DiscoverySearchProfile, now: Date) -> Bool {
        guard let maxDays = profile.maxPostingAgeDays, maxDays > 0, let postedAt = posting.postedAt else {
            return false
        }
        return now.timeIntervalSince(postedAt) > TimeInterval(maxDays) * 86_400
    }

    // MARK: - Eligibility

    static func eligibility(
        for posting: DiscoveredPostingPayload,
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences
    ) -> DiscoveryEligibility {
        let rawLocation = posting.locationText ?? ""
        let location = DiscoveryText.normalized(rawLocation)
        let description = DiscoveryText.normalized(posting.descriptionText)

        let locationModes = JobMatchScoringService.inferWorkModes(from: rawLocation.lowercased())
        let modes = locationModes.isEmpty
            ? JobMatchScoringService.inferWorkModes(from: posting.descriptionText.lowercased())
            : locationModes
        let allowedModes = Set(preferences.normalizedAllowedWorkModes)
        if !allowedModes.isEmpty, !modes.isEmpty, modes.isDisjoint(with: allowedModes) {
            return .fail
        }

        let authorized = Set(profile.workAuthorizationCountries.map(DiscoveryCountryCatalog.canonicalCountry))
        let isRemote = locationModes.contains(.remote) || (location.isEmpty && modes.contains(.remote))
        var result: DiscoveryEligibility

        let locationCountries = DiscoveryCountryCatalog.countries(in: location)
        if !locationCountries.isEmpty {
            if authorized.isEmpty {
                result = .unknown
            } else {
                result = locationCountries.isDisjoint(with: authorized) ? .fail : .pass
            }
        } else if DiscoveryCountryCatalog.mentionsRegion(in: location) {
            result = .unknown
        } else if isRemote {
            result = .pass
        } else if location.isEmpty {
            result = .unknown
        } else {
            let preferred = preferences.normalizedPreferredLocations
                .map(DiscoveryText.normalized)
                .filter { !$0.isEmpty && $0 != "remote" }
            if preferred.contains(where: { DiscoveryText.containsPhrase($0, in: location) }) {
                result = .pass
            } else if preferred.isEmpty && authorized.isEmpty {
                result = .pass
            } else {
                // Without a city-to-country table an unmatched city can't be ruled out.
                result = .unknown
            }
        }

        let restriction = DiscoveryCountryCatalog.restrictions(in: description)
        if !restriction.countries.isEmpty {
            if authorized.isEmpty {
                result = result.cappedAtUnknown
            } else if restriction.countries.isDisjoint(with: authorized) {
                result = .fail
            }
        }
        if restriction.hasUnresolvedRestriction {
            result = result.cappedAtUnknown
        }

        if profile.requiresSponsorship == true && DiscoveryText.mentionsSponsorship(description) {
            return .unknown
        }

        return result
    }
}

private extension DiscoveryEligibility {
    var cappedAtUnknown: DiscoveryEligibility {
        self == .pass ? .unknown : self
    }
}

enum DiscoveryText {
    static let stopWords: Set<String> = ["a", "an", "and", "the", "of", "for", "to", "in", "at", "with"]

    /// Lowercases, folds diacritics and reduces everything but letters and digits to single spaces.
    static func normalized(_ text: String) -> String {
        text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "[^\\p{L}\\p{N}]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Whole-word match; both sides must already be normalized.
    static func containsPhrase(_ phrase: String, in text: String) -> Bool {
        (" " + text + " ").contains(" " + phrase + " ")
    }

    static func mentionsSponsorship(_ normalizedText: String) -> Bool {
        normalizedText.range(of: "\\b(sponsor\\w*|visas?|h ?1 ?b)\\b", options: .regularExpression) != nil
    }
}

enum DiscoveryCountryCatalog {
    struct Restriction: Equatable {
        var countries: Set<String> = []
        var hasUnresolvedRestriction = false
    }

    private struct Country {
        let name: String
        let aliases: [String]
        let codes: [String]
    }

    private static let catalog: [Country] = [
        Country(name: "united states", aliases: ["united states", "united states of america", "usa", "us", "u s", "u s a"], codes: ["us"]),
        Country(name: "united kingdom", aliases: ["united kingdom", "uk", "u k", "great britain", "britain", "england", "scotland", "wales"], codes: ["gb"]),
        Country(name: "india", aliases: ["india"], codes: ["in"]),
        Country(name: "canada", aliases: ["canada"], codes: ["ca"]),
        Country(name: "germany", aliases: ["germany", "deutschland"], codes: ["de"]),
        Country(name: "france", aliases: ["france"], codes: ["fr"]),
        Country(name: "netherlands", aliases: ["netherlands", "the netherlands", "holland"], codes: ["nl"]),
        Country(name: "ireland", aliases: ["ireland"], codes: ["ie"]),
        Country(name: "spain", aliases: ["spain"], codes: ["es"]),
        Country(name: "portugal", aliases: ["portugal"], codes: ["pt"]),
        Country(name: "italy", aliases: ["italy"], codes: ["it"]),
        Country(name: "poland", aliases: ["poland"], codes: ["pl"]),
        Country(name: "sweden", aliases: ["sweden"], codes: ["se"]),
        Country(name: "norway", aliases: ["norway"], codes: ["no"]),
        Country(name: "denmark", aliases: ["denmark"], codes: ["dk"]),
        Country(name: "finland", aliases: ["finland"], codes: ["fi"]),
        Country(name: "switzerland", aliases: ["switzerland"], codes: ["ch"]),
        Country(name: "austria", aliases: ["austria"], codes: ["at"]),
        Country(name: "belgium", aliases: ["belgium"], codes: ["be"]),
        Country(name: "australia", aliases: ["australia"], codes: ["au"]),
        Country(name: "new zealand", aliases: ["new zealand"], codes: ["nz"]),
        Country(name: "singapore", aliases: ["singapore"], codes: ["sg"]),
        Country(name: "japan", aliases: ["japan"], codes: ["jp"]),
        Country(name: "china", aliases: ["china"], codes: ["cn"]),
        Country(name: "hong kong", aliases: ["hong kong"], codes: ["hk"]),
        Country(name: "south korea", aliases: ["south korea", "korea"], codes: ["kr"]),
        Country(name: "israel", aliases: ["israel"], codes: ["il"]),
        Country(name: "united arab emirates", aliases: ["united arab emirates", "uae"], codes: ["ae"]),
        Country(name: "brazil", aliases: ["brazil", "brasil"], codes: ["br"]),
        Country(name: "mexico", aliases: ["mexico"], codes: ["mx"]),
        Country(name: "argentina", aliases: ["argentina"], codes: ["ar"]),
        Country(name: "colombia", aliases: ["colombia"], codes: ["co"]),
        Country(name: "philippines", aliases: ["philippines"], codes: ["ph"]),
        Country(name: "indonesia", aliases: ["indonesia"], codes: ["id"]),
        Country(name: "vietnam", aliases: ["vietnam", "viet nam"], codes: ["vn"]),
        Country(name: "pakistan", aliases: ["pakistan"], codes: ["pk"]),
        Country(name: "bangladesh", aliases: ["bangladesh"], codes: ["bd"]),
        Country(name: "sri lanka", aliases: ["sri lanka"], codes: ["lk"]),
        Country(name: "nigeria", aliases: ["nigeria"], codes: ["ng"]),
        Country(name: "kenya", aliases: ["kenya"], codes: ["ke"]),
        Country(name: "south africa", aliases: ["south africa"], codes: ["za"]),
        Country(name: "egypt", aliases: ["egypt"], codes: ["eg"]),
        Country(name: "turkey", aliases: ["turkey", "turkiye"], codes: ["tr"]),
        Country(name: "saudi arabia", aliases: ["saudi arabia"], codes: ["sa"])
    ]

    private static let regions: Set<String> = [
        "europe", "european union", "eu", "emea", "apac", "asia", "asia pacific", "americas",
        "north america", "south america", "latin america", "latam", "middle east", "africa",
        "anz", "nordics", "dach", "benelux"
    ]

    private static let countryByAlias: [String: String] = {
        var result: [String: String] = [:]
        for country in catalog {
            for alias in country.aliases {
                result[alias] = country.name
            }
        }
        return result
    }()

    private static let countryByCode: [String: String] = {
        var result: [String: String] = [:]
        for country in catalog {
            for code in country.codes {
                result[code] = country.name
            }
        }
        return result
    }()

    private static let restrictionPatterns: [NSRegularExpression] = [
        "\\b(?:must|need to|needs to|required to) (?:be )?(?:currently )?(?:based|located|residing|reside|live|living) (?:in|within) (?:the )?(\\p{L}+(?: \\p{L}+){0,3})",
        "\\b(?:authorized|authorised|eligible|permitted|entitled|legally able) to work (?:in|within|for) (?:the )?(\\p{L}+(?: \\p{L}+){0,3})",
        "\\bright to work (?:in|within) (?:the )?(\\p{L}+(?: \\p{L}+){0,3})"
    ].map { try! NSRegularExpression(pattern: $0) }

    private static let onlyPattern = try! NSRegularExpression(pattern: "\\b(\\p{L}+(?: \\p{L}+){0,3}) only\\b")

    /// User-entered names or ISO codes; unknown entries are kept as typed so they still match literally.
    static func canonicalCountry(_ entry: String) -> String {
        let normalized = DiscoveryText.normalized(entry)
        return countryByAlias[normalized] ?? countryByCode[normalized] ?? normalized
    }

    /// Two-letter codes are not matched in free text, since words like "in" and "it" collide with them.
    static func countries(in normalizedText: String) -> Set<String> {
        guard !normalizedText.isEmpty else { return [] }
        var result = Set<String>()
        for (alias, name) in countryByAlias where DiscoveryText.containsPhrase(alias, in: normalizedText) {
            result.insert(name)
        }
        return result
    }

    static func mentionsRegion(in normalizedText: String) -> Bool {
        regions.contains { DiscoveryText.containsPhrase($0, in: normalizedText) }
    }

    static func restrictions(in normalizedText: String) -> Restriction {
        var restriction = Restriction()
        let range = NSRange(normalizedText.startIndex..., in: normalizedText)

        for pattern in restrictionPatterns {
            for match in pattern.matches(in: normalizedText, range: range) {
                guard let captured = Range(match.range(at: 1), in: normalizedText) else { continue }
                let words = normalizedText[captured].split(separator: " ").map(String.init)
                switch resolvePlace(words: words, fromEnd: false) {
                case .country(let name):
                    restriction.countries.insert(name)
                case .region, .none:
                    restriction.hasUnresolvedRestriction = true
                }
            }
        }

        // "X only" counts only when X names a place; "full time only" isn't a location rule.
        for match in onlyPattern.matches(in: normalizedText, range: range) {
            guard let captured = Range(match.range(at: 1), in: normalizedText) else { continue }
            let words = normalizedText[captured].split(separator: " ").map(String.init)
            switch resolvePlace(words: words, fromEnd: true) {
            case .country(let name):
                restriction.countries.insert(name)
            case .region:
                restriction.hasUnresolvedRestriction = true
            case .none:
                break
            }
        }

        return restriction
    }

    private enum Place {
        case country(String)
        case region
    }

    private static func resolvePlace(words: [String], fromEnd: Bool) -> Place? {
        for length in stride(from: min(words.count, 4), through: 1, by: -1) {
            let slice = fromEnd ? Array(words.suffix(length)) : Array(words.prefix(length))
            let candidate = slice.joined(separator: " ")
            if let name = countryByAlias[candidate] {
                return .country(name)
            }
            if regions.contains(candidate) {
                return .region
            }
        }
        return nil
    }
}
