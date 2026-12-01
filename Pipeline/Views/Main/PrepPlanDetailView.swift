import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// One prep plan: readiness and the schedule, this week's steps, the gaps to review, then the plan for each gap.
struct PrepPlanDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]

    @Bindable var plan: PrepPlan
    let settingsViewModel: SettingsViewModel
    /// Back to the plan list; nil when the plan is shown in a sheet.
    var onBack: (() -> Void)?
    var onDelete: (() -> Void)?

    @State private var viewModel: PrepPlanViewModel?
    @State private var showCovered = false
    @State private var expandedRequirementIDs: Set<UUID> = []
    @State private var skillToAdd: PrepRequirement?

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    private var isStale: Bool { PrepPlanService.isStale(plan, currentResumeRevisionID: currentResumeRevision?.id) }
    private var isBusy: Bool { viewModel?.isBusy == true }
    private var gaps: [PrepRequirement] { plan.gaps }
    private var coveredRequirements: [PrepRequirement] { plan.sortedRequirements.filter { $0.matchStatus == .covered } }

    private var studiedGaps: [PrepRequirement] {
        gaps.filter { requirement in
            guard let strategy = requirement.strategy else { return false }
            return strategy == .learn || strategy == .practise || strategy == .reframe
        }
    }

    private var resumeFixes: [PrepRequirement] { gaps.filter { $0.strategy == .resumeFix } }
    private var startDate: Date { PrepPlanService.startDate(of: plan) }
    private var totalWeeks: Int { PrepPlanScheduler.weeks(from: startDate, to: plan.targetDate) }
    private var currentWeek: Int { PrepPlanScheduler.currentWeek(from: startDate) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.dense(24, mac: 22)) {
                header
                if plan.status == .planReady {
                    PrepReadiness(plan: plan)
                }
                scheduleCard
                if isStale {
                    staleLine
                }
                if let error = viewModel?.error {
                    ApplicationStateLine(text: error, tone: .failure)
                }
                if plan.status == .planReady {
                    thisWeek
                }
                gapsSection
                if plan.status == .planReady {
                    if !studiedGaps.isEmpty { planByGap }
                    if !resumeFixes.isEmpty { resumeFixesSection }
                }
                if !coveredRequirements.isEmpty { coveredSection }
            }
            .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 28))
            .padding(.top, DS.dense(DS.Spacing.sm, mac: 24))
            .padding(.bottom, DS.Spacing.lg)
            .frame(maxWidth: DS.dense(CGFloat.infinity, mac: 760), alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.dense(DS.Colors.ground, mac: DS.Colors.surface).ignoresSafeArea())
        .onAppear {
            if viewModel == nil {
                viewModel = PrepPlanViewModel(settingsViewModel: settingsViewModel, modelContext: modelContext)
            }
        }
        .sheet(item: $skillToAdd) { requirement in
            if let revision = currentResumeRevision {
                SkillAdditionSheet(resumeJSON: revision.rawJSON, settingsViewModel: settingsViewModel, prefilledSkill: requirement.text) { _, _ in }
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                if let onBack {
                    IconButton(icon: .back, label: "All prep plans", action: onBack)
                }
                Spacer()
                moreMenu
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Prep plan").typography(.caption).foregroundStyle(DS.Colors.ink3)
                Text(plan.displayTitle)
                    .font(.system(size: DS.dense(30, mac: 24), weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(DS.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                if let summary = nonEmpty(plan.roleSummary) {
                    Text(summary).typography(.body).foregroundStyle(DS.Colors.ink2).padding(.top, 4)
                }
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            if let urlString = plan.jobURL, let url = URL(string: urlString), !urlString.isEmpty {
                Link(destination: url) { Label { Text("Open the posting") } icon: { AppIcon.openExternal.image() } }
            }
            Button { Task { await viewModel?.recheckGaps(for: plan) } } label: {
                Label { Text("Re-check gaps") } icon: { AppIcon.refresh.image() }
            }
            .disabled(isBusy)
            if let onDelete {
                Divider()
                Button(role: .destructive, action: onDelete) { Label { Text("Delete plan") } icon: { AppIcon.delete.image() } }
            }
        } label: {
            Icon(.more, size: DS.dense(22, mac: 17))
                .foregroundStyle(DS.Colors.ink)
                .frame(width: DS.dense(44, mac: 30), height: DS.dense(44, mac: 30))
                #if os(iOS)
                .background(DS.Colors.glass, in: Circle())
                .overlay(Circle().stroke(DS.Colors.line, lineWidth: 1))
                #endif
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions")
    }

    private var scheduleCard: some View {
        VStack(spacing: 0) {
            SettingsRow {
                SettingsLabel(title: "Target date")
                DatePicker("Target date", selection: Binding(
                    get: { plan.targetDate ?? Calendar.current.date(byAdding: .day, value: 28, to: startDate) ?? Date() },
                    set: { plan.targetDate = $0; scheduleChanged() }
                ), displayedComponents: .date)
                .labelsHidden()
                .tint(DS.Colors.ink)
            }
            Hairline()
            SettingsRow {
                SettingsLabel(title: "Hours a week")
                SettingsStepper(value: Binding(
                    get: { plan.hoursPerWeek },
                    set: { plan.hoursPerWeek = $0; scheduleChanged() }
                ), range: 1...40, label: "Hours a week")
            }
        }
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    private var staleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.ms) {
            ApplicationStateLine(text: "Your resume or the posting changed after these gaps were checked.", tone: .warning)
            Button(viewModel?.isAnalyzing == true ? "Checking…" : "Re-check gaps") {
                Task { await viewModel?.recheckGaps(for: plan) }
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .disabled(isBusy)
        }
    }

    // MARK: - This week

    private var thisWeek: some View {
        let dueSteps = studiedGaps.flatMap { requirement in
            requirement.sortedSteps.filter { !$0.isCompleted && $0.weekIndex <= currentWeek }
        }
        let doneThisWeek = studiedGaps.flatMap { requirement in
            requirement.sortedSteps.filter { $0.isCompleted && $0.weekIndex == currentWeek }
        }
        let shown = doneThisWeek + dueSteps
        return VStack(alignment: .leading, spacing: 4) {
            PrepHeading(title: "This week", detail: "Week \(min(currentWeek + 1, totalWeeks)) of \(totalWeeks) · \(PrepFormat.hours(shown.reduce(0) { $0 + $1.hours }))")
            if shown.isEmpty {
                Text("Nothing left for this week.").typography(.body).foregroundStyle(DS.Colors.ink2).padding(.top, 6)
            } else {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, step in
                    if index > 0 { Hairline() }
                    PrepStepRow(step: step, context: nil, showsWeek: false) { toggle(step) }
                }
            }
        }
    }

    // MARK: - Gaps

    private var gapsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            PrepHeading(title: "Gaps", detail: "Set your real level for each")
            if gaps.isEmpty {
                Text("Your resume covers every requirement in this posting.").typography(.body).foregroundStyle(DS.Colors.ink2).padding(.top, 6)
            } else {
                ForEach(Array(gaps.enumerated()), id: \.element.id) { index, requirement in
                    if index > 0 { Hairline() }
                    PrepGapRow(requirement: requirement) { save() }
                }
                Hairline()
                let unreviewed = gaps.filter { $0.userLevel == .unreviewed }.count
                HStack(alignment: .center, spacing: DS.Spacing.ms) {
                    Text(unreviewed > 0 ? "\(unreviewed) not reviewed. They are planned as new to you." : "A resume is an incomplete record of what you know.")
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        Task { await viewModel?.generatePlan(for: plan) }
                    } label: {
                        HStack(spacing: 8) {
                            if viewModel?.isGenerating == true { ProgressView().controlSize(.small) }
                            Text(viewModel?.isGenerating == true ? "Building plan…" : (plan.status == .planReady ? "Regenerate plan" : "Generate plan"))
                        }
                    }
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .disabled(isBusy)
                }
                .padding(.top, 12)
            }
        }
    }

    // MARK: - Plan by gap, resume fixes, covered

    private var planByGap: some View {
        VStack(alignment: .leading, spacing: 4) {
            PrepHeading(title: "Plan by gap", detail: "Done steps stay when you regenerate")
            ForEach(Array(studiedGaps.enumerated()), id: \.element.id) { index, requirement in
                if index > 0 { Hairline() }
                PrepGapPlan(requirement: requirement, isExpanded: expansionBinding(for: requirement.id)) { toggle($0) }
            }
        }
    }

    private var resumeFixesSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            PrepHeading(title: "Resume fixes", detail: "Missing from your resume, not from you")
            ForEach(Array(resumeFixes.enumerated()), id: \.element.id) { index, requirement in
                if index > 0 { Hairline() }
                HStack(spacing: DS.Spacing.ms) {
                    Text(requirement.text).typography(.body).foregroundStyle(DS.Colors.ink).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Add to resume") { skillToAdd = requirement }
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                        .disabled(currentResumeRevision == nil)
                }
                .frame(minHeight: 48)
            }
        }
    }

    private var coveredSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(DS.Motion.ease(0.25)) { showCovered.toggle() } } label: {
                HStack {
                    Text("Covered by your resume").typography(.headline).foregroundStyle(DS.Colors.ink)
                    Spacer()
                    Text("\(coveredRequirements.count)").typography(.footnote).monospacedDigit().foregroundStyle(DS.Colors.ink2)
                    Icon(.expand, size: 14).rotationEffect(.degrees(showCovered ? 180 : 0)).foregroundStyle(DS.Colors.ink3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showCovered {
                ForEach(coveredRequirements) { requirement in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(requirement.text).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        if let evidence = nonEmpty(requirement.resumeEvidence) {
                            Text("Resume: \u{201C}\(evidence)\u{201D}").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Helpers

    private func toggle(_ step: PrepStep) {
        step.setCompleted(!step.isCompleted)
        plan.touch()
        save()
    }

    private func expansionBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { expandedRequirementIDs.contains(id) },
            set: { isExpanded in
                if isExpanded { expandedRequirementIDs.insert(id) } else { expandedRequirementIDs.remove(id) }
            }
        )
    }

    private func scheduleChanged() {
        PrepPlanService.reschedule(plan)
        plan.touch()
        save()
    }

    private func save() {
        try? modelContext.save()
    }

    private func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}

enum PrepFormat {
    static func hours(_ hours: Double) -> String {
        let rounded = (hours * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        return "\(text) h"
    }
}

/// The readiness figure, hours left against hours available, and what will not fit.
private struct PrepReadiness: View {
    let plan: PrepPlan

    var body: some View {
        let schedule = PrepPlanService.schedule(for: plan)
        let overflow = plan.sortedRequirements.filter { schedule.overflowRequirementIDs.contains($0.id) }
        let missingHours = max(0, schedule.remainingHours - schedule.capacityHours)
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            HStack(alignment: .lastTextBaseline) {
                if let readiness = PrepPlanService.readiness(for: plan) {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text("\(readiness)%")
                            .font(.system(size: DS.dense(76, mac: 56), weight: .bold))
                            .tracking(-2)
                            .monospacedDigit()
                            .foregroundStyle(DS.Colors.ink)
                        Text("ready").typography(.headline).foregroundStyle(DS.Colors.ink)
                    }
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: DS.Spacing.sm)
                VStack(alignment: .trailing, spacing: 2) {
                    figure(PrepFormat.hours(schedule.remainingHours), "of study left")
                    if let target = plan.targetDate {
                        figure(PrepFormat.hours(schedule.capacityHours), "before \(target.formatted(.dateTime.day().month(.abbreviated)))")
                    } else {
                        figure(PrepFormat.hours(schedule.capacityHours), "available")
                    }
                }
            }
            StudyBar(planned: schedule.remainingHours - missingHours, overflow: missingHours)
            if !overflow.isEmpty {
                (Text("\(PrepFormat.hours(missingHours).replacingOccurrences(of: " h", with: " hours")) will not fit. ").fontWeight(.semibold).foregroundColor(DS.Colors.warning)
                 + Text("\(overflow.map(\.text).joined(separator: ", ")) \(overflow.count == 1 ? "is" : "are") left out at \(plan.hoursPerWeek) hours a week. Raise the hours, move the date, or set a nice-to-have to Skip and regenerate.").foregroundColor(DS.Colors.ink2))
                    .typography(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let summary = plan.planSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                Text(summary).typography(.body).foregroundStyle(DS.Colors.ink2)
            }
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        (Text(value).fontWeight(.semibold).foregroundColor(DS.Colors.ink) + Text(" \(label)").foregroundColor(DS.Colors.ink2))
            .typography(.footnote)
            .monospacedDigit()
    }
}

/// Planned hours in ink and what will not fit in amber.
private struct StudyBar: View {
    let planned: Double
    let overflow: Double

    var body: some View {
        GeometryReader { proxy in
            let total = max(planned + overflow, 0.0001)
            let gap: CGFloat = overflow > 0 ? 6 : 0
            let plannedWidth = (proxy.size.width - gap) * planned / total
            HStack(spacing: gap) {
                Capsule().fill(DS.Colors.ink).frame(width: max(0, plannedWidth))
                if overflow > 0 { Capsule().fill(DS.Stage.interview.fill) }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

private struct PrepHeading: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: DS.Spacing.sm)
            Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).multilineTextAlignment(.trailing)
        }
        .padding(.bottom, 4)
    }
}

/// A step with its round check; the title strikes through once done.
private struct PrepStepRow: View {
    let step: PrepStep
    let context: String?
    var showsWeek = true
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .center, spacing: DS.Spacing.ms) {
                CheckCircle(isOn: step.isCompleted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .typography(.headline)
                        .drawnStrike(step.isCompleted)
                        .foregroundStyle(step.isCompleted ? DS.Colors.ink3 : DS.Colors.ink)
                        .multilineTextAlignment(.leading)
                    if let detail = step.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty, !step.isCompleted {
                        Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).multilineTextAlignment(.leading)
                    }
                    Text(meta).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(step.isCompleted ? .isSelected : [])
    }

    private var meta: String {
        var parts = [step.kind.displayName, PrepFormat.hours(step.hours)]
        if showsWeek { parts.append("Week \(step.weekIndex + 1)") }
        if let context { parts.append(context) }
        return parts.joined(separator: " · ")
    }
}

/// One gap: what it is, how well the resume covers it, and the user's own level.
private struct PrepGapRow: View {
    @Bindable var requirement: PrepRequirement
    let onChange: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: DS.Spacing.ms) {
            VStack(alignment: .leading, spacing: 3) {
                Text(requirement.text).typography(.headline).foregroundStyle(DS.Colors.ink)
                Text("\(requirement.importance.displayName) · \(coverage)").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                if let note = requirement.note, !note.isEmpty {
                    Text(note).typography(.caption).foregroundStyle(DS.Colors.ink3)
                }
                if let evidence = requirement.resumeEvidence, !evidence.isEmpty {
                    Text("Resume: \u{201C}\(evidence)\u{201D}").typography(.caption).foregroundStyle(DS.Colors.ink3)
                }
                if requirement.matchStatus != .missing, !requirement.evidenceVerified {
                    ApplicationStateLine(text: "The evidence wasn't found in your resume, so this is marked partly covered.", tone: .warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ChipMenu(title: requirement.userLevel.displayName, accessibilityLabel: "Your level for \(requirement.text): \(requirement.userLevel.displayName)") {
                Picker("Your level", selection: $requirement.userLevel) {
                    ForEach(PrepUserLevel.allCases) { level in Text(level.displayName).tag(level) }
                }
            }
        }
        .padding(.vertical, 12)
        .onChange(of: requirement.userLevel) { _, _ in onChange() }
    }

    private var coverage: String {
        switch requirement.matchStatus {
        case .missing: "missing from your resume"
        case .partial: "partly covered"
        case .covered: "covered"
        }
    }
}

/// A studied gap that opens to its steps, proof project and likely questions.
private struct PrepGapPlan: View {
    let requirement: PrepRequirement
    @Binding var isExpanded: Bool
    let toggle: (PrepStep) -> Void

    var body: some View {
        let steps = requirement.sortedSteps
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(DS.Motion.ease(0.25)) { isExpanded.toggle() } } label: {
                HStack(spacing: DS.Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(requirement.text).typography(.headline).foregroundStyle(DS.Colors.ink).multilineTextAlignment(.leading)
                        if let strategy = requirement.strategy {
                            Text(strategy.displayName).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !steps.isEmpty {
                        Text("\(steps.filter(\.isCompleted).count) of \(steps.count)").typography(.footnote).monospacedDigit().foregroundStyle(DS.Colors.ink2)
                    }
                    Icon(.expand, size: 14).rotationEffect(.degrees(isExpanded ? 180 : 0)).foregroundStyle(DS.Colors.ink3)
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded {
                if let target = nonEmpty(requirement.targetLevel) { labeled("Target", target) }
                ForEach(steps) { step in PrepStepRow(step: step, context: nil) { toggle(step) } }
                if let proof = nonEmpty(requirement.proofProject) { labeled("Proof project", proof) }
                if !requirement.likelyQuestions.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Likely questions").typography(.caption).foregroundStyle(DS.Colors.ink3)
                        ForEach(requirement.likelyQuestions, id: \.self) { question in
                            Text("• \(question)").typography(.body).foregroundStyle(DS.Colors.ink)
                        }
                    }
                }
                if let honest = nonEmpty(requirement.honestAnswer) { labeled("If asked before you close the gap", honest) }
            }
        }
        .padding(.bottom, isExpanded ? 12 : 0)
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).typography(.caption).foregroundStyle(DS.Colors.ink3)
            Text(value).typography(.body).foregroundStyle(DS.Colors.ink).textSelection(.enabled)
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
