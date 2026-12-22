import Foundation
import SwiftData

public enum DiscoverySaveOutcome {
    case created(JobApplication)
    /// An application already carries this posting's source key; nothing was created.
    case existing(JobApplication)
    /// The duplicate check matched another application; nothing was created.
    case possibleDuplicate(JobApplication, reason: String)

    public var application: JobApplication {
        switch self {
        case .created(let application), .existing(let application), .possibleDuplicate(let application, _):
            return application
        }
    }
}

public enum DiscoverySaveService {
    /// Creates a Saved application the way the native host saves captures; mark the discovered job saved only after this returns.
    @MainActor
    public static func save(
        _ job: DiscoveredJob,
        companyID: UUID?,
        in sharedContext: ModelContext,
        allowPossibleDuplicate: Bool = false
    ) throws -> DiscoverySaveOutcome {
        let sourceKey = job.sourceKey
        let existingDescriptor = FetchDescriptor<JobApplication>(predicate: #Predicate { $0.discoverySourceKey == sourceKey })
        if let existing = try sharedContext.fetch(existingDescriptor).first {
            return .existing(existing)
        }

        let companyName = try watchedCompanyName(companyID: companyID, in: sharedContext)
            ?? JobBoardText.nonEmpty(job.companyName)
            ?? "Unknown Company"
        let role = JobBoardText.nonEmpty(job.title) ?? "Unknown Role"

        if !allowPossibleDuplicate {
            let duplicate = DuplicateDetectionService.checkForDuplicate(
                url: job.url,
                company: companyName,
                role: role,
                context: sharedContext
            )
            if duplicate.isDuplicate,
               let matchedID = duplicate.matchedApplicationID,
               let match = try sharedContext.fetch(FetchDescriptor<JobApplication>(predicate: #Predicate { $0.id == matchedID })).first {
                return .possibleDuplicate(match, reason: duplicate.matchReason ?? "Possible duplicate")
            }
        }

        let cycle = try JobSearchCycleMigrationService.ensureActiveCycle(in: sharedContext)
        let application = JobApplication(
            companyName: companyName,
            role: role,
            location: job.locationText ?? "",
            jobURL: JobBoardText.nonEmpty(job.url),
            jobDescription: JobBoardText.nonEmpty(job.descriptionText),
            status: .saved,
            platform: Platform.resolve(rawPlatform: nil, url: job.url),
            postedAt: job.postedAt
        )
        application.discoverySourceKey = sourceKey

        sharedContext.insert(application)
        application.assignCycle(cycle)
        _ = try? CompanyLinkingService.ensureCompanyLinked(for: application, in: sharedContext)
        try? ApplicationChecklistService().sync(for: application, trigger: .applicationCreated, in: sharedContext)
        ApplicationTimelineRecorderService.seedInitialHistory(for: application, in: sharedContext)

        if sharedContext.hasChanges {
            try sharedContext.save()
        }
        return .created(application)
    }

    private static func watchedCompanyName(companyID: UUID?, in context: ModelContext) throws -> String? {
        guard let companyID else { return nil }
        let descriptor = FetchDescriptor<CompanyProfile>(predicate: #Predicate { $0.id == companyID })
        return JobBoardText.nonEmpty(try context.fetch(descriptor).first?.name)
    }
}

public enum DiscoveryInbox {
    /// Open, new postings, minus unwatched boards' and any an application already has by source key or canonical URL, best score first.
    /// `savedCanonicalURLs` must come from `DiscoveryURLCanonicalizer.canonical`.
    public static func visibleJobs(
        _ jobs: [DiscoveredJob],
        savedSourceKeys: Set<String>,
        savedCanonicalURLs: Set<String> = [],
        watchedBoardKeys: Set<String>
    ) -> [DiscoveredJob] {
        jobs
            .filter { job in
                job.isOpen
                    && job.state == .new
                    && (job.origin != .board || watchedBoardKeys.contains(job.boardKey))
                    && !savedSourceKeys.contains(job.sourceKey)
                    && !(DiscoveryURLCanonicalizer.canonical(job.url).map(savedCanonicalURLs.contains) ?? false)
            }
            .sorted { lhs, rhs in
                if lhs.localScore != rhs.localScore {
                    return lhs.localScore > rhs.localScore
                }
                return (lhs.postedAt ?? lhs.firstSeenAt) > (rhs.postedAt ?? rhs.firstSeenAt)
            }
    }
}
