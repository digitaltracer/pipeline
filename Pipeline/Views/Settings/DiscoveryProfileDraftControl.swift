import SwiftUI
import SwiftData
import PipelineKit

/// "Draft from resume" for the Job Discovery profile: one AI call, a preview of changed fields, then an explicit apply.
struct DiscoveryProfileDraftControl: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]
    @Bindable var viewModel: SettingsViewModel
    let onApplied: () -> Void

    @State private var isDrafting = false
    @State private var preview: DraftPreview?
    @State private var errorMessage: String?

    struct DraftPreview: Identifiable {
        let id = UUID()
        let draft: DiscoveryProfileDraft
        let resumeRevisionID: UUID
    }

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    var body: some View {
        Button {
            draftFromResume()
        } label: {
            HStack(spacing: 6) {
                if isDrafting {
                    ProgressView().controlSize(.small)
                } else {
                    Icon(.ai, size: 14)
                }
                Text("Draft from resume")
            }
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
        .disabled(isDrafting || currentResumeRevision == nil)
        .sheet(item: $preview) { preview in
            DiscoveryProfileDraftPreviewView(
                changes: preview.draft.changes(from: viewModel.discoverySearchProfile),
                onApply: {
                    apply(preview)
                },
                onCancel: {
                    self.preview = nil
                }
            )
        }
        .alert(
            "Couldn't Draft Profile",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func draftFromResume() {
        guard let revision = currentResumeRevision else {
            errorMessage = "Save a master resume before drafting a search profile."
            return
        }

        let provider = viewModel.selectedAIProvider
        let model = viewModel.preferredModel(for: provider)
        guard !model.isEmpty else {
            errorMessage = "No AI model configured. Choose one in Settings > AI Provider."
            return
        }

        let resumeJSON = revision.rawJSON
        let revisionID = revision.id
        isDrafting = true

        Task {
            defer { isDrafting = false }
            let startedAt = Date()
            do {
                let result = try await viewModel.withAPIKeyWaterfall(for: provider) { apiKey in
                    try await DiscoveryProfileGenerationService.generateDraft(
                        provider: provider,
                        apiKey: apiKey,
                        model: model,
                        resumeJSON: resumeJSON
                    )
                }
                recordUsage(provider: provider, model: model, usage: result.usage, status: .succeeded, startedAt: startedAt)
                preview = DraftPreview(draft: result.draft, resumeRevisionID: revisionID)
            } catch let keyError as SettingsViewModel.APIKeyValidationError {
                // No request went out, so there's nothing to record.
                errorMessage = keyError.localizedDescription
            } catch {
                recordUsage(provider: provider, model: model, usage: nil, status: .failed, startedAt: startedAt, errorMessage: error.localizedDescription)
                errorMessage = error.localizedDescription
            }
        }
    }

    private func apply(_ preview: DraftPreview) {
        viewModel.updateDiscoverySearchProfile { profile in
            profile = preview.draft.merged(into: profile, resumeRevisionID: preview.resumeRevisionID)
        }
        self.preview = nil
        onApplied()
    }

    private func recordUsage(
        provider: AIProvider,
        model: String,
        usage: AIUsageMetrics?,
        status: AIUsageRequestStatus,
        startedAt: Date,
        errorMessage: String? = nil
    ) {
        _ = try? AIUsageLedgerService.record(
            feature: .discoveryProfile,
            provider: provider,
            model: model,
            usage: usage,
            status: status,
            startedAt: startedAt,
            finishedAt: Date(),
            errorMessage: errorMessage,
            in: modelContext
        )
    }
}

/// Why Draft from resume is off, or that the profile is older than the resume.
struct DiscoveryProfileDraftHint: View {
    @Query(sort: \ResumeMasterRevision.createdAt, order: .reverse) private var resumeRevisions: [ResumeMasterRevision]
    @Bindable var viewModel: SettingsViewModel

    private var currentResumeRevision: ResumeMasterRevision? {
        resumeRevisions.first(where: \.isCurrent) ?? resumeRevisions.first
    }

    var body: some View {
        if currentResumeRevision == nil {
            SettingsFootnote("Save a master resume to draft titles and skills with AI.")
        } else if DiscoveryProfileGenerationService.isStale(viewModel.discoverySearchProfile, currentResumeRevisionID: currentResumeRevision?.id) {
            SettingsFootnote("The profile is older than your resume. Draft again to update titles and skills.", tone: .warning)
        }
    }
}

private struct DiscoveryProfileDraftPreviewView: View {
    let changes: [DiscoveryProfileFieldChange]
    let onApply: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                if changes.isEmpty {
                    Section {
                        Text("The draft matches your current titles and skills.")
                            .foregroundColor(.secondary)
                    }
                } else {
                    ForEach(changes) { change in
                        Section(change.field) {
                            LabeledContent("Current") {
                                Text(change.current)
                                    .foregroundColor(.secondary)
                            }
                            LabeledContent("Draft") {
                                Text(change.drafted)
                            }
                        }
                    }
                }

                Section {
                    Text("Work authorization, visa sponsorship and the maximum posting age are never changed by a draft.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Review Draft")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: onApply)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 420)
        #endif
    }
}
