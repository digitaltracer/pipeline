import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private func payload(postingID: String = "1", title: String = "iOS Engineer", description: String = "Build apps.") -> DiscoveredPostingPayload {
    DiscoveredPostingPayload(
        provider: .lever,
        boardKey: "lever:acme",
        postingID: postingID,
        url: "https://jobs.lever.co/acme/\(postingID)",
        title: title,
        locationText: "Remote",
        descriptionText: description
    )
}

@MainActor
@Test func discoveryContainerOpensInMemoryAndStoresJobsAndScanState() throws {
    let container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    let context = container.mainContext

    let job = DiscoveredJob(payload: payload(), watchedCompanyID: UUID(), eligibility: .pass, localScore: 72)
    context.insert(job)
    context.insert(DiscoveryBoardScanState(boardKey: "lever:acme", lastAttemptAt: Date()))
    try context.save()

    let jobs = try context.fetch(FetchDescriptor<DiscoveredJob>())
    #expect(jobs.count == 1)
    #expect(jobs.first?.sourceKey == "lever:acme:1")
    #expect(jobs.first?.provider == .lever)
    #expect(jobs.first?.state == .new)
    #expect(jobs.first?.eligibility == .pass)
    #expect(jobs.first?.localScore == 72)
    #expect(jobs.first?.consecutiveMisses == 0)
    #expect(jobs.first?.isOpen == true)
    #expect(try context.fetchCount(FetchDescriptor<DiscoveryBoardScanState>()) == 1)
}

@MainActor
@Test func discoveryContainerUniqueSourceKeyUpsertsOnSave() throws {
    let container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    let context = container.mainContext

    let original = DiscoveredJob(payload: payload(title: "iOS Engineer"))
    original.state = .dismissed
    context.insert(original)
    try context.save()

    context.insert(DiscoveredJob(payload: payload(title: "Senior iOS Engineer")))
    try context.save()

    let key = "lever:acme:1"
    let matches = try context.fetch(FetchDescriptor<DiscoveredJob>(predicate: #Predicate { $0.sourceKey == key }))
    #expect(matches.count == 1)
    // The upsert takes every attribute from the newer insert, including state, so PR 4 must fetch and update instead.
    #expect(matches.first?.title == "Senior iOS Engineer")
    #expect(matches.first?.state == .new)
}

@MainActor
@Test func discoveryContainerFetchThenUpdateKeepsState() throws {
    let container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    let context = container.mainContext

    let original = DiscoveredJob(payload: payload(description: "Build apps."))
    original.state = .dismissed
    context.insert(original)
    try context.save()
    let originalHash = original.contentHash

    let key = "lever:acme:1"
    let existing = try #require(try context.fetch(FetchDescriptor<DiscoveredJob>(predicate: #Predicate { $0.sourceKey == key })).first)
    let updated = payload(description: "Build great apps.")
    existing.descriptionText = updated.descriptionText
    existing.contentHash = DiscoveredJob.makeContentHash(for: updated)
    try context.save()

    let jobs = try context.fetch(FetchDescriptor<DiscoveredJob>())
    #expect(jobs.count == 1)
    #expect(jobs.first?.state == .dismissed)
    #expect(jobs.first?.contentHash != originalHash)
}

@Test func discoveredJobContentHashTracksTitleLocationAndDescription() {
    let base = DiscoveredJob.makeContentHash(for: payload())
    #expect(base == DiscoveredJob.makeContentHash(for: payload()))
    #expect(base != DiscoveredJob.makeContentHash(for: payload(title: "Android Engineer")))
    #expect(base != DiscoveredJob.makeContentHash(for: payload(description: "Other.")))
    #expect(base.count == 64)
}

@Test func discoveryContainerStoreSitsBesideSharedStore() {
    let discoveryURL = DiscoveryContainer.resolvedStoreURL()
    #expect(discoveryURL.lastPathComponent == "Discovery.store")
    #expect(discoveryURL.deletingLastPathComponent() == SharedContainer.resolvedStoreURL().deletingLastPathComponent())
    #expect(discoveryURL != SharedContainer.resolvedStoreURL())
}

@Test func companyProfileJobBoardReferenceRoundTrips() {
    let company = CompanyProfile(name: "Acme")
    #expect(company.jobBoardReference == nil)
    #expect(!company.isWatched)

    let reference = JobBoardReference(provider: .lever, slug: "acme", region: .eu)
    company.jobBoardReference = reference
    company.isWatched = true

    #expect(company.jobBoardReference == reference)
    #expect(company.jobBoardReference?.key == "lever-eu:acme")
    #expect(company.jobBoardProviderRawValue == "lever")
    #expect(company.jobBoardSlug == "acme")
    #expect(company.jobBoardRegionRawValue == "eu")

    company.jobBoardReference = nil
    #expect(company.jobBoardReference == nil)
    #expect(company.jobBoardProviderRawValue == nil)
    #expect(company.jobBoardSlug == nil)
}

@Test func jobApplicationDiscoverySourceKeyDefaultsToNil() {
    let application = JobApplication(companyName: "Acme", role: "iOS Engineer", location: "Remote")
    #expect(application.discoverySourceKey == nil)
}
