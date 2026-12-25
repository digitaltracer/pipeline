import Foundation

public struct JobBoardURLMatch: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        case greenhouseBoardNameRequired
    }

    public let reference: JobBoardReference?
    public let needsConfirmation: Bool
    public let reason: Reason?

    public init(reference: JobBoardReference?, needsConfirmation: Bool = false, reason: Reason? = nil) {
        self.reference = reference
        self.needsConfirmation = needsConfirmation
        self.reason = reason
    }
}

public enum JobBoardURLParser {
    /// Returns nil when the URL isn't a recognizable job-board URL.
    public static func parse(_ urlString: String) -> JobBoardURLMatch? {
        var trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }

        guard let components = URLComponents(string: trimmed),
              let host = components.host?.lowercased()
        else {
            return nil
        }

        let pathComponents = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        let firstComponent = pathComponents.first

        switch host {
        case "boards.greenhouse.io", "job-boards.greenhouse.io":
            if firstComponent?.lowercased() == "embed" {
                if let slug = queryValue(named: "for", in: components) {
                    return JobBoardURLMatch(reference: JobBoardReference(provider: .greenhouse, slug: slug))
                }
            } else if let slug = firstComponent {
                return JobBoardURLMatch(reference: JobBoardReference(provider: .greenhouse, slug: slug))
            }
        case "jobs.lever.co":
            if let slug = firstComponent {
                return JobBoardURLMatch(reference: JobBoardReference(provider: .lever, slug: slug))
            }
        case "jobs.eu.lever.co":
            if let slug = firstComponent {
                return JobBoardURLMatch(reference: JobBoardReference(provider: .lever, slug: slug, region: .eu))
            }
        case "jobs.ashbyhq.com":
            if let slug = firstComponent {
                return JobBoardURLMatch(reference: JobBoardReference(provider: .ashby, slug: slug))
            }
        case "apply.workable.com":
            // `/j/<code>` posting links don't name the account.
            if let slug = firstComponent?.lowercased(), !workableReservedPaths.contains(slug) {
                return JobBoardURLMatch(reference: JobBoardReference(provider: .workable, slug: slug))
            }
        case "jobs.smartrecruiters.com", "careers.smartrecruiters.com":
            if let companyID = firstComponent, !smartRecruitersReservedPaths.contains(companyID.lowercased()) {
                return JobBoardURLMatch(reference: JobBoardReference(provider: .smartRecruiters, slug: companyID))
            }
        default:
            // Legacy `<account>.workable.com` careers pages redirect to apply.workable.com/<account>.
            let labels = host.split(separator: ".").map(String.init)
            if labels.count == 3, labels[1] == "workable", labels[2] == "com", !workableReservedSubdomains.contains(labels[0]) {
                return JobBoardURLMatch(reference: JobBoardReference(provider: .workable, slug: labels[0]))
            }
        }

        // Custom careers domains embed Greenhouse without exposing the board name.
        if queryValue(named: "gh_jid", in: components) != nil {
            return JobBoardURLMatch(reference: nil, needsConfirmation: true, reason: .greenhouseBoardNameRequired)
        }

        return nil
    }

    private static let workableReservedPaths: Set<String> = ["j", "api", "static", "assets"]
    private static let workableReservedSubdomains: Set<String> = [
        "www", "apply", "jobs", "help", "resources", "jobseekers", "api", "marketplace", "blog", "developers", "status"
    ]
    private static let smartRecruitersReservedPaths: Set<String> = ["external-referrals", "sr-jobs", "oneclick-ui", "search"]

    private static func queryValue(named name: String, in components: URLComponents) -> String? {
        let item = components.queryItems?.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return JobBoardText.nonEmpty(item?.value)
    }
}
