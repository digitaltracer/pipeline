import PipelineKit
import SwiftData
import SwiftUI

private typealias DS = DesignSystem

/// Shown on a job without its details: that Pipeline will read it later, or that it couldn't and needs the posting's text.
struct NeedsDetailsCard: View {
    let application: JobApplication
    let settingsViewModel: SettingsViewModel
    @State private var showingText = false
    @Environment(\.openURL) private var openURL

    /// What it waits for; nil when Pipeline won't try again by itself.
    private var waiting: String? { WaitingJobs.shared.reading[application.id] }

    private var message: String {
        guard let waiting else {
            return "Pipeline saved this job but couldn't read it. Paste the job's text to fill in the company, role and score."
        }
        return (waiting.isEmpty ? "" : waiting + " ") + "Pipeline keeps trying while it is open, and reads this job as soon as it can."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            HStack(alignment: .top, spacing: DS.Spacing.ms) {
                Icon(waiting == nil ? .warning : .pending, size: 18)
                    .foregroundStyle(waiting == nil ? DS.Colors.warning : DS.Colors.ink2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(waiting == nil ? "Needs details" : "Not read yet")
                        .typography(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(DS.Colors.ink)
                    Text(message)
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: DS.Spacing.sm) {
                if waiting == nil {
                    Button("Add job text") { showingText = true }
                        .buttonStyle(.ink)
                        .accessibilityIdentifier("add-job-text")
                }
                if let link = application.jobURL, let url = URL(string: link) {
                    Button("Open link") { openURL(url) }.buttonStyle(.quiet)
                }
            }
            .controlSize(.small)
        }
        .padding(DS.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
        .sheet(isPresented: $showingText) {
            JobTextSheet(application: application, settingsViewModel: settingsViewModel)
        }
    }
}

struct JobTextSheet: View {
    let application: JobApplication
    let settingsViewModel: SettingsViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var text = ""
    @State private var isReading = false
    @State private var problem: String?

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                Text("Copy the whole job posting and paste it here. It is kept word for word.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                TextEditor(text: $text)
                    .typography(.body)
                    .scrollContentBackground(.hidden)
                    .padding(DS.Spacing.sm)
                    .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
                    .disabled(isReading)
                    .accessibilityLabel("Job text")
                    .accessibilityIdentifier("job-text")
                if let problem {
                    ApplicationStateLine(text: problem, tone: .failure)
                }
                Button { Task { await read() } } label: {
                    Text(isReading ? "Reading…" : "Read and score").frame(maxWidth: .infinity)
                }
                .buttonStyle(.ink)
                .controlSize(.large)
                .disabled(trimmedText.isEmpty || isReading)
                .accessibilityIdentifier("read-job-text")
            }
            .padding(DS.Spacing.margin)
            .background(DS.Colors.ground.ignoresSafeArea())
            .navigationTitle("Job text")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 560)
        #endif
        .interactiveDismissDisabled(isReading)
        .onAppear { text = application.jobDescription ?? "" }
    }

    private func read() async {
        problem = nil
        let provider = settingsViewModel.selectedAIProvider
        let reader = SharedJobReader(
            provider: provider,
            model: settingsViewModel.preferredModel(for: provider),
            apiKeys: (try? settingsViewModel.apiKeys(for: provider)) ?? [],
            preferences: settingsViewModel.jobMatchPreferences
        )
        guard reader.isConfigured else {
            keepText()
            problem = "The text is saved. Add an AI provider key in Settings to read it, or edit the job to type the details."
            return
        }
        isReading = true
        defer { isReading = false }
        let capture = SharedJobCapture(id: application.id, text: trimmedText)
        let reading = await reader.read(capture, textIsPosting: true)
        for call in reading?.calls ?? [] {
            _ = try? AIUsageLedgerService.record(
                feature: call.feature, provider: provider, model: call.model, usage: call.usage,
                status: call.errorMessage == nil ? .succeeded : .failed, applicationID: application.id,
                startedAt: call.startedAt, finishedAt: call.finishedAt, errorMessage: call.errorMessage, in: modelContext
            )
        }
        guard let details = reading?.details else {
            keepText()
            problem = switch reading?.outcome {
            case .unreadable: "Pipeline found no job posting in this text. Check that you copied the whole posting."
            default: "The text is saved, but reading it failed. " + (reading?.problem ?? "Try again in a moment.")
            }
            return
        }
        SharedJobIngestor.fill(application, with: details)
        try? modelContext.save()
        dismiss()
        await JobMatchScoringCoordinator.shared.refresh(
            application: application, modelContext: modelContext, settingsViewModel: settingsViewModel, force: true
        )
    }

    private func keepText() {
        application.jobDescription = trimmedText
        application.updateTimestamp()
        try? modelContext.save()
    }
}
