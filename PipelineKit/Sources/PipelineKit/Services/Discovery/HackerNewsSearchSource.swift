import Foundation

/// The monthly "Ask HN: Who is hiring?" thread, read through the Algolia HN API; each top-level comment is one posting.
public struct HackerNewsSearchSource: DiscoverySearchSource {
    static let author = "whoishiring"
    static let titlePrefix = "Ask HN: Who is hiring?"
    /// The items response carries every nested reply, so a busy month outgrows the default cap.
    public static let maxResponseBytes = 24 * 1024 * 1024

    struct CachedStory: Codable, Equatable {
        let storyID: Int
        let postedAt: Date
    }

    private struct SearchResponse: Decodable {
        let hits: LossyDecodableList<Hit>
    }

    private struct Hit: Decodable {
        let objectID: String
        let title: String
        let createdAtI: TimeInterval

        enum CodingKeys: String, CodingKey {
            case objectID
            case title
            case createdAtI = "created_at_i"
        }
    }

    private struct Story: Decodable {
        let children: LossyDecodableList<Comment>
    }

    /// Nested replies aren't decoded; only top-level comments are postings.
    private struct Comment: Decodable {
        let id: Int
        let type: String?
        let author: String?
        let text: String?
        let createdAt: String?

        enum CodingKeys: String, CodingKey {
            case id
            case type
            case author
            case text
            case createdAt = "created_at"
        }
    }

    public let id = "hn"
    public let displayName = "Hacker News"
    public let attributionURL = URL(string: "https://news.ycombinator.com")!
    /// The thread changes monthly, but comments keep arriving, so once a day.
    public let minimumInterval: TimeInterval = 24 * 60 * 60

    /// UserDefaults is thread-safe but not marked Sendable.
    nonisolated(unsafe) private let defaults: UserDefaults
    private let now: @Sendable () -> Date

    public init(defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = { Date() }) {
        self.defaults = defaults
        self.now = now
    }

    public func fetch(
        profile: DiscoverySearchProfile,
        preferences: JobMatchPreferences,
        transport: @escaping JobBoardTransport
    ) async throws -> DiscoverySearchResult {
        guard profile.targetTitles.contains(where: { JobBoardText.nonEmpty($0) != nil }) else {
            throw DiscoverySearchSourceError.missingTargetTitle
        }

        let http = JobBoardHTTPClient(transport: transport, maxResponseBytes: Self.maxResponseBytes)
        let storyID = try await currentStoryID(http: http)

        let story = try await http.decode(Story.self, from: Self.algoliaComponents(path: "/api/v1/items/\(storyID)"))

        var postings: [DiscoveredPostingPayload] = []
        var skipped = 0
        for comment in story.children.elements {
            guard comment.type == nil || comment.type == "comment",
                  JobBoardText.nonEmpty(comment.author) != nil,
                  let text = JobBoardText.nonEmpty(comment.text),
                  !Self.removedMarkers.contains(text.lowercased()),
                  let posting = HackerNewsPostingParser.posting(
                    commentID: comment.id,
                    html: text,
                    postedAt: JobBoardDates.iso8601(comment.createdAt),
                    profile: profile,
                    sourceName: displayName,
                    boardKey: boardKey
                  )
            else {
                skipped += 1
                continue
            }
            postings.append(posting)
        }

        return DiscoverySearchResult(
            postings: postings,
            isComplete: story.children.skippedCount == 0,
            skippedCount: skipped + story.children.skippedCount
        )
    }

    private static let removedMarkers: Set<String> = ["[deleted]", "[dead]", "[flagged]"]

    /// Reuses the cached story while it's from the current month; otherwise looks up the latest one.
    private func currentStoryID(http: JobBoardHTTPClient) async throws -> Int {
        let current = now()
        if let cached = cachedStory(), Self.isSameMonth(cached.postedAt, current) {
            return cached.storyID
        }

        var components = Self.algoliaComponents(path: "/api/v1/search_by_date")
        components.queryItems = [
            URLQueryItem(name: "tags", value: "story,author_\(Self.author)"),
            URLQueryItem(name: "hitsPerPage", value: "20")
        ]
        let response = try await http.decode(SearchResponse.self, from: components)
        guard let latest = response.hits.elements
            .filter({ $0.title.lowercased().hasPrefix(Self.titlePrefix.lowercased()) })
            .max(by: { $0.createdAtI < $1.createdAtI }),
              let storyID = Int(latest.objectID)
        else {
            throw DiscoverySearchSourceError.noHiringThread
        }

        let story = CachedStory(storyID: storyID, postedAt: Date(timeIntervalSince1970: latest.createdAtI))
        if let data = try? JSONEncoder().encode(story) {
            defaults.set(data, forKey: Constants.UserDefaultsKeys.discoveryHackerNewsStory)
        }
        return storyID
    }

    func cachedStory() -> CachedStory? {
        guard let data = defaults.data(forKey: Constants.UserDefaultsKeys.discoveryHackerNewsStory) else { return nil }
        return try? JSONDecoder().decode(CachedStory.self, from: data)
    }

    static func isSameMonth(_ lhs: Date, _ rhs: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar.isDate(lhs, equalTo: rhs, toGranularity: .month)
    }

    private static func algoliaComponents(path: String) -> URLComponents {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "hn.algolia.com"
        components.path = path
        return components
    }
}

/// Reads the `Company | Role | Location | ...` first line that "Who is hiring?" comments conventionally start with.
enum HackerNewsPostingParser {
    static let fallbackTitle = "Open roles"
    private static let maxTitleLength = 120

    private enum SegmentKind {
        case url
        case compensation
        case employmentType
        case other
    }

    static func posting(
        commentID: Int,
        html: String,
        postedAt: Date?,
        profile: DiscoverySearchProfile,
        sourceName: String,
        boardKey: String
    ) -> DiscoveredPostingPayload? {
        // HN separates paragraphs with bare `<p>` tags, which the shared stripper would otherwise flatten into one line.
        let text = JobBoardText.plainText(fromHTML: html.replacingOccurrences(of: "<p>", with: "\n\n", options: .caseInsensitive))
        guard let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first,
              firstLine.contains("|")
        else {
            return nil
        }

        let segments = firstLine
            .split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let companySegment = segments.first, let company = companyName(from: companySegment) else { return nil }

        let rest = Array(segments.dropFirst())
        let kinds = rest.map(kind(of:))
        let targetTokens = Set(DiscoveryFilter.targetTokenSets(for: profile).flatMap { $0 })

        var titleIndex: Int?
        var bestScore = 0
        for (index, segment) in rest.enumerated() where kinds[index] == .other && segment.count <= maxTitleLength {
            let score = roleScore(segment, targetTokens: targetTokens)
            if score > bestScore {
                bestScore = score
                titleIndex = index
            }
        }

        let locations = rest.enumerated()
            .filter { $0.offset != titleIndex && kinds[$0.offset] == .other && looksLikeLocation($0.element) }
            .map(\.element)

        // An unsure guess still becomes a posting; the inbox filter decides relevance.
        let title = titleIndex.map { rest[$0] }
            ?? rest.enumerated().first { kinds[$0.offset] == .other && !locations.contains($0.element) && $0.element.count <= maxTitleLength }?.element
            ?? fallbackTitle

        let permalink = "https://news.ycombinator.com/item?id=\(commentID)"
        return DiscoveredPostingPayload(
            provider: nil,
            origin: .search,
            sourceName: sourceName,
            attributionURL: permalink,
            boardKey: boardKey,
            postingID: String(commentID),
            url: permalink,
            title: title,
            companyName: company,
            locationText: locations.isEmpty ? nil : locations.joined(separator: ", "),
            descriptionText: text,
            postedAt: postedAt,
            compensationText: rest.enumerated().first { kinds[$0.offset] == .compensation }?.element
        )
    }

    /// Drops a trailing parenthetical such as "(YC S19)" or "(https://acme.com)".
    static func companyName(from segment: String) -> String? {
        let stripped = segment.replacingOccurrences(of: "\\s*\\([^)]*\\)\\s*$", with: "", options: .regularExpression)
        return JobBoardText.nonEmpty(stripped) ?? JobBoardText.nonEmpty(segment)
    }

    private static let roleWords: Set<String> = [
        "engineer", "engineers", "engineering", "developer", "developers", "dev", "designer", "design",
        "manager", "scientist", "lead", "architect", "analyst", "sre", "devops", "swe", "programmer",
        "specialist", "consultant", "administrator", "researcher", "recruiter", "director", "head", "vp",
        "cto", "intern", "founding", "product", "marketing", "sales", "support", "qa", "tester", "writer",
        "frontend", "backend", "fullstack", "stack", "mobile", "ios", "android", "ml", "data", "security",
        "infrastructure", "platform", "staff", "principal", "senior", "junior", "associate", "operations"
    ]

    private static let employmentWords: Set<String> = [
        "full", "time", "part", "fulltime", "parttime", "ft", "pt", "contract", "contractor", "contracting",
        "freelance", "permanent", "perm", "temporary", "temp", "or", "and", "to", "hire", "w2", "c2c", "1099"
    ]

    private static let locationWords: Set<String> = [
        "remote", "remotely", "onsite", "hybrid", "office", "relocation", "wfh", "anywhere", "worldwide",
        "timezone", "timezones", "tz", "utc", "est", "pst", "cet", "sf", "nyc", "london", "berlin", "paris",
        "amsterdam", "toronto", "seattle", "austin", "boston", "chicago", "bangalore", "bengaluru", "dublin"
    ]

    private static func kind(of segment: String) -> SegmentKind {
        let lowered = segment.lowercased()
        if lowered.contains("http") || lowered.contains("www.") || lowered.range(of: "^[a-z0-9-]+(\\.[a-z0-9-]+)+(/\\S*)?$", options: .regularExpression) != nil {
            return .url
        }
        if lowered.range(of: "[$€£₹¥]|\\b\\d+(\\.\\d+)?\\s*k\\b|\\b(usd|eur|gbp|inr|salary|equity)\\b", options: .regularExpression) != nil {
            return .compensation
        }
        let tokens = DiscoveryText.normalized(segment).split(separator: " ").map(String.init)
        if !tokens.isEmpty, tokens.allSatisfy(employmentWords.contains) {
            return .employmentType
        }
        return .other
    }

    private static func roleScore(_ segment: String, targetTokens: Set<String>) -> Int {
        let tokens = Set(SeniorityBand.normalizedRoleTitle(from: segment).split(separator: " ").map(String.init))
            .union(DiscoveryText.normalized(segment).split(separator: " ").map(String.init))
        return tokens.intersection(roleWords).count + 2 * tokens.intersection(targetTokens).count
    }

    private static func looksLikeLocation(_ segment: String) -> Bool {
        let normalized = DiscoveryText.normalized(segment)
        let tokens = Set(normalized.split(separator: " ").map(String.init))
        if !tokens.isDisjoint(with: locationWords) || normalized.contains("on site") || normalized.contains("in person") {
            return true
        }
        if !DiscoveryCountryCatalog.countries(in: normalized).isEmpty || DiscoveryCountryCatalog.mentionsRegion(in: normalized) {
            return true
        }
        // "Boston, MA" or "Utrecht, The Netherlands"
        return segment.range(of: "^[\\p{L} .'-]+, [\\p{L} .'-]+$", options: .regularExpression) != nil
            && tokens.isDisjoint(with: roleWords)
    }
}
