import Foundation

public enum DiscoveryURLCanonicalizer {
    private static let trackingParameters: Set<String> = [
        "gclid", "fbclid", "msclkid", "mc_cid", "mc_eid", "ref", "ref_src", "refid", "src", "source",
        "trk", "trkinfo", "trackingid", "gh_src", "lever-source", "lever-origin"
    ]

    /// Reduces a posting URL to a stable form for matching; nil when it isn't an http(s) URL.
    public static func canonical(_ urlString: String?) -> String? {
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = components.host?.lowercased(), !host.isEmpty
        else {
            return nil
        }
        if host.hasPrefix("www.") {
            host.removeFirst(4)
        }
        let path = components.path.count > 1 && components.path.hasSuffix("/")
            ? String(components.path.dropLast())
            : components.path
        let queryItems = components.queryItems ?? []

        if URLHelpers.hostMatches(host, domain: "linkedin.com") {
            if let id = linkedInJobID(path: path, queryItems: queryItems) {
                return "https://linkedin.com/jobs/view/\(id)"
            }
        } else if URLHelpers.hostMatches(host, domain: "indeed.com") {
            if let jk = queryItems.first(where: { $0.name.lowercased() == "jk" })?.value, !jk.isEmpty {
                return "https://indeed.com/viewjob?jk=\(jk)"
            }
        } else if URLHelpers.hostMatches(host, domain: "naukri.com") {
            return "https://\(host)\(path)"
        }

        var result = URLComponents()
        result.scheme = "https"
        result.host = host
        result.path = path
        let kept = queryItems
            .filter { item in
                let name = item.name.lowercased()
                return !name.hasPrefix("utm_") && !trackingParameters.contains(name)
            }
            .sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
        result.queryItems = kept.isEmpty ? nil : kept
        return result.string
    }

    /// `/jobs/view/<id>`, `/comm/jobs/view/<id>` and slugged `/jobs/view/<title>-<id>`, or a `currentJobId` query.
    private static func linkedInJobID(path: String, queryItems: [URLQueryItem]) -> String? {
        if let match = path.range(of: "^(?:/comm)?/jobs/view/(?:[^/]*-)?[0-9]+(?:/|$)", options: .regularExpression) {
            let segment = path[match].split(separator: "/").last.map(String.init) ?? ""
            let digits = segment.split(separator: "-").last.map(String.init) ?? ""
            if !digits.isEmpty, digits.allSatisfy(\.isNumber) {
                return digits
            }
        }
        if let current = queryItems.first(where: { $0.name == "currentJobId" })?.value,
           !current.isEmpty, current.allSatisfy(\.isNumber) {
            return current
        }
        return nil
    }
}

enum DiscoveryDedupe {
    /// Normalized company and title; nil when either is missing, since a lone title matches too much.
    static func key(companyName: String?, title: String) -> String? {
        guard let companyName else { return nil }
        let company = CompanyProfile.normalizedName(from: companyName)
        let role = CompanyProfile.normalizedRoleTitle(title)
        guard !company.isEmpty, !role.isEmpty else { return nil }
        return company + "|" + role
    }

    /// Marks non-board repeats as `filtered` with `duplicateOfSourceKey`; a board posting wins, else the oldest one. Boards are never hidden.
    static func apply(to jobs: [DiscoveredJob]) {
        var groups: [String: [DiscoveredJob]] = [:]
        for job in jobs {
            job.duplicateOfSourceKey = nil
            guard job.isOpen, let key = key(companyName: job.companyName, title: job.title) else { continue }
            groups[key, default: []].append(job)
        }

        for group in groups.values where group.count > 1 {
            let ordered = group.sorted(by: isPreferred)
            guard let keeper = ordered.first else { continue }
            for job in ordered.dropFirst() where job.origin != .board {
                job.duplicateOfSourceKey = keeper.sourceKey
                if job.state == .new {
                    job.state = .filtered
                }
            }
        }
    }

    private static func isPreferred(_ lhs: DiscoveredJob, over rhs: DiscoveredJob) -> Bool {
        let lhsIsBoard = lhs.origin == .board
        let rhsIsBoard = rhs.origin == .board
        if lhsIsBoard != rhsIsBoard {
            return lhsIsBoard
        }
        if lhs.firstSeenAt != rhs.firstSeenAt {
            return lhs.firstSeenAt < rhs.firstSeenAt
        }
        return lhs.sourceKey < rhs.sourceKey
    }
}
