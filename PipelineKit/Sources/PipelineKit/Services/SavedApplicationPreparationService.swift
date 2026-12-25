import Foundation

public struct SavedApplicationPreparationStatus: Equatable, Sendable {
    public let hasTailoredResume: Bool
    public let hasCoverLetter: Bool
    public let hasCompanyResearch: Bool
    public let resumeReviewPending: Bool

    public init(
        hasTailoredResume: Bool,
        hasCoverLetter: Bool,
        hasCompanyResearch: Bool,
        resumeReviewPending: Bool = false
    ) {
        self.hasTailoredResume = hasTailoredResume
        self.hasCoverLetter = hasCoverLetter
        self.hasCompanyResearch = hasCompanyResearch
        self.resumeReviewPending = resumeReviewPending
    }

    public var isReadyToApply: Bool {
        hasTailoredResume && hasCoverLetter && hasCompanyResearch
    }

    public var missingPreparationTitles: [String] {
        var titles: [String] = []
        if !hasTailoredResume {
            titles.append(resumeReviewPending ? "Review tailored resume" : "Tailored resume")
        }
        if !hasCoverLetter {
            titles.append("Cover letter")
        }
        if !hasCompanyResearch {
            titles.append("Company research")
        }
        return titles
    }
}

public enum SavedApplicationPreparationService {
    /// Pass the current master revision ID to detect a pending resume review; nil never reports one.
    public static func status(
        for application: JobApplication,
        currentMasterRevisionID: UUID? = nil
    ) -> SavedApplicationPreparationStatus {
        let hasTailoredResume = !application.sortedResumeSnapshots.isEmpty
        let resumeReviewPending = !hasTailoredResume
            && application.pendingTailoringProposal?.isFresh(
                currentMasterRevisionID: currentMasterRevisionID,
                currentDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application)
            ) == true

        return SavedApplicationPreparationStatus(
            hasTailoredResume: hasTailoredResume,
            hasCoverLetter: application.coverLetterDraft?.hasContent == true,
            hasCompanyResearch: application.company?.sortedResearchSnapshots.contains(where: { $0.runStatus != .failed }) == true,
            resumeReviewPending: resumeReviewPending
        )
    }
}
