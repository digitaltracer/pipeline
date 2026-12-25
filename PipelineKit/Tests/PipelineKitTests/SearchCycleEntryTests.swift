import Foundation
import SwiftData
import Testing
@testable import PipelineKit

/// Every way a job gets saved joins the active search cycle, as one added by hand does.
@MainActor
struct SearchCycleEntryTests {
    enum Entry: String, CaseIterable { case discover, assistantImport, chrome, safari }

    private func save(_ entry: Entry, in context: ModelContext) throws {
        switch entry {
        case .discover:
            let job = DiscoveredJob(payload: DiscoveredPostingPayload(
                provider: nil, origin: .search, sourceName: "Remotive", boardKey: "search:remotive", postingID: "1",
                url: "https://example.com/jobs/1", title: "Engineer", companyName: "Acme", locationText: "Remote",
                descriptionText: "Go services", postedAt: nil
            ))
            guard case .created = try DiscoverySaveService.save(job, companyID: nil, in: context) else {
                Issue.record("not created")
                return
            }
        case .assistantImport:
            let json = #"{"pipelineImport": 1, "source": {"kind": "web", "ref": "r"}, "items": [{"type": "application", "company": "Acme", "role": "Engineer"}]}"#
            let plan = try PipelineImportService.plan(PipelineImportDecoder.decode(text: json), in: context)
            #expect(PipelineImportService.apply(plan, origin: .assistant, in: context).applied.count == 1)
        case .chrome, .safari:
            // Both extensions' hosts call this with a context of their own.
            _ = try BrowserCaptureSaveService.save(
                company: "Acme", title: "Engineer", url: "https://example.com/jobs/1", location: "", description: "",
                contact: nil, platform: "", saveForLater: entry == .safari, postedAt: nil, applicationDeadline: nil, in: context
            )
        }
    }

    private func cycles(_ context: ModelContext) throws -> [JobSearchCycle] { try context.fetch(FetchDescriptor<JobSearchCycle>()) }

    private func expectLaunchChangesNothing(_ context: ModelContext) throws {
        let before = try cycles(context).map { "\($0.id)\($0.isActive)" }.sorted()
        #expect(try JobSearchCycleMigrationService.backfillImportedCycleIfNeeded(in: context) == nil)
        #expect(try cycles(context).map { "\($0.id)\($0.isActive)" }.sorted() == before)
    }

    @Test(arguments: Entry.allCases)
    func joinsTheActiveCycle(_ entry: Entry) throws {
        let context = ModelContext(try SharedContainer.makeInMemoryModelContainer())
        let active = JobSearchCycle(name: "Winter search", isActive: true)
        context.insert(JobSearchCycle(name: "Last year", startDate: Date(timeIntervalSince1970: 1_700_000_000), endDate: Date(timeIntervalSince1970: 1_710_000_000)))
        context.insert(active)
        try context.save()

        try save(entry, in: context)
        let saved = try #require(try context.fetch(FetchDescriptor<JobApplication>()).first)
        #expect(saved.cycle?.id == active.id)
        #expect(try cycles(context).count == 2)
        try expectLaunchChangesNothing(context)
    }

    @Test(arguments: Entry.allCases)
    func startsACycleWhenThereIsNone(_ entry: Entry) throws {
        let context = ModelContext(try SharedContainer.makeInMemoryModelContainer())
        try save(entry, in: context)
        #expect(try cycles(context).map(\.name) == ["Current Search"])
        #expect(try context.fetch(FetchDescriptor<JobApplication>()).first?.cycle?.isActive == true)
        try expectLaunchChangesNothing(context)
    }

    /// The extensions save from another process: a container of their own on the store the app has open.
    @Test(arguments: [true, false])
    func anExtensionsSaveIsSeenByTheOpenApp(_ hasActiveCycle: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cycle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Pipeline.store")
        let app = ModelContext(try SharedContainer.makeModelContainer(at: url))
        if hasActiveCycle { app.insert(JobSearchCycle(name: "Winter search", isActive: true)) }
        try app.save()
        #expect(try cycles(app).count == (hasActiveCycle ? 1 : 0))

        let host = ModelContext(try SharedContainer.makeModelContainer(at: url))
        try save(.chrome, in: host)

        // The app's next save by hand joins the same cycle instead of starting another.
        let joined = try JobSearchCycleMigrationService.ensureActiveCycle(in: app)
        #expect(joined.name == (hasActiveCycle ? "Winter search" : "Current Search"))
        #expect(try cycles(app).count == 1)
        #expect(try app.fetch(FetchDescriptor<JobApplication>()).first?.cycle?.id == joined.id)
        try expectLaunchChangesNothing(app)
    }

    // MARK: The launch step

    @Test func launchPutsJobsWithoutACycleInTheActiveOne() throws {
        let context = ModelContext(try SharedContainer.makeInMemoryModelContainer())
        let active = JobSearchCycle(name: "Winter search", isActive: true)
        context.insert(active)
        let stray = JobApplication(companyName: "Acme", role: "Engineer", location: "")
        context.insert(stray)
        try context.save()
        #expect(try JobSearchCycleMigrationService.backfillImportedCycleIfNeeded(in: context)?.id == active.id)
        #expect(stray.cycle?.id == active.id)
        #expect(try cycles(context).count == 1)
        try expectLaunchChangesNothing(context)
    }

    @Test func launchStillStartsAnImportedCycleWhenNoneIsActive() throws {
        let context = ModelContext(try SharedContainer.makeInMemoryModelContainer())
        let ended = JobSearchCycle(name: "Last year", endDate: Date())
        context.insert(ended)
        context.insert(JobApplication(companyName: "Acme", role: "Engineer", location: ""))
        try context.save()
        #expect(try JobSearchCycleMigrationService.backfillImportedCycleIfNeeded(in: context)?.name == "Imported Search")
        #expect(try cycles(context).filter(\.isActive).count == 1)
        #expect(!ended.isActive)
    }

    @Test func launchLeavesTwoActiveCyclesAsTheyAre() throws {
        let context = ModelContext(try SharedContainer.makeInMemoryModelContainer())
        for (name, start) in [("Winter search", 1_790_000_000.0), ("Imported Search", 1_780_000_000.0)] {
            let cycle = JobSearchCycle(name: name, startDate: Date(timeIntervalSince1970: start), isActive: true)
            context.insert(cycle)
            let job = JobApplication(companyName: name, role: "Engineer", location: "")
            context.insert(job)
            job.assignCycle(cycle)
        }
        try context.save()
        try expectLaunchChangesNothing(context)
        #expect(try JobSearchCycleMigrationService.activeCycle(in: context)?.name == "Winter search")
        #expect(try context.fetch(FetchDescriptor<JobApplication>()).allSatisfy { $0.cycle?.name == $0.companyName })
    }
}
