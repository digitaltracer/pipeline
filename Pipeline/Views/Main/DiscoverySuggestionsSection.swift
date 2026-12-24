import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// Watchlist section for weekly AI company suggestions; approving goes through the same confirmation as adding by URL.
struct DiscoverySuggestionsSection: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var settingsViewModel: SettingsViewModel
    let onApprove: (CompanySuggestion) -> Void

    private var coordinator: DiscoveryCoordinator { .shared }

    var body: some View {
        FormCard(
            "Suggestions",
            note: "Once a week, this device runs up to \(CompanySuggestionService.defaultMaxSearches) web searches with your AI provider for boards that match your search profile. Your provider bills each search. Only boards found in search results and confirmed to exist are suggested."
        ) {
            FormToggle(label: "Suggest companies with AI on this device", isOn: Binding(
                get: { coordinator.suggestionsEnabled },
                set: { coordinator.suggestionsEnabled = $0 }
            ))
            Hairline()
            HStack(spacing: DS.Spacing.ms) {
                if coordinator.isSuggesting {
                    ProgressView().controlSize(.small)
                }
                if let lastRun = coordinator.suggestionsLastRunAt {
                    Text("Last run \(lastRun.formatted(.relative(presentation: .named)))")
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                }
                Spacer(minLength: DS.Spacing.sm)
                Button("Suggest companies now") {
                    Task {
                        await coordinator.suggestCompaniesIfDue(
                            sharedContext: modelContext,
                            settingsViewModel: settingsViewModel,
                            force: true
                        )
                    }
                }
                .buttonStyle(.quiet)
                .controlSize(.small)
                .fixedSize()
                .disabled(coordinator.isSuggesting)
            }
            .formRowFrame()

            if let message = coordinator.suggestionMessage {
                Hairline()
                ApplicationStateLine(text: message).formRowFrame()
            }

            ForEach(coordinator.suggestions) { suggestion in
                Hairline()
                suggestionRow(suggestion).padding(.vertical, 6).formRowFrame()
            }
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
                    .typography(.body)
                    .foregroundStyle(DS.Colors.ink)
                Text("\(reference.provider.displayName) · \(reference.slug) · \(validation.jobCount) open posting\(validation.jobCount == 1 ? "" : "s")")
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
                if !validation.sampleTitles.isEmpty {
                    Text(validation.sampleTitles.prefix(3).joined(separator: " · "))
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                        .lineLimit(2)
                }
            }
            Spacer()
            Button("Approve") {
                onApprove(suggestion)
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .fixedSize()
            Button("Reject") {
                coordinator.rejectSuggestion(suggestion)
            }
            .buttonStyle(.ghost)
            .controlSize(.small)
            .fixedSize()
        }
    }
}
