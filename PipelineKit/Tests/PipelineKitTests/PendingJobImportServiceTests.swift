import Foundation
import SwiftData
import Testing
@testable import PipelineKit

private func withTestDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let suiteName = "PendingJobImportServiceTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    try body(defaults)
}

private func page(_ index: Int, description: String = "") -> JobCapturedPage {
    JobCapturedPage(url: "https://jobs.example.com/\(index)", title: "Role \(index)", description: description)
}

@Test func pendingJobImportEnqueueRefusesPastCountLimitAndKeepsExisting() throws {
    try withTestDefaults { defaults in
        for index in 0..<PendingJobImportService.maxImportCount {
            _ = try PendingJobImportService.enqueue(page(index), in: defaults)
        }
        let before = PendingJobImportService.loadAll(in: defaults)
        #expect(before.count == PendingJobImportService.maxImportCount)

        #expect(throws: PendingJobImportError.tooManyCaptures(limit: PendingJobImportService.maxImportCount)) {
            try PendingJobImportService.enqueue(page(999), in: defaults)
        }
        #expect(PendingJobImportService.loadAll(in: defaults) == before)

        _ = try PendingJobImportService.enqueue(page(0, description: "Updated"), in: defaults)
        #expect(PendingJobImportService.loadAll(in: defaults).count == PendingJobImportService.maxImportCount)
    }
}

@Test func pendingJobImportEnqueueRefusesPastByteLimitAndKeepsExisting() throws {
    try withTestDefaults { defaults in
        let existing = try PendingJobImportService.enqueue(page(1), in: defaults)
        let oversized = page(2, description: String(repeating: "x", count: PendingJobImportService.maxTotalEncodedBytes))

        #expect(throws: PendingJobImportError.capturesTooLarge) {
            try PendingJobImportService.enqueue(oversized, in: defaults)
        }
        #expect(PendingJobImportService.loadAll(in: defaults) == [existing])
    }
}

@Test func pendingJobImportSameURLReplacementKeepsIDAndSaveProgress() throws {
    try withTestDefaults { defaults in
        let first = try PendingJobImportService.enqueue(page(1), in: defaults)
        _ = try PendingJobImportService.enqueue(page(2), in: defaults)

        let applicationID = UUID()
        let attachmentID = UUID()
        try PendingJobImportService.update(id: first.id, in: defaults) { item in
            item.savedApplicationID = applicationID
            item.savedAttachmentIDs = [attachmentID]
            item.autoPresented = true
        }

        let replacement = try PendingJobImportService.enqueue(page(1, description: "Recaptured"), in: defaults)
        let all = PendingJobImportService.loadAll(in: defaults)

        #expect(all.count == 2)
        #expect(replacement.id == first.id)
        #expect(replacement.capturedPage.description == "Recaptured")
        #expect(replacement.savedApplicationID == applicationID)
        #expect(replacement.savedAttachmentIDs == [attachmentID])
        #expect(replacement.autoPresented == nil)
    }
}

@Test func pendingJobImportUpdateAndClaimPreserveOtherImports() throws {
    try withTestDefaults { defaults in
        let first = try PendingJobImportService.enqueue(page(1), in: defaults)
        let second = try PendingJobImportService.enqueue(page(2), in: defaults)

        let claimed = PendingJobImportService.claimUnpresented(in: defaults)
        #expect(Set(claimed.map(\.id)) == [first.id, second.id])
        #expect(PendingJobImportService.claimUnpresented(in: defaults).isEmpty)

        let third = try PendingJobImportService.enqueue(page(3), in: defaults)
        #expect(PendingJobImportService.claimUnpresented(in: defaults).map(\.id) == [third.id])

        let attachmentID = UUID()
        try PendingJobImportService.update(id: second.id, in: defaults) { $0.savedAttachmentIDs = [attachmentID] }
        let all = PendingJobImportService.loadAll(in: defaults)
        #expect(all.count == 3)
        #expect(all.first { $0.id == second.id }?.savedAttachmentIDs == [attachmentID])
        #expect(all.first { $0.id == first.id }?.savedAttachmentIDs == nil)
        #expect(try PendingJobImportService.update(id: UUID(), in: defaults) { $0.autoPresented = true } == nil)
    }
}

@Test func pendingJobImportDecodesLegacyJSONWithoutSaveProgress() throws {
    let legacyJSON = """
    [{
      "id": "6F1C2E9A-3B7D-4C1E-9A2B-1D3E5F7A9B0C",
      "createdAt": 700000000,
      "capturedPage": {
        "url": "https://jobs.example.com/legacy",
        "title": "Legacy Role",
        "company": "Acme",
        "location": "Remote",
        "description": "Build things",
        "rawText": "Build things",
        "platform": "greenhouse",
        "attachments": []
      }
    }]
    """

    let imports = try JSONDecoder().decode([PendingJobImport].self, from: Data(legacyJSON.utf8))
    #expect(imports.count == 1)
    #expect(imports[0].capturedPage.title == "Legacy Role")
    #expect(imports[0].savedApplicationID == nil)
    #expect(imports[0].savedAttachmentIDs == nil)
    #expect(imports[0].autoPresented == nil)
    #expect(imports[0].capturedPage.postedAt == nil)
    #expect(imports[0].capturedPage.applicationDeadline == nil)
}

@Test func jobCapturedPageDecodesLegacyJSONAndRoundTripsDates() throws {
    let legacyJSON = """
    {"url":"https://jobs.example.com/1","title":"Role","company":"Acme","location":"Remote",
     "description":"Build things","rawText":"Build things","platform":"lever","attachments":[]}
    """
    let legacy = try JSONDecoder().decode(JobCapturedPage.self, from: Data(legacyJSON.utf8))
    #expect(legacy.description == "Build things")
    #expect(legacy.postedAt == nil)
    #expect(legacy.applicationDeadline == nil)

    let dated = JobCapturedPage(
        url: "https://jobs.example.com/2",
        postedAt: Date(timeIntervalSince1970: 1_780_000_000),
        applicationDeadline: Date(timeIntervalSince1970: 1_790_000_000)
    )
    let decoded = try JSONDecoder().decode(JobCapturedPage.self, from: JSONEncoder().encode(dated))
    #expect(decoded == dated)
}

@MainActor
@Test func browserCapturedAttachmentSaveReturnsUnreadableAttachmentsAsSkipped() throws {
    let container = try ModelContainer(
        for: JobApplication.self, ApplicationAttachment.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let context = ModelContext(container)
    let application = JobApplication(companyName: "Acme", role: "Engineer", location: "Remote")
    context.insert(application)

    var savedIDs: [UUID] = []
    let skipped = try BrowserCapturedAttachmentService.save(
        [JobCapturedAttachment(filename: "broken.pdf", base64Data: "not base64!")],
        for: application,
        in: context
    ) { savedIDs.append($0.id) }

    #expect(skipped.count == 1)
    #expect(savedIDs.isEmpty)
    #expect(application.attachments?.isEmpty ?? true)
}
