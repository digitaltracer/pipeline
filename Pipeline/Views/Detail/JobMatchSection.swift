import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

struct JobMatchSection: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]

    let application: JobApplication
    let settingsViewModel: SettingsViewModel
    var onAddMissingSkill: ((String) -> Void)?
    var onOpenPrepPlan: (() -> Void)?

    @State private var isRefreshing = false

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    private var matchPreferences: JobMatchPreferences {
        settingsViewModel.jobMatchPreferences
    }

    private var assessment: JobMatchAssessment? {
        application.matchAssessment
    }

    private var isStale: Bool {
        guard let assessment else { return false }
        return JobMatchScoringService.isStale(
            assessment,
            application: application,
            currentResumeRevisionID: currentResumeRevision?.id,
            preferences: matchPreferences
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ApplicationSectionHeader(title: "Job match") {
                HStack(spacing: 10) {
                    if let scoredAt = assessment?.scoredAt {
                        Text(timestampText(for: scoredAt))
                            .typography(.caption)
                            .foregroundStyle(DS.Colors.ink3)
                    }
                    Button {
                        Task { await refreshScore() }
                    } label: {
                        HStack(spacing: 6) {
                            if isRefreshing { ProgressView().controlSize(.mini) } else { Icon(.refresh, size: 14) }
                            Text(isRefreshing ? "Scoring…" : (isStale ? "Refresh score" : "Re-score"))
                        }
                    }
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .disabled(isRefreshing)
                    .interactiveHandCursor()
                }
            }
            if let assessment, assessment.status == .ready, let score = assessment.overallScore {
                HStack(spacing: DS.Spacing.ml) {
                    MatchRing(score: score, size: .large)
                    VStack(spacing: 9) {
                        bar("Skills", assessment.skillsScore)
                        bar("Experience", assessment.experienceScore)
                        bar("Salary", assessment.salaryScore)
                        bar("Location", assessment.locationScore)
                    }
                }
            }
            statusContent
            prepPlanButton
        }
    }

    /// A prep plan needs the job description, not a match score.
    @ViewBuilder
    private var prepPlanButton: some View {
        let hasPlan = !(application.prepPlans ?? []).isEmpty
        if let onOpenPrepPlan, hasPlan || normalized(application.jobDescription) != nil {
            Button {
                onOpenPrepPlan()
            } label: {
                HStack(spacing: 8) {
                    Icon(.prep, size: 16)
                    Text(hasPlan ? "Open prep plan" : "Build prep plan")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.quiet)
            .interactiveHandCursor()
        }
    }

    private func bar(_ title: String, _ value: Int?) -> some View {
        HStack(spacing: 10) {
            Text(title).typography(.caption).foregroundStyle(DS.Colors.ink3).frame(width: 70, alignment: .leading)
            ProgressBar(value: Double(value ?? 0) / 100)
            Text(value.map(String.init) ?? "—")
                .typography(.caption)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
                .frame(width: 28, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var statusContent: some View {
        if let assessment {
            switch assessment.status {
            case .ready:
                ForEach([assessment.summary, assessment.gapAnalysis].compactMap(normalized), id: \.self) { text in
                    Text(text)
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ApplicationChipGroup(title: "\(assessment.matchedSkills.count) you have", values: assessment.matchedSkills, kind: .have)
                ApplicationChipGroup(
                    title: "\(assessment.missingSkills.count) missing from your resume",
                    values: assessment.missingSkills,
                    kind: .missing,
                    onTap: onAddMissingSkill,
                    note: onAddMissingSkill == nil ? nil : DS.dense("Tap one to add where you've used it.", mac: "Click one to add where you've used it.")
                )
                if isStale {
                    ApplicationStateLine(text: "This score is out of date because the resume, preferences or job description changed.")
                }
            case .blocked:
                ApplicationStateLine(
                    text: assessment.blockedReason?.message ?? "This application is missing the inputs required to score the match.",
                    tone: .warning
                )
            case .failed:
                ApplicationStateLine(text: assessment.lastErrorMessage ?? "Job match scoring failed.", tone: .failure)
            }
        } else {
            ApplicationStateLine(text: WaitingJobs.shared.scoring[application.id].map {
                $0 + " Pipeline keeps trying while it is open, and scores this job as soon as it can."
            } ?? "No match score has been generated yet.")
        }
    }

    private func normalized(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func timestampText(for date: Date) -> String {
        if isStale {
            return "Out of date · scored " + date.formatted(.dateTime.day().month(.abbreviated))
        }
        return "Scored " + date.formatted(.dateTime.day().month(.abbreviated))
    }

    @MainActor
    private func refreshScore() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await JobMatchScoringCoordinator.shared.refresh(
            application: application,
            modelContext: modelContext,
            settingsViewModel: settingsViewModel,
            force: true
        )
    }
}
