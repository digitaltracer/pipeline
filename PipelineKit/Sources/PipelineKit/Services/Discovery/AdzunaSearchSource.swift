import Foundation

public struct AdzunaCredentials: Equatable, Sendable {
    public let appID: String
    public let appKey: String

    public init(appID: String, appKey: String) {
        self.appID = appID
        self.appKey = appKey
    }
}

/// The user's own Adzuna key lives only in this device's Keychain, never in UserDefaults or iCloud.
public enum AdzunaCredentialStore {
    static let appIDAccount = "adzuna.appID"
    static let appKeyAccount = "adzuna.appKey"

    public static func load(from keychain: KeychainService = .shared) -> AdzunaCredentials? {
        guard let appID = JobBoardText.nonEmpty(try? keychain.secret(account: appIDAccount)),
              let appKey = JobBoardText.nonEmpty(try? keychain.secret(account: appKeyAccount))
        else {
            return nil
        }
        return AdzunaCredentials(appID: appID, appKey: appKey)
    }

    public static func save(_ credentials: AdzunaCredentials, to keychain: KeychainService = .shared) throws {
        try keychain.saveSecret(credentials.appID, account: appIDAccount)
        try keychain.saveSecret(credentials.appKey, account: appKeyAccount)
    }

    public static func clear(from keychain: KeychainService = .shared) throws {
        try keychain.deleteSecret(account: appIDAccount)
        try keychain.deleteSecret(account: appKeyAccount)
    }
}

public struct AdzunaCountry: Identifiable, Hashable, Sendable {
    public let code: String
    public let name: String
    let currencySymbol: String

    public var id: String { code }
}

/// Adzuna job search with the user's own free key; its terms require labelling each advert "Jobs by Adzuna".
public struct AdzunaSearchSource: DiscoverySearchSource {
    public static let pseudoBoardKey = "search:adzuna"
    public static let attributionText = "Jobs by Adzuna"
    /// The terms ask for "Jobs" to link here.
    public static let homeURL = URL(string: "https://www.adzuna.co.uk")!
    public static let signUpURL = URL(string: "https://developer.adzuna.com/signup")!
    /// Free keys allow 25 calls a minute and 250 a day.
    public static let maxCallsPerRun = 6
    static let maxTitles = 3
    static let resultsPerPage = 50

    /// Adzuna's docs don't enumerate countries; this is the set published by third-party clients, minus Russia.
    public static let supportedCountries: [AdzunaCountry] = [
        AdzunaCountry(code: "au", name: "Australia", currencySymbol: "A$"),
        AdzunaCountry(code: "at", name: "Austria", currencySymbol: "€"),
        AdzunaCountry(code: "br", name: "Brazil", currencySymbol: "R$"),
        AdzunaCountry(code: "ca", name: "Canada", currencySymbol: "C$"),
        AdzunaCountry(code: "fr", name: "France", currencySymbol: "€"),
        AdzunaCountry(code: "de", name: "Germany", currencySymbol: "€"),
        AdzunaCountry(code: "in", name: "India", currencySymbol: "₹"),
        AdzunaCountry(code: "it", name: "Italy", currencySymbol: "€"),
        AdzunaCountry(code: "mx", name: "Mexico", currencySymbol: "MX$"),
        AdzunaCountry(code: "nl", name: "Netherlands", currencySymbol: "€"),
        AdzunaCountry(code: "nz", name: "New Zealand", currencySymbol: "NZ$"),
        AdzunaCountry(code: "pl", name: "Poland", currencySymbol: "PLN "),
        AdzunaCountry(code: "sg", name: "Singapore", currencySymbol: "S$"),
        AdzunaCountry(code: "za", name: "South Africa", currencySymbol: "R"),
        AdzunaCountry(code: "es", name: "Spain", currencySymbol: "€"),
        AdzunaCountry(code: "gb", name: "United Kingdom", currencySymbol: "£"),
        AdzunaCountry(code: "us", name: "United States", currencySymbol: "$")
    ]

    public static var defaultCountryCode: String {
        let region = Locale.current.region?.identifier.lowercased() ?? ""
        return supportedCountries.contains { $0.code == region } ? region : "us"
    }

    struct Query: Equatable {
        let what: String
        let location: String?
    }

    private struct Response: Decodable {
        let results: LossyDecodableList<Job>
    }

    private struct Job: Decodable {
        struct Named: Decodable {
            let displayName: String?

            enum CodingKeys: String, CodingKey {
                case displayName = "display_name"
            }
        }

        let id: String
        let title: String
        let description: String?
        let created: String?
        let redirectURL: String
        let company: Named?
        let location: Named?
        let salaryMin: Double?
        let salaryMax: Double?
        let salaryIsPredicted: Bool

        enum CodingKeys: String, CodingKey {
            case id
            case title
            case description
            case created
            case redirectURL = "redirect_url"
            case company
            case location
            case salaryMin = "salary_min"
            case salaryMax = "salary_max"
            case salaryIsPredicted = "salary_is_predicted"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? container.decode(String.self, forKey: .id) {
                id = text
            } else {
                id = String(try container.decode(Int.self, forKey: .id))
            }
            title = try container.decode(String.self, forKey: .title)
            description = try container.decodeIfPresent(String.self, forKey: .description)
            created = try container.decodeIfPresent(String.self, forKey: .created)
            redirectURL = try container.decode(String.self, forKey: .redirectURL)
            company = try? container.decodeIfPresent(Named.self, forKey: .company)
            location = try? container.decodeIfPresent(Named.self, forKey: .location)
            salaryMin = try? container.decodeIfPresent(Double.self, forKey: .salaryMin)
            salaryMax = try? container.decodeIfPresent(Double.self, forKey: .salaryMax)
            if let flag = try? container.decodeIfPresent(String.self, forKey: .salaryIsPredicted) {
                salaryIsPredicted = flag == "1"
            } else {
                salaryIsPredicted = ((try? container.decodeIfPresent(Int.self, forKey: .salaryIsPredicted)) ?? 0) == 1
            }
        }
    }

    public let id = "adzuna"
    public let displayName = "Adzuna"
    public var attributionURL: URL { Self.homeURL }
    /// At most 4 runs a day keeps a full run well inside the free 250 calls a day.
    public let minimumInterval: TimeInterval = 6 * 60 * 60

    private let credentials: AdzunaCredentials?
    private let country: AdzunaCountry

    public init(credentials: AdzunaCredentials?, countryCode: String) {
        self.credentials = credentials
        self.country = Self.supportedCountries.first { $0.code == countryCode.lowercased() }
            ?? Self.supportedCountries.first { $0.code == "us" }!
    }

    /// One query per target title, up to 3, for the first preferred place; no place when only remote work is allowed.
    static func queries(profile: DiscoverySearchProfile, preferences: JobMatchPreferences) -> [Query] {
        let remoteOnly = preferences.normalizedAllowedWorkModes == [.remote]
        let location = remoteOnly ? nil : preferences.normalizedPreferredLocations.first { DiscoveryText.normalized($0) != "remote" }
        var seen = Set<String>()
        return profile.targetTitles
            .compactMap(JobBoardText.nonEmpty)
            .filter { seen.insert($0.lowercased()).inserted }
            .prefix(maxTitles)
            .map { Query(what: $0, location: location) }
    }

    public func fetch(
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        transport: @escaping JobBoardTransport
    ) async throws -> DiscoverySearchResult {
        guard let credentials else {
            throw DiscoverySearchSourceError.missingCredentials
        }
        let queries = Self.queries(profile: profile, preferences: preferences)
        guard !queries.isEmpty else {
            throw DiscoverySearchSourceError.missingTargetTitle
        }

        let http = JobBoardHTTPClient(transport: transport)
        var calls = 0
        var postings: [DiscoveredPostingPayload] = []
        var seenIDs = Set<String>()
        var isComplete = true
        // Page 1 of every query first, then page 2 of full ones, so the call cap spreads across titles.
        var pending = queries.map { (query: $0, page: 1) }

        while !pending.isEmpty {
            let (query, page) = pending.removeFirst()
            guard calls < Self.maxCallsPerRun else {
                isComplete = false
                break
            }
            calls += 1

            let response: Response
            do {
                response = try await http.decode(Response.self, from: components(for: query, page: page, credentials: credentials))
            } catch JobBoardFetchError.rateLimited {
                // Stop for this run; keep what already arrived.
                guard !postings.isEmpty else { throw JobBoardFetchError.rateLimited(retryAfter: nil) }
                isComplete = false
                break
            } catch JobBoardFetchError.server(let status) where status == 401 || status == 403 {
                throw DiscoverySearchSourceError.credentialsRejected
            }

            if response.results.skippedCount > 0 {
                isComplete = false
            }
            for job in response.results.elements where seenIDs.insert(job.id).inserted {
                postings.append(posting(from: job))
            }
            if page == 1, response.results.decodedCount >= Self.resultsPerPage {
                pending.append((query, 2))
            }
        }

        return DiscoverySearchResult(postings: postings, isComplete: isComplete)
    }

    private func components(for query: Query, page: Int, credentials: AdzunaCredentials) -> URLComponents {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.adzuna.com"
        components.path = "/v1/api/jobs/\(country.code)/search/\(page)"
        var items = [
            URLQueryItem(name: "app_id", value: credentials.appID),
            URLQueryItem(name: "app_key", value: credentials.appKey),
            URLQueryItem(name: "results_per_page", value: String(Self.resultsPerPage)),
            URLQueryItem(name: "what", value: query.what)
        ]
        if let location = query.location {
            items.append(URLQueryItem(name: "where", value: location))
        }
        items.append(URLQueryItem(name: "content-type", value: "application/json"))
        components.queryItems = items
        return components
    }

    private func posting(from job: Job) -> DiscoveredPostingPayload {
        DiscoveredPostingPayload(
            provider: nil,
            origin: .search,
            sourceName: displayName,
            attributionURL: Self.homeURL.absoluteString,
            boardKey: boardKey,
            postingID: job.id,
            url: job.redirectURL,
            title: JobBoardText.plainText(fromHTML: job.title),
            companyName: JobBoardText.nonEmpty(job.company?.displayName),
            locationText: JobBoardText.nonEmpty(job.location?.displayName),
            descriptionText: job.description.map(JobBoardText.plainText(fromHTML:)) ?? "",
            descriptionIsSnippet: true,
            postedAt: JobBoardDates.iso8601(job.created),
            // Predicted salaries are Adzuna Jobsworth estimates, which carry their own attribution rules.
            compensationText: job.salaryIsPredicted ? nil : compensation(min: job.salaryMin, max: job.salaryMax)
        )
    }

    func compensation(min: Double?, max: Double?) -> String? {
        let low = min.flatMap { $0 > 0 ? Int($0.rounded()) : nil }
        let high = max.flatMap { $0 > 0 ? Int($0.rounded()) : nil }
        let format: (Int) -> String = { country.currencySymbol + $0.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US"))) }
        switch (low, high) {
        case let (low?, high?) where high > low:
            return "\(format(low))–\(format(high))"
        case let (low?, _):
            return format(low)
        case let (nil, high?):
            return "Up to \(format(high))"
        default:
            return nil
        }
    }
}
