import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private func withTestDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let suiteName = "PendingDiscoveryHintServiceTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    try body(defaults)
}

private func hint(_ id: String, source: String = "linkedin", title: String? = "iOS Engineer") -> PendingDiscoveryHint {
    let url = switch source {
    case "naukri": "https://www.naukri.com/job-listings-ios-developer-acme-bengaluru-\(id)"
    case "indeed": "https://in.indeed.com/viewjob?jk=\(id)"
    default: "https://www.linkedin.com/jobs/view/\(id)/"
    }
    return PendingDiscoveryHint(source: source, postingID: id, url: url, title: title, company: "Acme", location: "Bengaluru")
}

// MARK: - Queue

@Test func pendingDiscoveryHintEnqueueDedupesBySourceKey() throws {
    try withTestDefaults { defaults in
        try PendingDiscoveryHintService.enqueue([hint("1"), hint("2"), hint("1", title: "Later duplicate")], in: defaults)
        #expect(PendingDiscoveryHintService.loadAll(in: defaults).map(\.sourceKey) == ["alert:linkedin:2", "alert:linkedin:1"])
        #expect(PendingDiscoveryHintService.loadAll(in: defaults).last?.title == "Later duplicate")

        let queued = try PendingDiscoveryHintService.enqueue([hint("2", title: "Updated"), hint("9", source: "naukri")], in: defaults)
        let all = PendingDiscoveryHintService.loadAll(in: defaults)
        #expect(queued == 3)
        #expect(all.map(\.sourceKey) == ["alert:linkedin:1", "alert:linkedin:2", "alert:naukri:9"])
        #expect(all.first { $0.postingID == "2" }?.title == "Updated")
    }
}

@Test func pendingDiscoveryHintEnqueueRefusesPastCapAndKeepsExisting() throws {
    try withTestDefaults { defaults in
        let full = (0..<PendingDiscoveryHintService.maxHintCount).map { hint(String($0)) }
        try PendingDiscoveryHintService.enqueue(full, in: defaults)
        let before = PendingDiscoveryHintService.loadAll(in: defaults)

        #expect(throws: PendingDiscoveryHintError.tooManyHints(limit: PendingDiscoveryHintService.maxHintCount)) {
            try PendingDiscoveryHintService.enqueue([hint("new")], in: defaults)
        }
        #expect(PendingDiscoveryHintService.loadAll(in: defaults) == before)

        // Re-sending already queued jobs replaces them without growing the queue.
        try PendingDiscoveryHintService.enqueue([hint("0", title: "Refreshed")], in: defaults)
        #expect(PendingDiscoveryHintService.loadAll(in: defaults).count == PendingDiscoveryHintService.maxHintCount)
    }
}

@Test func pendingDiscoveryHintRemoveKeepsHintsQueuedMeanwhile() throws {
    try withTestDefaults { defaults in
        try PendingDiscoveryHintService.enqueue([hint("1"), hint("2")], in: defaults)
        let drained = PendingDiscoveryHintService.loadAll(in: defaults)
        try PendingDiscoveryHintService.enqueue([hint("3")], in: defaults)

        PendingDiscoveryHintService.remove(sourceKeys: Set(drained.map(\.sourceKey)), in: defaults)

        #expect(PendingDiscoveryHintService.loadAll(in: defaults).map(\.postingID) == ["3"])
    }
}

@Test func pendingDiscoveryHintDecodesLegacyJSONWithOnlyRequiredFields() throws {
    let legacyJSON = #"[{"source": "indeed", "postingID": "a1b2c3d4e5f60718", "url": "https://www.indeed.com/viewjob?jk=a1b2c3d4e5f60718"}]"#

    let hints = try JSONDecoder().decode([PendingDiscoveryHint].self, from: Data(legacyJSON.utf8))

    #expect(hints.count == 1)
    #expect(hints[0].sourceKey == "alert:indeed:a1b2c3d4e5f60718")
    #expect(hints[0].title == nil)
    #expect(hints[0].company == nil)
    #expect(hints[0].receivedAt == nil)
}

// MARK: - Extension messages

@Test func pendingDiscoveryHintAcceptsOnlyValidExtensionJobs() {
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let valid: [String: Any] = ["source": "LinkedIn", "postingID": "4011223344", "url": "https://www.linkedin.com/jobs/view/4011223344/", "title": " iOS Engineer ", "company": "Acme", "location": ""]
    let parsed = PendingDiscoveryHint(dictionary: valid, receivedAt: now)
    #expect(parsed?.source == "linkedin")
    #expect(parsed?.title == "iOS Engineer")
    #expect(parsed?.location == nil)
    #expect(parsed?.receivedAt == now)

    let invalid: [[String: Any]] = [
        ["source": "monster", "postingID": "1", "url": "https://www.monster.com/job/1"],
        ["source": "linkedin", "postingID": "", "url": "https://www.linkedin.com/jobs/view/1/"],
        ["source": "linkedin", "postingID": "1 OR 1", "url": "https://www.linkedin.com/jobs/view/1/"],
        ["source": "linkedin", "postingID": "1", "url": "https://evil.example.com/jobs/view/1/"],
        ["source": "linkedin", "postingID": "1", "url": "javascript:alert(1)"],
        ["source": "naukri", "postingID": "1", "url": "https://notnaukri.com/job-listings-x-1"]
    ]
    for dictionary in invalid {
        #expect(PendingDiscoveryHint(dictionary: dictionary, receivedAt: now) == nil)
    }
}

@Test func pendingDiscoveryHintImportResponseReportsCountsAndErrors() throws {
    try withTestDefaults { defaults in
        let message: [String: Any] = ["command": "alert-import", "jobs": [
            ["source": "naukri", "postingID": "250926001234", "url": "https://www.naukri.com/job-listings-ios-developer-acme-bengaluru-250926001234", "title": "iOS Developer"],
            ["source": "naukri", "postingID": "x", "url": "https://elsewhere.com/x"]
        ]]

        let response = PendingDiscoveryHintService.importResponse(for: message, in: defaults)
        #expect(response["success"] as? Bool == true)
        #expect(response["imported"] as? Int == 1)
        #expect(response["skipped"] as? Int == 1)
        #expect(response["queued"] as? Int == 1)

        let empty = PendingDiscoveryHintService.importResponse(for: ["jobs": []], in: defaults)
        #expect(empty["success"] as? Bool == false)
        #expect(empty["error"] as? String == PendingDiscoveryHintError.noJobs.localizedDescription)

        try PendingDiscoveryHintService.enqueue((0..<PendingDiscoveryHintService.maxHintCount - 1).map { hint(String($0)) }, in: defaults)
        let full = PendingDiscoveryHintService.importResponse(for: ["jobs": [
            ["source": "linkedin", "postingID": "900", "url": "https://www.linkedin.com/jobs/view/900/"]
        ]], in: defaults)
        #expect(full["success"] as? Bool == false)
        #expect((full["error"] as? String)?.contains("500 alert jobs waiting") == true)
    }
}

// MARK: - Conversion and discovery

@Test func pendingDiscoveryHintBecomesAlertPostingWithoutInventedDescription() {
    let payload = hint("4011223344").discoveryPayload

    #expect(payload.origin == .alert)
    #expect(payload.provider == nil)
    #expect(payload.boardKey == "alert:linkedin")
    #expect(payload.sourceKey == "alert:linkedin:4011223344")
    #expect(payload.sourceName == "LinkedIn alert")
    #expect(payload.title == "iOS Engineer")
    #expect(payload.companyName == "Acme")
    #expect(payload.locationText == "Bengaluru")
    #expect(payload.descriptionText.isEmpty)
    #expect(payload.descriptionIsSnippet)
    #expect(payload.postedAt == nil)
}

@MainActor
@Test func discoveryRunImportsAlertHintsAndRepeatDrainsDontDuplicate() async throws {
    let container = try DiscoveryContainer.makeModelContainer(inMemory: true)
    let context = container.mainContext
    let clients = JobBoardClients(http: JobBoardHTTPClient(transport: { _ in throw JobBoardFetchError.invalidResponse }))
    let profile = DiscoverySearchProfile(targetTitles: ["iOS Engineer"])
    var now = Date(timeIntervalSince1970: 1_790_000_000)

    func drain(_ hints: [PendingDiscoveryHint]) async -> DiscoveryRunSummary {
        await DiscoveryService.run(
            boards: [],
            profile: profile,
            preferences: JobMatchPreferences(),
            savedSourceKeys: [],
            discoveryContext: context,
            now: now,
            clients: clients,
            alertPostings: hints.map(\.discoveryPayload)
        )
    }

    let first = await drain([hint("1"), hint("2", title: "Product Designer"), hint("1")])
    #expect(first.newCount == 1)
    #expect(first.saveErrorMessage == nil)
    let jobs = try context.fetch(FetchDescriptor<DiscoveredJob>(sortBy: [SortDescriptor(\.sourceKey)]))
    #expect(jobs.map(\.sourceKey) == ["alert:linkedin:1", "alert:linkedin:2"])
    #expect(jobs.allSatisfy { $0.origin == .alert && $0.sourceName == "LinkedIn alert" })
    #expect(jobs[0].state == .new)
    #expect(jobs[1].state == .filtered)
    let firstSeenAt = jobs[0].firstSeenAt

    now = now.addingTimeInterval(86_400)
    let repeatDrain = await drain([hint("1", title: "iOS Engineer II")])
    let again = try context.fetch(FetchDescriptor<DiscoveredJob>(sortBy: [SortDescriptor(\.sourceKey)]))
    #expect(repeatDrain.newCount == 0)
    #expect(again.count == 2)
    #expect(again[0].title == "iOS Engineer II")
    #expect(again[0].firstSeenAt == firstSeenAt)

    // Alerts close 21 days after first seen, and a re-sent alert doesn't reopen them.
    now = firstSeenAt.addingTimeInterval(22 * 86_400)
    _ = await drain([hint("1")])
    #expect(try context.fetch(FetchDescriptor<DiscoveredJob>()).first { $0.postingID == "1" }?.isOpen == false)
}
