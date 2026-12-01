import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// Lists prep plans and opens one. Plans stand apart from the application tracker.
struct PrepWorkspaceView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PrepPlan.createdAt, order: .reverse) private var plans: [PrepPlan]

    let settingsViewModel: SettingsViewModel

    @State private var selectedPlanID: UUID?
    @State private var showingNewPlan = false
    @State private var planPendingDeletion: PrepPlan?

    private var selectedPlan: PrepPlan? {
        plans.first { $0.id == selectedPlanID }
    }

    var body: some View {
        Group {
            if let selectedPlan {
                PrepPlanDetailView(
                    plan: selectedPlan,
                    settingsViewModel: settingsViewModel,
                    onBack: { selectedPlanID = nil },
                    onDelete: { planPendingDeletion = selectedPlan }
                )
                .id(selectedPlan.id)
            } else {
                planList
            }
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .sheet(isPresented: $showingNewPlan) {
            NavigationStack {
                NewPrepPlanView(settingsViewModel: settingsViewModel) { plan in
                    showingNewPlan = false
                    selectedPlanID = plan.id
                }
            }
            #if os(macOS)
            .frame(minWidth: 620, minHeight: 640)
            #endif
        }
        .confirmationDialog(
            "Delete this prep plan?",
            isPresented: Binding(
                get: { planPendingDeletion != nil },
                set: { if !$0 { planPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let plan = planPendingDeletion {
                    if plan.id == selectedPlanID { selectedPlanID = nil }
                    modelContext.delete(plan)
                    try? modelContext.save()
                }
                planPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                planPendingDeletion = nil
            }
        } message: {
            Text("Its gaps, steps and progress are removed. Tracked applications are not affected.")
        }
    }

    private var planList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                header
                if plans.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No prep plans yet").typography(.headline).foregroundStyle(DS.Colors.ink)
                        Text("Paste a job link to see which requirements your resume covers, and get a week-by-week plan for the rest.")
                            .typography(.body)
                            .foregroundStyle(DS.Colors.ink2)
                        Button("New prep plan") { showingNewPlan = true }
                            .buttonStyle(.ink)
                            .controlSize(.small)
                            .padding(.top, 6)
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in
                            if index > 0 { Hairline() }
                            planRow(plan)
                        }
                    }
                    .appCard(cornerRadius: DS.Radius.card, shadow: true)
                }
            }
            .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 28))
            .padding(.top, DS.dense(DS.Spacing.sm, mac: 24))
            .padding(.bottom, DS.Spacing.lg)
            .frame(maxWidth: DS.dense(CGFloat.infinity, mac: 760), alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DS.dense(DS.Colors.ground, mac: DS.Colors.surface).ignoresSafeArea())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            #if os(iOS)
            HStack {
                IconButton(icon: .back, label: "Back") { dismiss() }
                Spacer()
                IconButton(icon: .add, label: "New prep plan") { showingNewPlan = true }
            }
            #endif
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plans.count == 1 ? "1 plan" : "\(plans.count) plans").typography(.caption).foregroundStyle(DS.Colors.ink3)
                    Text("Prep").typography(DS.dense(.largeTitle, mac: .title)).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
                }
                Spacer()
                #if os(macOS)
                Button { showingNewPlan = true } label: {
                    HStack(spacing: 6) {
                        Icon(.add, size: 14)
                        Text("New prep plan")
                    }
                }
                .buttonStyle(.ink)
                .controlSize(.small)
                #endif
            }
            Text("Compare your resume with a posting, then work through a study plan for the gaps.")
                .typography(.body)
                .foregroundStyle(DS.Colors.ink2)
        }
    }

    private func planRow(_ plan: PrepPlan) -> some View {
        let gapCount = plan.gaps.count
        let readiness = PrepPlanService.readiness(for: plan)
        var meta = [plan.status == .planReady ? "Plan ready" : "Review the gaps", gapCount == 1 ? "1 gap" : "\(gapCount) gaps"]
        if let targetDate = plan.targetDate {
            meta.append("by \(targetDate.formatted(.dateTime.day().month(.abbreviated)))")
        }

        return Button {
            selectedPlanID = plan.id
        } label: {
            CardRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.displayTitle).typography(.headline).foregroundStyle(DS.Colors.ink).multilineTextAlignment(.leading)
                    Text(meta.joined(separator: " · ")).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let readiness {
                    Text("\(readiness)%").typography(.headline).monospacedDigit().foregroundStyle(DS.Colors.ink)
                }
                Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Delete", role: .destructive) {
                planPendingDeletion = plan
            }
        }
    }
}

/// Prep plan for one tracked application, shown from its job match section.
struct PrepPlanSheet: View {
    @Environment(\.dismiss) private var dismiss

    let application: JobApplication
    let settingsViewModel: SettingsViewModel

    @State private var createdPlan: PrepPlan?

    private var plan: PrepPlan? {
        createdPlan ?? (application.prepPlans ?? []).max { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        NavigationStack {
            if let plan {
                PrepPlanDetailView(plan: plan, settingsViewModel: settingsViewModel)
                    .navigationTitle("Prep plan")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            } else {
                NewPrepPlanView(settingsViewModel: settingsViewModel, fixedApplication: application) { plan in
                    createdPlan = plan
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 680)
        #endif
    }
}
