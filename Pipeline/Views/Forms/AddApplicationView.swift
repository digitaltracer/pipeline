import SwiftUI
import SwiftData
import PipelineKit

struct AddApplicationView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel = AddEditApplicationViewModel()
    @State private var aiViewModel: AIParsingViewModel
    @State private var selectedTab: AddTab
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
        _selectedTab = State(initialValue: initialTab)
        self.onOpenSettings = onOpenSettings
        self.onReplayOnboarding = onReplayOnboarding
    }

    var body: some View {
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                header

                Divider().overlay(DesignSystem.Colors.divider(colorScheme))

                tabBar

                Divider().overlay(DesignSystem.Colors.divider(colorScheme))

                ScrollView {
                    Group {
                        switch selectedTab {
                        case .manual:
                            ManualEntryFormView(viewModel: viewModel)
                        case .aiParse:
                            AIParseFormView(
                                aiViewModel: aiViewModel,
                                onOpenSettings: onOpenSettings,
                                onReplayOnboarding: onReplayOnboarding
                            )
                        }
                    }
                    .padding(24)
                }

                Divider().overlay(DesignSystem.Colors.divider(colorScheme))

                footer
            }
            .frame(width: 760, height: 620)
            .background(DesignSystem.Colors.contentBackground(colorScheme))
            #else
            NavigationStack {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        ForEach(AddTab.allCases, id: \.self) { tab in
                            TabButton(
                                title: tab.rawValue,
                                icon: tab.icon,
                                isSelected: selectedTab == tab
                            ) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedTab = tab
                                }
                            }
                        }
                    }
                    .padding(12)
                    .appCard(cornerRadius: 16, elevated: true, shadow: false)
                    .padding(.horizontal)
                    .padding(.top, 8)

                    Divider()

                    TabView(selection: $selectedTab) {
                        ManualEntryFormView(viewModel: viewModel)
                            .tag(AddTab.manual)

                        AIParseFormView(
                            aiViewModel: aiViewModel,
                            onOpenSettings: onOpenSettings,
                            onReplayOnboarding: onReplayOnboarding
                        )
                        .tag(AddTab.aiParse)
                    }
                    .tabViewStyle(.automatic)
                }
                .navigationTitle("Add Application")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { requestCancel() }
                    }

                    ToolbarItem(placement: .confirmationAction) {
                        Button(primaryActionTitle) {
                            switch selectedTab {
                            case .manual:
                                saveApplication()
                            case .aiParse:
                                applyParsedDataAndContinue()
                            }
                        }
                        .disabled(primaryActionDisabled)
                    }
                }
                .frame(minWidth: 500, minHeight: 600)
            }
            #endif
        }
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
            selectedTab = initialTab
        }
        .onDisappear {
            aiViewModel.keepActiveImportForLater()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pipelinePendingJobImportDidChange)) { _ in
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedTab = .aiParse
            }
        }
    }

    private func saveApplication() {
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

    private func applyParsedDataAndContinue() {
        guard aiViewModel.parsedData != nil else { return }

        aiViewModel.applyToViewModel(viewModel)
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedTab = .manual
        }
    }

    private var primaryActionTitle: String {
        switch selectedTab {
        case .manual:
            return "Add Application"
        case .aiParse:
            return aiViewModel.parsedData == nil ? "Parse to Continue" : "Apply & Continue"
        }
    }

    private var primaryActionDisabled: Bool {
        switch selectedTab {
        case .manual:
            return !viewModel.isValid
        case .aiParse:
            return aiViewModel.parsedData == nil
        }
    }

    private var footerMessage: String {
        switch selectedTab {
        case .manual:
            return viewModel.validationErrors.first ?? "Review the draft and save when the required fields look right."
        case .aiParse:
            if aiViewModel.parsedData != nil {
                return "Parsed fields are ready. Apply them to Manual Entry before saving."
            }
            return "Paste a job URL, run AI Parse, then review the populated fields in Manual Entry."
        }
    }

    private var footerMessageIcon: String {
        switch selectedTab {
        case .manual:
            return viewModel.validationErrors.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle"
        case .aiParse:
            return aiViewModel.parsedData == nil ? "wand.and.stars" : "checkmark.circle.fill"
        }
    }

    #if os(macOS)
    private var header: some View {
        HStack {
            Text("Add New Application")
                .font(.title3)
                .fontWeight(.semibold)

            Spacer()

            Button {
                requestCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .foregroundColor(.secondary)
                    .background(DesignSystem.Colors.surfaceElevated(colorScheme))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var tabBar: some View {
        HStack(spacing: 10) {
            ForEach(AddTab.allCases, id: \.self) { tab in
                TabButton(
                    title: tab.rawValue,
                    icon: tab.icon,
                    isSelected: selectedTab == tab
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = tab
                    }
                }
            }
        }
        .padding(12)
        .appCard(cornerRadius: 16, elevated: true, shadow: false)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Label(footerMessage, systemImage: footerMessageIcon)
                .font(.caption)
                .foregroundColor(.secondary)
                .labelStyle(.titleAndIcon)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button("Cancel") { requestCancel() }
                .buttonStyle(.bordered)
                .controlSize(.large)

            Button(primaryActionTitle) {
                switch selectedTab {
                case .manual:
                    saveApplication()
                case .aiParse:
                    applyParsedDataAndContinue()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accent)
            .controlSize(.large)
            .disabled(primaryActionDisabled)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(DesignSystem.Colors.surfaceElevated(colorScheme))
    }
    #endif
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
            .foregroundColor(isSelected ? DesignSystem.Colors.accent : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isSelected
                            ? DesignSystem.Colors.accent.opacity(colorScheme == .dark ? 0.18 : 0.10)
                            : Color.clear
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(
                        isSelected
                            ? DesignSystem.Colors.accent.opacity(colorScheme == .dark ? 0.45 : 0.24)
                            : DesignSystem.Colors.stroke(colorScheme),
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
