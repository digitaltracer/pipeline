import SwiftUI
import SwiftData
import PipelineKit

struct EditApplicationView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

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
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                HStack {
                    Text("Edit application")
                        .typography(.headline)
                        .fontWeight(.semibold)

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Icon(.close, size: 13)
                            .frame(width: 28, height: 28)
                            .foregroundColor(DesignSystem.Colors.ink2)
                            .background(DesignSystem.Colors.inset)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)

                Divider().overlay(DesignSystem.Colors.line)

                ScrollView {
                    ManualEntryFormView(viewModel: viewModel)
                        .padding(24)
                }

                Divider().overlay(DesignSystem.Colors.line)

                HStack(spacing: 12) {
                    Spacer()

                    Button("Cancel") { dismiss() }
                        .buttonStyle(.quiet)

                    Button("Save changes") {
                        saveChanges()
                    }
                    .buttonStyle(.ink)
                    .disabled(!viewModel.isValid)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .background(DesignSystem.Colors.inset)
            }
            .frame(width: 760, height: 620)
            .background(DesignSystem.Colors.ground)
            #else
            NavigationStack {
                ManualEntryFormView(viewModel: viewModel)
                    .navigationTitle("Edit application")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { dismiss() }
                        }

                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                saveChanges()
                            }
                            .disabled(!viewModel.isValid)
                        }
                    }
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
