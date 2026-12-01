import CryptoKit
import Foundation
import SwiftData

/// Saves gap analyses and study plans into `PrepPlan` and keeps the user's progress across re-checks.
public enum PrepPlanService {
    // MARK: - Create

    @discardableResult
    public static func createPlan(
        from analysis: SkillGapAnalysisDraft,
        companyName: String,
        role: String,
        jobURL: String?,
        jobDescription: String,
        resumeRevisionID: UUID?,
        targetDate: Date?,
        hoursPerWeek: Int,
        application: JobApplication? = nil,
        in context: ModelContext,
        now: Date = Date()
    ) throws -> PrepPlan {
        let plan = PrepPlan(
            companyName: companyName.trimmingCharacters(in: .whitespacesAndNewlines),
            role: role.trimmingCharacters(in: .whitespacesAndNewlines),
            jobURL: jobURL?.trimmingCharacters(in: .whitespacesAndNewlines),
            jobDescription: jobDescription,
            jobDescriptionHash: jobDescriptionHash(jobDescription),
            resumeRevisionID: resumeRevisionID,
            targetDate: targetDate,
            hoursPerWeek: max(1, hoursPerWeek),
            roleSummary: analysis.roleSummary,
            analysisVersion: SkillGapAnalysisService.analysisVersion,
            gapsAnalyzedAt: now,
            createdAt: now
        )
        context.insert(plan)
        plan.application = application

        for (index, draft) in analysis.requirements.enumerated() {
            let requirement = makeRequirement(from: draft, orderIndex: index)
            context.insert(requirement)
            requirement.plan = plan
        }

        try context.save()
        return plan
    }

    // MARK: - Re-check

    /// Applies a fresh gap analysis to an existing plan. Requirements are matched on their text, so the
    /// user's levels, strategies and steps survive. A requirement that vanished is deleted unless it has
    /// completed steps.
    public static func applyRecheck(
        _ analysis: SkillGapAnalysisDraft,
        to plan: PrepPlan,
        resumeRevisionID: UUID?,
        in context: ModelContext,
        now: Date = Date()
    ) throws {
        var existingByKey: [String: PrepRequirement] = [:]
        for requirement in plan.sortedRequirements {
            existingByKey[normalizedKey(requirement.text)] = existingByKey[normalizedKey(requirement.text)] ?? requirement
        }

        var matchedIDs = Set<UUID>()

        for (index, draft) in analysis.requirements.enumerated() {
            if let existing = existingByKey[normalizedKey(draft.text)], !matchedIDs.contains(existing.id) {
                matchedIDs.insert(existing.id)
                existing.category = draft.category
                existing.importance = draft.importance
                existing.matchStatus = draft.status
                existing.jobQuote = draft.jobQuote
                existing.resumeEvidence = draft.resumeEvidence
                existing.evidenceVerified = draft.evidenceVerified
                existing.note = draft.note
                existing.orderIndex = index
                existing.updatedAt = now
            } else {
                let requirement = makeRequirement(from: draft, orderIndex: index)
                context.insert(requirement)
                requirement.plan = plan
            }
        }

        var nextIndex = analysis.requirements.count
        for requirement in plan.sortedRequirements where !matchedIDs.contains(requirement.id) {
            guard existingByKey.values.contains(where: { $0.id == requirement.id }) else { continue }
            if requirement.sortedSteps.contains(where: \.isCompleted) {
                requirement.orderIndex = nextIndex
                nextIndex += 1
            } else {
                context.delete(requirement)
            }
        }

        plan.roleSummary = analysis.roleSummary
        plan.resumeRevisionID = resumeRevisionID
        plan.analysisVersion = SkillGapAnalysisService.analysisVersion
        plan.gapsAnalyzedAt = now
        plan.touch()
        try context.save()
    }

    // MARK: - Plan

    /// Gaps that need study steps from the model. Gaps the user knows or skips are settled without AI.
    public static func planInputs(for plan: PrepPlan) -> [PrepGapInput] {
        plan.gaps
            .filter { $0.userLevel != .knowIt && $0.userLevel != .skip }
            .enumerated()
            .map { index, requirement in
                PrepGapInput(
                    id: index + 1,
                    requirementID: requirement.id,
                    text: requirement.text,
                    category: requirement.category,
                    importance: requirement.importance,
                    matchStatus: requirement.matchStatus,
                    userLevel: requirement.userLevel,
                    note: requirement.note ?? ""
                )
            }
    }

    /// Writes a generated plan into the models. Completed steps are kept; open ones are replaced.
    @discardableResult
    public static func applyPlan(
        _ draft: PrepPlanDraft,
        inputs: [PrepGapInput],
        to plan: PrepPlan,
        in context: ModelContext,
        now: Date = Date()
    ) throws -> PrepScheduleResult {
        let draftsByID = Dictionary(draft.gaps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let inputsByRequirementID = Dictionary(inputs.map { ($0.requirementID, $0) }, uniquingKeysWith: { first, _ in first })

        for requirement in plan.sortedRequirements {
            guard requirement.matchStatus != .covered else {
                requirement.strategy = nil
                removeOpenSteps(of: requirement, in: context)
                continue
            }

            switch requirement.userLevel {
            case .knowIt:
                requirement.strategy = .resumeFix
                removeOpenSteps(of: requirement, in: context)
                continue
            case .skip:
                requirement.strategy = .skip
                removeOpenSteps(of: requirement, in: context)
                continue
            case .unreviewed, .someExposure, .newToMe:
                break
            }

            guard let input = inputsByRequirementID[requirement.id], let gapDraft = draftsByID[input.id] else {
                // The model left this gap out; keep whatever plan it already had.
                if requirement.strategy == nil || requirement.strategy == .resumeFix || requirement.strategy == .skip {
                    requirement.strategy = requirement.userLevel == .someExposure ? .practise : .learn
                }
                continue
            }

            requirement.strategy = gapDraft.strategy
            requirement.targetLevel = gapDraft.targetLevel
            requirement.proofProject = gapDraft.proofProject
            requirement.likelyQuestions = gapDraft.likelyQuestions
            requirement.honestAnswer = gapDraft.honestAnswer
            requirement.updatedAt = now

            removeOpenSteps(of: requirement, in: context)
            let completedCount = requirement.sortedSteps.filter(\.isCompleted).count
            for (offset, stepDraft) in gapDraft.steps.enumerated() {
                let step = PrepStep(
                    title: stepDraft.title,
                    detail: stepDraft.detail,
                    kind: stepDraft.kind,
                    hours: stepDraft.hours,
                    orderIndex: completedCount + offset
                )
                context.insert(step)
                step.requirement = requirement
            }
        }

        plan.planSummary = draft.summary
        plan.planGeneratedAt = plan.planGeneratedAt ?? now
        plan.status = .planReady
        plan.touch()

        let result = reschedule(plan, now: now)
        try context.save()
        return result
    }

    /// Where open steps land given the plan's hours and target date. Changes nothing.
    public static func schedule(for plan: PrepPlan, now: Date = Date()) -> PrepScheduleResult {
        let start = startDate(of: plan)
        return PrepPlanScheduler.schedule(
            requirements: schedulableRequirements(for: plan),
            hoursPerWeek: plan.hoursPerWeek,
            weeks: PrepPlanScheduler.weeks(from: start, to: plan.targetDate),
            startWeek: PrepPlanScheduler.currentWeek(from: start, now: now)
        )
    }

    /// Reassigns open steps to weeks. Does not save.
    @discardableResult
    public static func reschedule(_ plan: PrepPlan, now: Date = Date()) -> PrepScheduleResult {
        let result = schedule(for: plan, now: now)

        for requirement in plan.sortedRequirements {
            for step in requirement.sortedSteps {
                if let week = result.weekByStepID[step.id] {
                    step.weekIndex = week
                }
            }
        }
        return result
    }

    // MARK: - Reads

    public static func readiness(for plan: PrepPlan) -> Int? {
        PrepPlanScheduler.readiness(requirements: schedulableRequirements(for: plan))
    }

    public static func startDate(of plan: PrepPlan) -> Date {
        plan.planGeneratedAt ?? plan.createdAt
    }

    /// True when the resume, or the linked application's description, changed after the gap analysis.
    public static func isStale(_ plan: PrepPlan, currentResumeRevisionID: UUID?) -> Bool {
        if plan.analysisVersion != SkillGapAnalysisService.analysisVersion {
            return true
        }
        if plan.resumeRevisionID != currentResumeRevisionID {
            return true
        }
        if let application = plan.application,
           let linkedHash = jobDescriptionHash(application.jobDescription ?? ""),
           linkedHash != plan.jobDescriptionHash {
            return true
        }
        return false
    }

    public static func jobDescriptionHash(_ description: String) -> String? {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return SHA256.hash(data: Data(trimmed.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Lowercased with punctuation and extra spaces removed, so wording differences in case or dashes still match.
    static func normalizedKey(_ text: String) -> String {
        ResumeEvidenceMatcher.normalize(text)
    }

    // MARK: - Private

    private static func makeRequirement(from draft: SkillGapRequirementDraft, orderIndex: Int) -> PrepRequirement {
        PrepRequirement(
            text: draft.text,
            category: draft.category,
            importance: draft.importance,
            matchStatus: draft.status,
            jobQuote: draft.jobQuote,
            resumeEvidence: draft.resumeEvidence,
            evidenceVerified: draft.evidenceVerified,
            note: draft.note,
            orderIndex: orderIndex
        )
    }

    private static func removeOpenSteps(of requirement: PrepRequirement, in context: ModelContext) {
        for step in requirement.sortedSteps where !step.isCompleted {
            requirement.steps?.removeAll { $0.id == step.id }
            context.delete(step)
        }
    }

    private static func schedulableRequirements(for plan: PrepPlan) -> [PrepSchedulableRequirement] {
        plan.sortedRequirements.compactMap { requirement in
            let steps = requirement.sortedSteps
            guard !steps.isEmpty else { return nil }
            return PrepSchedulableRequirement(
                id: requirement.id,
                importance: requirement.importance,
                orderIndex: requirement.orderIndex,
                steps: steps.map { PrepSchedulableStep(id: $0.id, hours: $0.hours, isCompleted: $0.isCompleted) }
            )
        }
    }
}
