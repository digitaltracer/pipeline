import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// One page: the skill, the job that proves it, and where it is saved.
struct SkillAdditionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var viewModel: SkillAdditionViewModel
    @State private var showExistingBullets = false

    let onComplete: ([ResumePatch], SkillAdditionScope) -> Void

    init(
        resumeJSON: String,
        application: JobApplication? = nil,
        settingsViewModel: SettingsViewModel,
        prefilledSkill: String = "",
        missingSkills: [String] = [],
        onComplete: @escaping ([ResumePatch], SkillAdditionScope) -> Void
    ) {
        _viewModel = State(initialValue: SkillAdditionViewModel(
            resumeJSON: resumeJSON,
            application: application,
            settingsViewModel: settingsViewModel,
            prefilledSkill: prefilledSkill,
            missingSkills: missingSkills
        ))
        self.onComplete = onComplete
    }

    var body: some View {
        FormPage {
            skillCard
            experienceCard
            saveCard
            if let error = viewModel.applyError {
                ApplicationStateLine(text: error, tone: .failure)
            }
        }
        .sheetFrame(
            "Add skill evidence",
            detail: "Add a skill and the resume line that backs it up.",
            note: summary,
            action: SheetAction(
                title: viewModel.isApplying ? "Adding" : "Add skill",
                isEnabled: viewModel.isComplete,
                isBusy: viewModel.isApplying,
                run: completeFlow
            )
        )
        #if os(macOS)
        .frame(minWidth: 600, idealWidth: 640, minHeight: 620, idealHeight: 720)
        #endif
        .onAppear { viewModel.setModelContext(modelContext) }
    }

    // MARK: - Skill

    private var skillCard: some View {
        FormCard {
            FormField(label: "Skill", prompt: "Kubernetes, React, project management", text: $viewModel.skillName)
            if !viewModel.missingSkills.isEmpty {
                Hairline()
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    Text(viewModel.application.map { "Missing for \($0.companyName)" } ?? "Missing for this job")
                        .typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    WrappingHStack(spacing: DS.Spacing.sm) {
                        ForEach(viewModel.missingSkills.prefix(8), id: \.self) { skill in
                            Chip(title: skill, isOn: viewModel.trimmedSkillName == skill) { viewModel.skillName = skill }
                        }
                    }
                }
                .padding(.vertical, 6)
                .formRowFrame()
            }
            if let existing = viewModel.existingCategoryForSkill {
                Hairline()
                ApplicationStateLine(text: "This skill is already under “\(existing)”.", tone: .warning).formRowFrame()
            }
        }
    }

    // MARK: - Where it was used

    @ViewBuilder
    private var experienceCard: some View {
        if viewModel.hasExperienceEntries {
            FormCard("Where you used it") {
                ForEach(Array(viewModel.schema.experience.enumerated()), id: \.offset) { index, entry in
                    if index > 0 { Hairline() }
                    experienceRow(entry, index: index)
                    if viewModel.selectedExperienceIndex == index { bulletEditor(for: entry) }
                }
            }
        } else {
            ApplicationStateLine(text: "Your resume has no jobs listed. Add at least one in the resume editor first.", tone: .warning)
        }
    }

    private func experienceRow(_ entry: ResumeSchema.ExperienceEntry, index: Int) -> some View {
        let isOn = viewModel.selectedExperienceIndex == index
        return Button {
            withAnimation(DS.Motion.standard(0.3, reduceMotion: reduceMotion)) {
                viewModel.selectedExperienceIndex = index
                showExistingBullets = false
            }
        } label: {
            HStack(spacing: DS.Spacing.ms) {
                CheckCircle(isOn: isOn)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    Text([entry.company, entry.dates, entry.location].filter { !$0.isEmpty }.joined(separator: " · "))
                        .typography(.caption).foregroundStyle(DS.Colors.ink3)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .formRowFrame()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func bulletEditor(for entry: ResumeSchema.ExperienceEntry) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack {
                Text("New bullet for this job").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                Spacer(minLength: DS.Spacing.sm)
                Button {
                    Task { await viewModel.draftBulletWithAI() }
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isDraftingBullet {
                            ProgressView().controlSize(.mini)
                        } else {
                            Icon(.ai, size: 14)
                        }
                        Text("Draft with AI")
                    }
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
                .fixedSize()
                .disabled(viewModel.isDraftingBullet || !viewModel.hasSkill)
            }
            TextField(
                "",
                text: $viewModel.bulletText,
                prompt: Text(verbatim: "What did you do with \(viewModel.trimmedSkillName.isEmpty ? "it" : viewModel.trimmedSkillName) in this job?")
                    .foregroundColor(DS.Colors.ink3),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .typography(.body)
            .foregroundStyle(DS.Colors.ink)
            .lineLimit(3...6)
            .padding(DS.Spacing.ms)
            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
            .accessibilityLabel("New bullet for this job")
            HStack {
                if !entry.responsibilities.isEmpty {
                    Button { showExistingBullets.toggle() } label: {
                        HStack(spacing: 4) {
                            Icon(.forward, size: 10).rotationEffect(.degrees(showExistingBullets ? 90 : 0))
                            Text("\(entry.responsibilities.count) bullet\(entry.responsibilities.count == 1 ? "" : "s") already here")
                        }
                        .typography(.caption).foregroundStyle(DS.Colors.ink2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: DS.Spacing.sm)
                Text("\(viewModel.bulletWordCount) of 50 words")
                    .typography(.caption).monospacedDigit()
                    .foregroundStyle(viewModel.isBulletOverLimit ? DS.Colors.destructive : DS.Colors.ink3)
            }
            if showExistingBullets {
                ForEach(entry.responsibilities.prefix(6), id: \.self) { bullet in
                    Text("• \(bullet)").typography(.caption).foregroundStyle(DS.Colors.ink2)
                }
            }
            if let error = viewModel.draftError {
                ApplicationStateLine(text: error, tone: .failure)
            }
        }
        .padding(.leading, FormMetrics.rowInset + 36)
        .padding(.trailing, FormMetrics.rowInset)
        .padding(.bottom, DS.Spacing.ms)
    }

    // MARK: - Where it is saved

    private var saveCard: some View {
        FormCard("Save to") {
            FormMenu(
                label: "Category",
                selection: $viewModel.selectedCategory,
                options: viewModel.skillCategories.map { ($0, $0) } + [("__new__", "New category")]
            )
            if viewModel.selectedCategory == "__new__" {
                Hairline()
                FormField(label: "New category", prompt: "Such as Cloud", text: $viewModel.newCategoryName, kind: .name)
            }
            if viewModel.isJobScoped {
                Hairline()
                FormMenu(
                    label: "Applies to",
                    selection: $viewModel.scope,
                    options: [(.jobOnly, "This application"), (.master, "Master resume")]
                )
            }
        }
    }

    /// What the button will do, once there is enough to say.
    private var summary: String? {
        guard viewModel.isComplete, let experience = viewModel.selectedExperience else { return nil }
        let place = viewModel.scope == .master ? "your master resume" : "the \(viewModel.application?.companyName ?? "tailored") resume only"
        return "Adds \(viewModel.trimmedSkillName) to \(viewModel.resolvedCategory) and one bullet to \(experience.title), on \(place)."
    }

    // MARK: - Completion

    private func completeFlow() {
        viewModel.isApplying = true
        viewModel.applyError = nil

        do {
            if viewModel.scope == .master {
                try viewModel.applyToMaster()
                dismiss()
                onComplete([], .master)
            } else {
                let result = try viewModel.buildPatches()
                dismiss()
                onComplete(result.patches, .jobOnly)
            }
        } catch {
            viewModel.applyError = error.localizedDescription
            viewModel.isApplying = false
        }
    }
}
