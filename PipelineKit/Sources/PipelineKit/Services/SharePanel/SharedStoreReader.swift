import Foundation
import SwiftData

/// An application as far as the share panel needs to know it.
public struct TrackedJob: Equatable, Sendable {
    public let id: UUID
    public let company: String
    public let role: String
    public let status: ApplicationStatus
    let canonicalURL: String?
    let location: String
    let hasDescription: Bool
    let createdAt: Date

    init(_ application: JobApplication) {
        self.init(
            id: application.id, company: application.companyName, role: application.role, status: application.status,
            canonicalURL: DiscoveryURLCanonicalizer.canonical(application.jobURL), location: application.location,
            hasDescription: !(application.jobDescription ?? "").isEmpty, createdAt: application.createdAt
        )
    }

    init(
        id: UUID, company: String, role: String, status: ApplicationStatus, canonicalURL: String?, location: String,
        hasDescription: Bool, createdAt: Date
    ) {
        self.id = id
        self.company = company
        self.role = role
        self.status = status
        self.canonicalURL = canonicalURL
        self.location = location
        self.hasDescription = hasDescription
        self.createdAt = createdAt
    }

    /// The job saved in the day before these screenshots that lacks the description they hold. Nil unless exactly one fits.
    static func toComplete(with details: SharedJobDetails, from capture: SharedJobCapture, among jobs: [TrackedJob]) -> TrackedJob? {
        guard capture.screenshotCount != nil, !details.description.isEmpty,
              let key = DiscoveryDedupe.key(companyName: details.company, title: details.role) else { return nil }
        func words(_ place: String) -> Set<String> {
            Set(place.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 2 })
        }
        let place = words(details.location)
        let fitting = jobs.filter { job in
            let age = capture.createdAt.timeIntervalSince(job.createdAt)
            let otherPlace = words(job.location)
            return job.id != capture.id && job.status == .saved && !job.hasDescription && age >= 0 && age <= 24 * 60 * 60
                && DiscoveryDedupe.key(companyName: job.company, title: job.role) == key
                && (place.isEmpty || otherPlace.isEmpty || !place.isDisjoint(with: otherPlace))
        }
        return fitting.count == 1 ? fitting[0] : nil
    }
}

/// The parts of the store the panel uses, copied out so the store can be closed at once.
public struct SharedStoreContents: Sendable {
    public let resumeJSON: String?
    public let resumeRevisionID: UUID?
    public let jobs: [TrackedJob]

    public func job(withSameLinkAs url: String?) -> TrackedJob? {
        guard let link = DiscoveryURLCanonicalizer.canonical(url) else { return nil }
        return jobs.first { $0.canonicalURL == link }
    }

    /// Another application for the same company and role, which may be a different opening.
    public func job(company: String, role: String) -> TrackedJob? {
        guard let key = DiscoveryDedupe.key(companyName: company, title: role) else { return nil }
        return jobs.first { DiscoveryDedupe.key(companyName: $0.company, title: $0.role) == key }
    }
}

public enum SharedStoreReader {
    /// Reads and closes the store without ever writing to it. Nil when it can't be opened as it is, such as after an
    /// update the app hasn't opened since; the panel then only saves.
    @MainActor
    public static func read(storeAt url: URL) -> SharedStoreContents? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // Everything SwiftData opens goes with the pool: iOS ends an extension suspended while it holds a store file.
        return autoreleasepool {
            guard let container = try? SharedContainer.makeReadOnlyModelContainer(at: url) else { return nil }
            let context = ModelContext(container)
            context.autosaveEnabled = false
            guard let resumes = try? context.fetch(FetchDescriptor<ResumeMasterRevision>(predicate: #Predicate { $0.isCurrent })),
                  let applications = try? context.fetch(FetchDescriptor<JobApplication>()) else { return nil }
            let resume = resumes.first
            return SharedStoreContents(
                resumeJSON: resume?.rawJSON,
                resumeRevisionID: resume?.id,
                jobs: applications.map(TrackedJob.init)
            )
        }
    }
}
