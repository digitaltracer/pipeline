import Foundation
import SwiftData
import PipelineKit

@MainActor
final class JobMatchScoringCoordinator {
    static let shared = JobMatchScoringCoordinator()

    private var processingApplicationIDs: Set<UUID> = []
    private let retries = AIRetryLog()

    private init() {}

    func processEligibleApplications(
        _ applications: [JobApplication],
        modelContext: ModelContext,
        settingsViewModel: SettingsViewModel
    ) async {
        let currentResumeRevision = try? ResumeStoreService.currentMasterRevision(in: modelContext)
        let currentResumeRevisionID = currentResumeRevision?.id
        let preferences = settingsViewModel.jobMatchPreferences

        for application in applications {
            guard isStored(application) else { continue }
            if application.matchAssessment == nil || JobMatchScoringService.isWaitingAfterOutage(application) {
                guard isTimeToTry(application) else { continue }
                await refresh(
                    application: application,
                    modelContext: modelContext,
                    settingsViewModel: settingsViewModel,
                    currentResumeRevision: currentResumeRevision,
                    force: true,
                    isFirstAutomaticScore: true
                )
                continue
            }

            guard let assessment = application.matchAssessment else { continue }
            if await JobMatchScoringService.recomputeLocalScores(
                assessment,
                application: application,
                currentResumeRevisionID: currentResumeRevisionID,
                preferences: preferences
            ) {
                try? modelContext.save()
            }

            guard JobMatchScoringService.shouldAutoRefresh(
                assessment,
                application: application,
                currentResumeRevisionID: currentResumeRevisionID,
                preferences: preferences
            ) else {
                continue
            }

            await refresh(
                application: application,
                modelContext: modelContext,
                settingsViewModel: settingsViewModel,
                currentResumeRevision: currentResumeRevision,
                force: true
            )
        }
    }

    /// The iPhone's automatic pass: new jobs with a description and no score yet. Never re-scores.
    /// Without a resume, model or key it writes nothing, so the Mac or a later pass can still score them.
    func scoreNewApplications(
        _ applications: [JobApplication],
        modelContext: ModelContext,
        settingsViewModel: SettingsViewModel
    ) async {
        let provider = settingsViewModel.selectedAIProvider
        guard let currentResumeRevision = try? ResumeStoreService.currentMasterRevision(in: modelContext),
              !settingsViewModel.preferredModel(for: provider).isEmpty,
              applications.contains(where: { isDueForFirstScore($0) }),
              settingsViewModel.hasAPIKey(for: provider) else { return }

        for application in applications {
            // Checked again for each job, since another device's score may have synced in meanwhile.
            guard isDueForFirstScore(application) else { continue }
            await refresh(
                application: application,
                modelContext: modelContext,
                settingsViewModel: settingsViewModel,
                currentResumeRevision: currentResumeRevision,
                force: true,
                isFirstAutomaticScore: true
            )
            // The next job would meet the same silence.
            if retries[application.id] != nil { break }
        }
    }

    /// Has the app try again when the first pause ends, if it is still open.
    func planNextTry(for applications: [JobApplication]) {
        let waiting = applications.filter { isStored($0) && WaitingJobs.shared.scoring[$0.id] != nil }
        WaitingJobs.shared.tryAgain(.scoring, at: waiting.compactMap { retries[$0.id]?.nextTryAt }.min())
    }

    /// Not while the pause after an outage lasts; shows why the score is missing meanwhile.
    private func isTimeToTry(_ application: JobApplication) -> Bool {
        guard let retry = retries[application.id] else { return true }
        WaitingJobs.shared.scoring[application.id] = retry.isExhausted ? nil : retry.message
        return retry.isDue()
    }

    /// False once the job was deleted, which can happen while a call is out.
    private func isStored(_ application: JobApplication) -> Bool {
        application.modelContext != nil && !application.isDeleted
    }

    private func isDueForFirstScore(_ application: JobApplication) -> Bool {
        isStored(application)
            && WaitingJobs.shared.reading[application.id] == nil
            && JobMatchScoringService.isDueForFirstScore(application)
            && isTimeToTry(application)
    }

    func refreshAllStaleApplications(
        _ applications: [JobApplication],
        modelContext: ModelContext,
        settingsViewModel: SettingsViewModel
    ) async {
        let currentResumeRevision = try? ResumeStoreService.currentMasterRevision(in: modelContext)
        let preferences = settingsViewModel.jobMatchPreferences

        for application in applications {
            guard let assessment = application.matchAssessment else { continue }
            guard JobMatchScoringService.isStale(
                assessment,
                application: application,
                currentResumeRevisionID: currentResumeRevision?.id,
                preferences: preferences
            ) else {
                continue
            }

            await refresh(
                application: application,
                modelContext: modelContext,
                settingsViewModel: settingsViewModel,
                currentResumeRevision: currentResumeRevision,
                force: true
            )
        }
    }

    func refresh(
        application: JobApplication,
        modelContext: ModelContext,
        settingsViewModel: SettingsViewModel,
        currentResumeRevision: ResumeMasterRevision? = nil,
        force: Bool,
        isFirstAutomaticScore: Bool = false
    ) async {
        guard !processingApplicationIDs.contains(application.id) else { return }
        processingApplicationIDs.insert(application.id)
        defer { processingApplicationIDs.remove(application.id) }

        let currentResumeRevision = currentResumeRevision ?? (try? ResumeStoreService.currentMasterRevision(in: modelContext))
        let preferences = settingsViewModel.jobMatchPreferences
        let existingAssessment = application.matchAssessment
        let descriptionHash = JobMatchScoringService.jobDescriptionHash(for: application)

        if !force,
           let existingAssessment,
           existingAssessment.status == .ready,
           !JobMatchScoringService.isStale(
            existingAssessment,
            application: application,
            currentResumeRevisionID: currentResumeRevision?.id,
            preferences: preferences
           ) {
            return
        }

        guard let currentResumeRevision else {
            let draft = JobMatchScoringService.blockedDraft(
                reason: .missingMasterResume,
                application: application,
                preferences: preferences
            )
            try? persist(
                draft: draft,
                application: application,
                assessment: existingAssessment,
                resumeRevisionID: nil,
                modelContext: modelContext
            )
            return
        }

        guard descriptionHash != nil else {
            let draft = JobMatchScoringService.blockedDraft(
                reason: .missingJobDescription,
                application: application,
                preferences: preferences
            )
            try? persist(
                draft: draft,
                application: application,
                assessment: existingAssessment,
                resumeRevisionID: currentResumeRevision.id,
                modelContext: modelContext
            )
            return
        }

        let provider = settingsViewModel.selectedAIProvider
        let model = settingsViewModel.preferredModel(for: provider)
        guard !model.isEmpty else {
            try? persistFailure(
                message: "No AI model configured. Check Settings.",
                application: application,
                assessment: existingAssessment,
                resumeRevisionID: currentResumeRevision.id,
                preferences: preferences,
                modelContext: modelContext
            )
            return
        }

        let requestStartedAt = Date()

        do {
            let draft = try await settingsViewModel.withAPIKeyWaterfall(for: provider) { apiKey in
                try await JobMatchScoringService.score(
                    provider: provider,
                    apiKey: apiKey,
                    model: model,
                    application: application,
                    resumeJSON: currentResumeRevision.rawJSON,
                    preferences: preferences
                )
            }
            // A score that synced in from another device meanwhile is kept.
            if isStored(application), !(isFirstAutomaticScore && application.matchAssessment?.status == .ready) {
                try persist(
                    draft: draft,
                    application: application,
                    assessment: application.matchAssessment,
                    resumeRevisionID: currentResumeRevision.id,
                    modelContext: modelContext
                )
            }
            noteRetry(nil, for: application)
            _ = try? AIUsageLedgerService.record(
                feature: .jobMatchScoring,
                provider: provider,
                model: model,
                usage: draft.usage,
                status: .succeeded,
                applicationID: application.id,
                startedAt: requestStartedAt,
                finishedAt: Date(),
                errorMessage: nil,
                in: modelContext
            )
        } catch let keyError as SettingsViewModel.APIKeyValidationError {
            try? persistFailure(
                message: keyError.localizedDescription,
                application: application,
                assessment: existingAssessment,
                resumeRevisionID: currentResumeRevision.id,
                preferences: preferences,
                modelContext: modelContext
            )
            _ = try? AIUsageLedgerService.record(
                feature: .jobMatchScoring,
                provider: provider,
                model: model,
                usage: nil,
                status: .failed,
                applicationID: application.id,
                startedAt: requestStartedAt,
                finishedAt: Date(),
                errorMessage: keyError.localizedDescription,
                in: modelContext
            )
        } catch let aiError as AIServiceError {
            guard isStored(application) else { return }
            // No answer isn't a failure: the job stays unscored and a later pass tries again.
            let retry = AIRetryState.after(aiError, previous: retries[application.id])
            noteRetry(retry, for: application)
            let isWaiting = isFirstAutomaticScore && retry?.isExhausted == false
            if !isWaiting {
                try? persistFailure(
                    message: retry?.message ?? aiError.localizedDescription,
                    application: application,
                    assessment: existingAssessment,
                    resumeRevisionID: currentResumeRevision.id,
                    preferences: preferences,
                    modelContext: modelContext
                )
            }
            // Outages cost nothing and can repeat many times; only a timeout may have been charged.
            guard retry == nil || aiError.isTimeout || !isWaiting else { return }
            _ = try? AIUsageLedgerService.record(
                feature: .jobMatchScoring,
                provider: provider,
                model: model,
                usage: nil,
                status: .failed,
                applicationID: application.id,
                startedAt: requestStartedAt,
                finishedAt: Date(),
                errorMessage: aiError.localizedDescription,
                in: modelContext
            )
        } catch {
            guard isStored(application) else { return }
            try? persistFailure(
                message: error.localizedDescription,
                application: application,
                assessment: existingAssessment,
                resumeRevisionID: currentResumeRevision.id,
                preferences: preferences,
                modelContext: modelContext
            )
            _ = try? AIUsageLedgerService.record(
                feature: .jobMatchScoring,
                provider: provider,
                model: model,
                usage: nil,
                status: .failed,
                applicationID: application.id,
                startedAt: requestStartedAt,
                finishedAt: Date(),
                errorMessage: error.localizedDescription,
                in: modelContext
            )
        }
    }

    private func noteRetry(_ retry: AIRetryState?, for application: JobApplication) {
        if retry != nil || retries[application.id] != nil { retries[application.id] = retry }
        WaitingJobs.shared.scoring[application.id] = retry?.isExhausted == false ? retry?.message : nil
    }

    private func persist(
        draft: JobMatchAssessmentDraft,
        application: JobApplication,
        assessment: JobMatchAssessment?,
        resumeRevisionID: UUID?,
        modelContext: ModelContext
    ) throws {
        let target = assessment ?? JobMatchAssessment()
        if assessment == nil {
            modelContext.insert(target)
            application.assignMatchAssessment(target)
            target.application = application
        }

        switch draft.status {
        case .ready:
            target.applyReadyState(
                overallScore: draft.overallScore,
                skillsScore: draft.skillsScore,
                experienceScore: draft.experienceScore,
                salaryScore: draft.salaryScore,
                locationScore: draft.locationScore,
                matchedSkills: draft.matchedSkills,
                missingSkills: draft.missingSkills,
                summary: draft.summary,
                gapAnalysis: draft.gapAnalysis,
                resumeRevisionID: resumeRevisionID,
                jobDescriptionHash: draft.jobDescriptionHash,
                preferencesFingerprint: draft.preferencesFingerprint,
                scoringVersion: draft.scoringVersion,
                scoredAt: draft.scoredAt,
                lastErrorMessage: nil
            )
        case .blocked:
            target.applyBlockedState(
                reason: draft.blockedReason ?? .missingPreferences,
                resumeRevisionID: resumeRevisionID,
                jobDescriptionHash: draft.jobDescriptionHash,
                preferencesFingerprint: draft.preferencesFingerprint,
                scoringVersion: draft.scoringVersion,
                message: draft.lastErrorMessage
            )
        case .failed:
            target.applyFailedState(
                resumeRevisionID: resumeRevisionID,
                jobDescriptionHash: draft.jobDescriptionHash,
                preferencesFingerprint: draft.preferencesFingerprint,
                scoringVersion: draft.scoringVersion,
                errorMessage: draft.lastErrorMessage ?? "Unknown job match scoring failure."
            )
        }

        try modelContext.save()
    }

    private func persistFailure(
        message: String,
        application: JobApplication,
        assessment: JobMatchAssessment?,
        resumeRevisionID: UUID?,
        preferences: JobMatchPreferences,
        modelContext: ModelContext
    ) throws {
        let target = assessment ?? JobMatchAssessment()
        if assessment == nil {
            modelContext.insert(target)
            application.assignMatchAssessment(target)
            target.application = application
        }

        target.applyFailedState(
            resumeRevisionID: resumeRevisionID,
            jobDescriptionHash: JobMatchScoringService.jobDescriptionHash(for: application),
            preferencesFingerprint: preferences.fingerprint,
            scoringVersion: JobMatchScoringService.scoringVersion,
            errorMessage: message
        )

        try modelContext.save()
    }
}
