import SwiftUI
import SwiftData
import PipelineKit

/// Watchlist section for weekly AI company suggestions; approving goes through the same confirmation as adding by URL.
struct DiscoverySuggestionsSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var settingsViewModel: SettingsViewModel
    let onApprove: (CompanySuggestion) -> Void

    private var coordinator: DiscoveryCoordinator { .shared }

    var body: some View {
        Section {
            Toggle("Use this device for AI company suggestions", isOn: Binding(
                get: { coordinator.suggestionsEnabled },
                set: { coordinator.suggestionsEnabled = $0 }
            ))

            HStack {
                Button("Suggest Companies Now") {
                    Task {
                        await coordinator.suggestCompaniesIfDue(
                            sharedContext: modelContext,
                            settingsViewModel: settingsViewModel,
                            force: true
                        )
                    }
                }
                .disabled(coordinator.isSuggesting)

                if coordinator.isSuggesting {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                if let lastRun = coordinator.suggestionsLastRunAt {
                    Text("Last run \(lastRun.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if let message = coordinator.suggestionMessage {
                Text(message)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            ForEach(coordinator.suggestions) { suggestion in
                suggestionRow(suggestion)
            }
        } header: {
            Text("Suggestions")
        } footer: {
            Text("Once a week, this device runs up to \(CompanySuggestionService.defaultMaxSearches) web searches with your selected AI provider to find Greenhouse, Lever and Ashby boards that match your search profile. Your provider bills each search. Only boards linked from search citations and confirmed to exist are suggested.")
        }
    }

    private func suggestionRow(_ suggestion: CompanySuggestion) -> some View {
        let validation = suggestion.validation
        let reference = validation.reference
        let title = validation.reportsCompanyName
            ? validation.companyName
            : "\(reference.provider.displayName) board “\(reference.slug)”"

        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text("\(reference.provider.displayName) · \(reference.slug) · \(validation.jobCount) open posting\(validation.jobCount == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if !validation.sampleTitles.isEmpty {
                    Text(validation.sampleTitles.prefix(3).joined(separator: " · "))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            Button("Approve") {
                onApprove(suggestion)
            }
            Button("Reject", role: .destructive) {
                coordinator.rejectSuggestion(suggestion)
            }
        }
    }
}
