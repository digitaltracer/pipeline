import SwiftUI
import SwiftData
import PipelineKit

struct AddApplicationView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel = AddEditApplicationViewModel()
    @State private var aiViewModel: AIParsingViewModel
    @State private var readFields: Set<NewApplicationField> = []
    @State private var saveErrorMessage: String?
    @State private var rejectionPromptActivity: ApplicationActivity?
    @State private var dismissAfterRejectionPrompt = false
    @State private var showingCaptureDismissChoice = false
    @State private var saveResultAwaitingSkipNotice: AddEditApplicationViewModel.SaveResult?
    @State private var skippedAttachmentCount = 0
    @Environment(\.colorScheme) private var colorScheme
    let initialTab: AddTab
    let settingsViewModel: SettingsViewModel
    let onOpenSettings: (() -> Void)?
    let onReplayOnboarding: (() -> Void)?

    enum AddTab: String, CaseIterable {
        case manual = "Manual Entry"
        case aiParse = "AI Parse"

        var icon: String {
            switch self {
            case .manual: return "square.and.pencil"
            case .aiParse: return "wand.and.stars"
            }
        }
    }

    init(
        initialTab: AddTab = .manual,
        settingsViewModel: SettingsViewModel = SettingsViewModel(),
        onOpenSettings: (() -> Void)? = nil,
        onReplayOnboarding: (() -> Void)? = nil
    ) {
        self.initialTab = initialTab
        self.settingsViewModel = settingsViewModel
        _aiViewModel = State(initialValue: AIParsingViewModel(settingsViewModel: settingsViewModel))
        self.onOpenSettings = onOpenSettings
        self.onReplayOnboarding = onReplayOnboarding
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    AIParseFormView(
                        aiViewModel: aiViewModel,
                        onOpenSettings: onOpenSettings,
                        onReplayOnboarding: onReplayOnboarding
                    )
                    NewApplicationFields(viewModel: viewModel, readFields: readFields, isReading: aiViewModel.isLoading)
                    NewApplicationStageCard(viewModel: viewModel)
                }
                .padding(.horizontal, DesignSystem.Spacing.margin)
                .padding(.vertical, DesignSystem.Spacing.ms)
            }
            .background(DesignSystem.Colors.ground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .navigationTitle("New application")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { requestCancel() }
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }
            }
            #endif
        }
        #if os(macOS)
        .frame(width: 620, height: 720)
        #endif
        .onChange(of: parsedKey) { _, _ in applyParsedData() }
        .alert("Unable to Save", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "An unknown error occurred.")
        }
        .sheet(item: $rejectionPromptActivity, onDismiss: {
            if dismissAfterRejectionPrompt {
                dismiss()
            }
        }) { activity in
            RejectionLogSheet(
                viewModel: RejectionLogEditorViewModel(
                    activity: activity,
                    application: activity.application ?? JobApplication(
                        companyName: viewModel.companyName,
                        role: viewModel.role,
                        location: viewModel.location
                    ),
                    modelContext: modelContext,
                    settingsViewModel: settingsViewModel
                ),
                onSaved: {
                    dismiss()
                }
            )
        }
        .alert("Some Attachments Were Not Saved", isPresented: Binding(
            get: { saveResultAwaitingSkipNotice != nil },
            set: { if !$0 { saveResultAwaitingSkipNotice = nil } }
        )) {
            Button("OK") {
                if let result = saveResultAwaitingSkipNotice {
                    saveResultAwaitingSkipNotice = nil
                    completeSave(result)
                }
            }
        } message: {
            Text("\(skippedAttachmentCount) captured attachment\(skippedAttachmentCount == 1 ? " was" : "s were") skipped because \(skippedAttachmentCount == 1 ? "it was" : "they were") unreadable or larger than 8 MB.")
        }
        .confirmationDialog(
            "Keep this browser capture?",
            isPresented: $showingCaptureDismissChoice,
            titleVisibility: .visible
        ) {
            Button("Keep Capture for Later") {
                aiViewModel.keepActiveImportForLater()
                dismiss()
            }
            Button("Discard Capture", role: .destructive) {
                aiViewModel.removeActiveImport()
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A kept capture stays in the AI Parse tab until you save or discard it.")
        }
        .interactiveDismissDisabled(aiViewModel.activeImportID != nil)
        .onAppear {
            aiViewModel.modelContext = modelContext
        }
        .onDisappear {
            aiViewModel.keepActiveImportForLater()
        }
    }

    private func saveApplication() {
        let pasted = aiViewModel.jobURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if viewModel.jobURL.isEmpty, !pasted.isEmpty, !pasted.contains("\n") {
            viewModel.jobURL = pasted
        }
        do {
            if !viewModel.isEditing, let existing = aiViewModel.previouslySavedApplication() {
                viewModel.isEditing = true
                viewModel.editingApplication = existing
            }
            let result = try viewModel.save(context: modelContext)
            // Retries in this session update the same application.
            viewModel.isEditing = true
            viewModel.editingApplication = result.application

            try aiViewModel.recordSavedApplication(result.application)
            let skippedCount = try aiViewModel.saveCapturedAttachments(for: result.application)
            aiViewModel.removeActiveImport()

            if skippedCount > 0 {
                skippedAttachmentCount = skippedCount
                saveResultAwaitingSkipNotice = result
            } else {
                completeSave(result)
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func completeSave(_ result: AddEditApplicationViewModel.SaveResult) {
        if let activityID = result.rejectionStatusActivityID,
           let activity = result.application.sortedActivities.first(where: { $0.id == activityID }) {
            dismissAfterRejectionPrompt = true
            rejectionPromptActivity = activity
        } else {
            dismiss()
        }
    }

    private func requestCancel() {
        if aiViewModel.activeImportID != nil {
            showingCaptureDismissChoice = true
        } else {
            dismiss()
        }
    }

    /// Changes when a parse finishes or a batch result is picked.
    private var parsedKey: String {
        guard let data = aiViewModel.parsedData else { return "" }
        return [data.companyName, data.role, data.location, String(data.jobDescription.count)].joined(separator: "|")
    }

    /// Copies a finished read into the form and notes which of the five fields it filled.
    private func applyParsedData() {
        guard aiViewModel.parsedData != nil else { return }
        aiViewModel.applyToViewModel(viewModel)
        var filled: Set<NewApplicationField> = []
        if !viewModel.companyName.isEmpty { filled.insert(.company) }
        if !viewModel.role.isEmpty { filled.insert(.role) }
        if !viewModel.location.isEmpty { filled.insert(.location) }
        if !viewModel.salaryMinString.isEmpty || !viewModel.salaryMaxString.isEmpty { filled.insert(.pay) }
        if !viewModel.jobDescription.isEmpty { filled.insert(.description) }
        readFields = filled
    }

    private var footerMessage: String {
        if aiViewModel.isLoading { return "Reading the page. The fields fill in as soon as it is done." }
        if !readFields.isEmpty {
            return "\(readFields.count) of 5 fields read. Check them before you save."
        }
        return viewModel.validationErrors.first ?? "Check the details, then add it to your pipeline."
    }

    private var footer: some View {
        VStack(spacing: DesignSystem.Spacing.sm) {
            Text(footerMessage)
                .typography(.footnote)
                .foregroundStyle(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            HStack(spacing: DesignSystem.Spacing.sm) {
                #if os(macOS)
                Button("Cancel") { requestCancel() }
                    .buttonStyle(.quiet)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                #endif
                Button { saveApplication() } label: {
                    Text("Add to pipeline").frame(maxWidth: .infinity)
                }
                .buttonStyle(.ink)
                .controlSize(.large)
                .disabled(!viewModel.isValid)
                .accessibilityIdentifier("add-to-pipeline")
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.margin)
        .padding(.top, DesignSystem.Spacing.sm)
        .padding(.bottom, DesignSystem.Spacing.ms)
        .background(DesignSystem.Colors.ground)
    }
    }

struct TabButton: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))

                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
            }
            .foregroundColor(isSelected ? DesignSystem.Colors.ink : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isSelected
                            ? DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.18 : 0.10)
                            : Color.clear
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        isSelected
                            ? DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.45 : 0.24)
                            : DesignSystem.Colors.line,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    AddApplicationView()
        .modelContainer(
            for: [
                JobApplication.self,
                JobSearchCycle.self,
                SearchGoal.self,
                InterviewLog.self,
                CompanyProfile.self,
                CompanyResearchSnapshot.self,
                CompanyResearchSource.self,
                CompanySalarySnapshot.self,
                Contact.self,
            ApplicationContactLink.self,
            ApplicationActivity.self,
            InterviewDebrief.self,
            RejectionLog.self,
            InterviewQuestionEntry.self,
            InterviewLearningSnapshot.self,
            RejectionLearningSnapshot.self,
            ApplicationTask.self,
            FollowUpStep.self,
            ApplicationChecklistSuggestion.self,
                ApplicationAttachment.self,
                CoverLetterDraft.self,
                JobMatchAssessment.self,
                ATSCompatibilityAssessment.self,
                ATSCompatibilityScanRun.self
            ],
            inMemory: true
        )
}
