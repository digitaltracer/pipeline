import Foundation
import SwiftData
import PipelineKit

/// Runs the two AI calls behind a prep plan and records their usage.
@Observable
final class PrepPlanViewModel {
    var isAnalyzing = false
    var isGenerating = false
    var error: String?

    private let settingsViewModel: SettingsViewModel
    private let modelContext: ModelContext

    init(settingsViewModel: SettingsViewModel, modelContext: ModelContext) {
        self.settingsViewModel = settingsViewModel
        self.modelContext = modelContext
    }

    var isBusy: Bool { isAnalyzing || isGenerating }

    var currentResumeRevision: ResumeMasterRevision? {
        try? ResumeStoreService.currentMasterRevision(in: modelContext)
    }

    /// Analyzes gaps for a posting and saves a new plan. Returns nil and sets `error` on failure.
    @MainActor
    func createPlan(
        companyName: String,
        role: String,
        jobURL: String?,
        jobDescription: String,
        targetDate: Date?,
        hoursPerWeek: Int,
        application: JobApplication?
    ) async -> PrepPlan? {
        guard let revision = requireResume() else { return nil }

        isAnalyzing = true
        defer { isAnalyzing = false }

        let analysis = await runAI(feature: .skillGapAnalysis, applicationID: application?.id, usage: \.usage) { provider, apiKey, model in
            try await SkillGapAnalysisService.analyze(
                provider: provider,
                apiKey: apiKey,
                model: model,
                role: role,
                company: companyName,
                jobDescription: jobDescription,
                resumeJSON: revision.rawJSON
            )
        }
        guard let analysis else { return nil }

        do {
            return try PrepPlanService.createPlan(
                from: analysis,
                companyName: companyName,
                role: role,
                jobURL: jobURL,
                jobDescription: jobDescription,
                resumeRevisionID: revision.id,
                targetDate: targetDate,
                hoursPerWeek: hoursPerWeek,
                application: application,
                in: modelContext
            )
        } catch {
            self.error = "Could not save the prep plan: \(error.localizedDescription)"
            return nil
        }
    }

    /// Reruns the gap analysis against the current resume, keeping the user's levels and progress.
    @MainActor
    func recheckGaps(for plan: PrepPlan) async {
        guard let revision = requireResume() else { return }

        isAnalyzing = true
        defer { isAnalyzing = false }

        // A linked application may have a newer description than the plan's copy.
        let linkedDescription = plan.application?.jobDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let jobDescription = linkedDescription.isEmpty ? plan.jobDescription : linkedDescription
        let knownRequirements = plan.sortedRequirements.map(\.text)

        let analysis = await runAI(feature: .skillGapAnalysis, applicationID: plan.application?.id, usage: \.usage) { provider, apiKey, model in
            try await SkillGapAnalysisService.analyze(
                provider: provider,
                apiKey: apiKey,
                model: model,
                role: plan.role,
                company: plan.companyName,
                jobDescription: jobDescription,
                resumeJSON: revision.rawJSON,
                knownRequirements: knownRequirements
            )
        }
        guard let analysis else { return }

        do {
            plan.jobDescription = jobDescription
            plan.jobDescriptionHash = PrepPlanService.jobDescriptionHash(jobDescription)
            try PrepPlanService.applyRecheck(analysis, to: plan, resumeRevisionID: revision.id, in: modelContext)
        } catch {
            self.error = "Could not save the updated gaps: \(error.localizedDescription)"
        }
    }

    /// Builds or rebuilds the study plan from the reviewed gaps.
    @MainActor
    func generatePlan(for plan: PrepPlan) async {
        isGenerating = true
        defer { isGenerating = false }
        error = nil

        let inputs = PrepPlanService.planInputs(for: plan)
        let draft: PrepPlanDraft?

        if inputs.isEmpty {
            draft = PrepPlanDraft(summary: "", gaps: [])
        } else {
            let weeks = PrepPlanScheduler.weeks(from: PrepPlanService.startDate(of: plan), to: plan.targetDate)
            let growthAreas = latestGrowthAreas()
            draft = await runAI(feature: .prepPlan, applicationID: plan.application?.id, usage: \.usage) { provider, apiKey, model in
                try await PrepPlanGenerationService.generate(
                    provider: provider,
                    apiKey: apiKey,
                    model: model,
                    role: plan.role,
                    company: plan.companyName,
                    gaps: inputs,
                    weeks: weeks,
                    hoursPerWeek: plan.hoursPerWeek,
                    growthAreas: growthAreas
                )
            }
        }
        guard let draft else { return }

        do {
            try PrepPlanService.applyPlan(draft, inputs: inputs, to: plan, in: modelContext)
        } catch {
            self.error = "Could not save the plan: \(error.localizedDescription)"
        }
    }

    // MARK: - Private

    @MainActor
    private func requireResume() -> ResumeMasterRevision? {
        error = nil
        guard let revision = currentResumeRevision,
              !revision.rawJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = "Add your master resume in the Resume workspace first. Gaps are measured against it."
            return nil
        }
        return revision
    }

    private func latestGrowthAreas() -> [String] {
        var descriptor = FetchDescriptor<InterviewLearningSnapshot>(
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let snapshot = try? modelContext.fetch(descriptor).first else { return [] }
        return (snapshot.growthAreas + snapshot.recommendedFocusAreas).uniquedPreservingOrder()
    }

    /// Resolves provider, model and keys, runs `operation` and records the outcome in the cost center.
    @MainActor
    private func runAI<T>(
        feature: AIUsageFeature,
        applicationID: UUID?,
        usage: KeyPath<T, AIUsageMetrics?>,
        operation: (AIProvider, String, String) async throws -> T
    ) async -> T? {
        var (provider, model) = settingsViewModel.aiModel(for: feature)

        guard !model.isEmpty else {
            error = "No AI model configured. Please check Settings."
            return nil
        }
        guard settingsViewModel.hasAI(for: feature) else {
            error = "API key not configured for \(provider.rawValue). Please check Settings."
            return nil
        }

        let startedAt = Date()
        do {
            let result = try await settingsViewModel.withAI(for: feature) { route in
                (provider, model) = (route.provider, route.model)
                return try await operation(route.provider, route.apiKey, route.model)
            }
            record(feature, provider, model, result[keyPath: usage], .succeeded, applicationID, startedAt, nil)
            return result
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            self.error = message
            record(feature, provider, model, nil, .failed, applicationID, startedAt, message)
            return nil
        }
    }

    private func record(
        _ feature: AIUsageFeature,
        _ provider: AIProvider,
        _ model: String,
        _ usage: AIUsageMetrics?,
        _ status: AIUsageRequestStatus,
        _ applicationID: UUID?,
        _ startedAt: Date,
        _ errorMessage: String?
    ) {
        _ = try? AIUsageLedgerService.record(
            feature: feature,
            provider: provider,
            model: model,
            usage: usage,
            status: status,
            applicationID: applicationID,
            startedAt: startedAt,
            errorMessage: errorMessage,
            in: modelContext
        )
    }
}
