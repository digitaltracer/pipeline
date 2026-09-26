import Foundation
import Testing
@testable import PipelineKit

private func makeProposal(
    masterRevisionID: UUID = UUID(),
    jobDescriptionHash: String? = "hash",
    patches: [ResumePatch]? = nil
) -> PendingTailoringProposal {
    PendingTailoringProposal(
        result: ResumeTailoringResult(
            patches: patches ?? [
                ResumePatch(
                    path: "/summary",
                    operation: .replace,
                    beforeValue: .string("Old"),
                    afterValue: .string("New"),
                    reason: "Tailor"
                )
            ],
            sectionGaps: ["Leadership"],
            usage: AIUsageMetrics(promptTokens: 10, completionTokens: 5, totalTokens: 15)
        ),
        safetyRejectionReasons: ["Patch would change the candidate's name."],
        sourceMasterRevisionID: masterRevisionID,
        jobDescriptionHash: jobDescriptionHash,
        createdAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
}

@Test func pendingTailoringProposalRoundTripsThroughJSON() throws {
    let proposal = makeProposal()
    let decoded = try PendingTailoringProposal.decode(fromJSON: proposal.encodedJSON())

    #expect(decoded == proposal)
    #expect(decoded.result.sectionGaps == ["Leadership"])
    #expect(decoded.safetyRejectionReasons.count == 1)
}

@Test func pendingTailoringProposalIsStaleWhenMasterRevisionChanges() {
    let masterRevisionID = UUID()
    let proposal = makeProposal(masterRevisionID: masterRevisionID)

    #expect(proposal.isFresh(currentMasterRevisionID: masterRevisionID, currentDescriptionHash: "hash"))
    #expect(!proposal.isFresh(currentMasterRevisionID: UUID(), currentDescriptionHash: "hash"))
    #expect(!proposal.isFresh(currentMasterRevisionID: nil, currentDescriptionHash: "hash"))
}

@Test func pendingTailoringProposalIsStaleWhenJobDescriptionChanges() {
    let masterRevisionID = UUID()
    let proposal = makeProposal(masterRevisionID: masterRevisionID)

    #expect(!proposal.isFresh(currentMasterRevisionID: masterRevisionID, currentDescriptionHash: "other"))
    #expect(!proposal.isFresh(currentMasterRevisionID: masterRevisionID, currentDescriptionHash: nil))
}

@Test func pendingTailoringProposalRejectsOversizedPayload() {
    let longBullet = String(repeating: "x", count: 1_000)
    let patches = (0..<100).map { index in
        ResumePatch(
            path: "/experience/0/responsibilities/\(index)",
            operation: .replace,
            afterValue: .string(longBullet),
            reason: "Tailor"
        )
    }
    let proposal = makeProposal(patches: patches)
    let application = JobApplication(companyName: "Acme", role: "Engineer", location: "Remote")

    #expect(throws: PendingTailoringProposalError.self) {
        try proposal.encodedJSON()
    }
    #expect(throws: PendingTailoringProposalError.self) {
        try application.setPendingTailoringProposal(proposal)
    }
    #expect(application.pendingTailoringProposalJSON == nil)
}

@Test func preparationStatusReportsResumeReviewPendingForFreshProposal() throws {
    let masterRevisionID = UUID()
    let application = JobApplication(
        companyName: "Acme",
        role: "Engineer",
        location: "Remote",
        jobDescription: "Build distributed systems."
    )
    let proposal = makeProposal(
        masterRevisionID: masterRevisionID,
        jobDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application)
    )
    try application.setPendingTailoringProposal(proposal)

    let status = SavedApplicationPreparationService.status(
        for: application,
        currentMasterRevisionID: masterRevisionID
    )
    #expect(status.resumeReviewPending)
    #expect(!status.hasTailoredResume)
    #expect(!status.isReadyToApply)
    #expect(status.missingPreparationTitles.first == "Review tailored resume")

    let staleStatus = SavedApplicationPreparationService.status(
        for: application,
        currentMasterRevisionID: UUID()
    )
    #expect(!staleStatus.resumeReviewPending)
    #expect(staleStatus.missingPreparationTitles.first == "Tailored resume")
}
