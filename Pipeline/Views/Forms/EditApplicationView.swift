import SwiftUI
import SwiftData
import PipelineKit

struct EditApplicationView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let application: JobApplication
    @State private var viewModel: AddEditApplicationViewModel
    @State private var saveErrorMessage: String?
    @State private var rejectionPromptActivity: ApplicationActivity?
    @State private var dismissAfterRejectionPrompt = false

    init(application: JobApplication) {
        self.application = application
        self._viewModel = State(initialValue: AddEditApplicationViewModel(application: application))
    }

    var body: some View {
        FormPage {
            ManualEntryFormView(viewModel: viewModel)
        }
        .sheetFrame(
            "Edit application",
            action: SheetAction(title: "Save changes", isEnabled: viewModel.isValid, run: saveChanges)
        )
        #if os(macOS)
        .frame(width: 620, height: 720)
        #endif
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
                    application: application,
                    modelContext: modelContext,
                    settingsViewModel: SettingsViewModel()
                ),
                onSaved: {
                    dismiss()
                }
            )
        }
    }

    private func saveChanges() {
        do {
            let result = try viewModel.save(context: modelContext)
            if let activityID = result.rejectionStatusActivityID,
               let activity = result.application.sortedActivities.first(where: { $0.id == activityID }) {
                dismissAfterRejectionPrompt = true
                rejectionPromptActivity = activity
            } else {
                dismiss()
            }
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }
}

#Preview {
    EditApplicationView(
        application: JobApplication(
            companyName: "Apple",
            role: "Senior iOS Developer",
            location: "Cupertino, CA",
            status: .interviewing,
            priority: .high
        )
    )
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
