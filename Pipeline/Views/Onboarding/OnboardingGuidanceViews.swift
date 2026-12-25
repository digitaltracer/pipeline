import SwiftUI

private typealias DS = DesignSystem

struct OnboardingCardAction: Identifiable, Hashable {
    let id: String
    let title: String
    var icon: AppIcon?
    let action: OnboardingAction
    var isProminent = false
}

/// Setup guidance: the core steps as check rows, the next step and the tour.
struct OnboardingChecklistCard: View {
    let title: String
    let progress: OnboardingProgress
    let onAction: (OnboardingAction) -> Void
    var onMute: (() -> Void)? = nil
    var includeOptional = true
    var showsReplayAction = true

    private var items: [OnboardingChecklistItem] {
        progress.requiredItems + (includeOptional ? progress.optionalItems : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
                    Spacer()
                    Text("\(progress.completedRequiredCount) of \(progress.totalRequiredCount) done")
                        .typography(.caption).monospacedDigit().foregroundStyle(DS.Colors.ink3)
                }
                Text(progress.summary).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(items) { item in
                    OnboardingSetupRow(
                        item: .init(
                            title: item.isRequired ? item.title : "\(item.title) (optional)",
                            detail: item.detail,
                            isDone: item.isComplete,
                            action: item.action
                        )
                    ) { onAction(item.action) }
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Spacing.sm) { buttons }
                VStack(alignment: .leading, spacing: DS.Spacing.sm) { buttons }
            }
        }
        .padding(DS.dense(20, mac: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    @ViewBuilder
    private var buttons: some View {
        Button(OnboardingActionTitle.title(for: progress.nextRecommendedAction)) {
            onAction(progress.nextRecommendedAction)
        }
        .buttonStyle(.ink)
        .controlSize(.small)
        if showsReplayAction {
            Button("Replay the guided tour") { onAction(.replayTour) }
                .buttonStyle(.quiet)
                .controlSize(.small)
        }
        if let onMute {
            Button("Hide guidance", action: onMute)
                .buttonStyle(.ghost)
                .controlSize(.small)
        }
    }
}

enum OnboardingActionTitle {
    static func title(for action: OnboardingAction) -> String {
        switch action {
        case .addApplication: "Add application"
        case .openAISettings: "Set up AI"
        case .openResumeWorkspace: "Open resume"
        case .openIntegrations: "Review integrations"
        case .openDashboard: "Open Insights"
        case .replayTour: "Replay the guided tour"
        }
    }
}

/// A short explanation for an empty section, with one or two ways forward.
struct OnboardingFeatureCalloutCard: View {
    let title: String
    let message: String
    let icon: AppIcon
    let actions: [OnboardingCardAction]
    let onAction: (OnboardingAction) -> Void
    var onMute: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack(alignment: .top, spacing: DS.Spacing.ms) {
                Icon(icon, size: 22)
                    .foregroundStyle(DS.Colors.ink)
                    .frame(width: DS.dense(44, mac: 36), height: DS.dense(44, mac: 36))
                    .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.dense(13, mac: 10), style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
                    Text(message).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Spacing.sm) { buttons }
                VStack(alignment: .leading, spacing: DS.Spacing.sm) { buttons }
            }
        }
        .padding(DS.dense(20, mac: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(actions) { item in
            Button { onAction(item.action) } label: {
                HStack(spacing: 6) {
                    if let icon = item.icon { Icon(icon, size: 16) }
                    Text(item.title)
                }
            }
            .buttonStyle(item.isProminent ? .ink : .quiet)
            .controlSize(.small)
        }
        if let onMute {
            Button("Hide guidance", action: onMute)
                .buttonStyle(.ghost)
                .controlSize(.small)
        }
    }
}

#Preview {
    OnboardingChecklistCard(title: "Finish setup", progress: .preview, onAction: { _ in })
        .padding()
        .background(DS.Colors.ground)
}
