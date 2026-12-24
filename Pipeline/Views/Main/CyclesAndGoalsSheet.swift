import SwiftUI
import SwiftData
import PipelineKit

// MARK: - Search Cycle Sheet

/// Cycles and goals, opened from the Insights header.
struct SearchCycleSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \JobSearchCycle.startDate, order: .reverse) private var cycles: [JobSearchCycle]

    // Create-cycle form
    @State private var newCycleName = ""
    @State private var newCycleStartDate = Date()

    // Goal form
    @State private var selectedMetric: SearchGoalMetric = .applicationsSubmitted
    @State private var selectedCadence: SearchGoalCadence = .weekly
    @State private var targetValue = ""
    @State private var editingGoal: SearchGoal?

    // Import picker
    @State private var showImportPicker = false
    @State private var importSourceCycle: JobSearchCycle?
    @State private var importTargetCycle: JobSearchCycle?
    @State private var selectedAppIDs: Set<UUID> = []

    // Confirmations & errors
    @State private var errorMessage: String?
    @State private var cycleToDelete: JobSearchCycle?
    @State private var showDeleteConfirmation = false

    private var activeCycle: JobSearchCycle? {
        cycles.first(where: \.isActive)
    }

    var body: some View {
        FormPage {
            if let activeCycle { activeCard(activeCycle) }
            newCycleCard
            if cycles.contains(where: { !$0.isActive }) { earlierCard }
        }
        .sheetFrame("Cycles and goals", detail: "A cycle is one stretch of job hunting. Goals keep you on pace.")
        #if os(macOS)
        .frame(minWidth: 600, idealWidth: 640, minHeight: 620, idealHeight: 700)
        #endif
        .alert("Action failed", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "An unknown error occurred.")
        }
        .sheet(isPresented: $showImportPicker) {
            ApplicationImportPicker(
                targetCycle: importTargetCycle,
                sourceCycle: importSourceCycle,
                selectedAppIDs: $selectedAppIDs,
                onImport: { importApplications() },
                onCancel: { resetImportState() }
            )
        }
        .confirmationDialog(
            "Delete Cycle?",
            isPresented: $showDeleteConfirmation
        ) {
            Button("Delete", role: .destructive) {
                if let cycle = cycleToDelete { deleteCycle(cycle) }
            }
            Button("Cancel", role: .cancel) { cycleToDelete = nil }
        } message: {
            if let cycle = cycleToDelete {
                Text("This will permanently remove \"\(cycle.name)\". Its \(cycle.applications?.count ?? 0) application(s) will become unlinked.")
            }
        }
    }

    // MARK: - Cards

    private func activeCard(_ cycle: JobSearchCycle) -> some View {
        FormCard("This cycle") {
            HStack(spacing: DesignSystem.Spacing.ms) {
                cycleText(cycle)
                Spacer(minLength: DesignSystem.Spacing.sm)
                cycleMenu(cycle)
            }
            .padding(.vertical, 6)
            .formRowFrame()

            ForEach(cycle.sortedGoals) { goal in
                Hairline()
                goalRow(goal)
            }

            Hairline()
            goalForm(for: cycle)
        }
    }

    private func goalForm(for cycle: JobSearchCycle) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(editingGoal == nil ? "Add a goal" : "Edit goal").typography(.footnote).foregroundStyle(DesignSystem.Colors.ink2)
            WrappingHStack(spacing: DesignSystem.Spacing.sm) {
                InsetField(prompt: "10", text: $targetValue)
                    .frame(width: 72)
                    .accessibilityLabel("Target")
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                ChipMenu(title: selectedMetric.displayName, accessibilityLabel: "Goal: \(selectedMetric.displayName)") {
                    Picker("Goal", selection: $selectedMetric) {
                        ForEach(SearchGoalMetric.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                ChipMenu(title: selectedCadence.displayName, accessibilityLabel: "How often: \(selectedCadence.displayName)") {
                    Picker("How often", selection: $selectedCadence) {
                        ForEach(SearchGoalCadence.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Button(editingGoal == nil ? "Add goal" : "Update goal") { saveGoal(for: cycle) }
                    .buttonStyle(.quiet)
                    .disabled((Int(targetValue) ?? 0) <= 0)
                if editingGoal != nil {
                    Button("Cancel edit") { resetGoalForm() }.buttonStyle(.ghost)
                }
            }
        }
        .padding(.vertical, 8)
        .formRowFrame()
    }

    private var newCycleCard: some View {
        FormCard(
            "Start a new cycle",
            note: activeCycle.map { "This ends “\($0.name)”. You can bring along the applications still in progress." }
        ) {
            FormField(label: "Name", prompt: "Such as Spring 2027", text: $newCycleName)
            Hairline()
            FormRow("Starts") { DateField("Start date", date: $newCycleStartDate, kind: .past) }
            Hairline()
            HStack {
                Spacer()
                Button("Start cycle") { handleStartCycle() }
                    .buttonStyle(.ink)
                    .disabled(newCycleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.vertical, 5)
            .formRowFrame()
        }
    }

    private var earlierCard: some View {
        let earlier = cycles.filter { !$0.isActive }
        return FormCard("Earlier cycles") {
            ForEach(earlier) { cycle in
                if cycle.id != earlier.first?.id { Hairline() }
                HStack(spacing: DesignSystem.Spacing.ms) {
                    cycleText(cycle)
                    Spacer(minLength: DesignSystem.Spacing.sm)
                    cycleMenu(cycle)
                }
                .padding(.vertical, 6)
                .formRowFrame()
            }
        }
    }

    // MARK: - Rows

    private func cycleText(_ cycle: JobSearchCycle) -> some View {
        let count = applicationCount(for: cycle)
        return VStack(alignment: .leading, spacing: 2) {
            Text(cycle.name).typography(.body).fontWeight(.semibold).foregroundStyle(DesignSystem.Colors.ink)
            Text("\(cycleDateText(for: cycle)) · \(cycleDurationText(cycle)) · \(count) application\(count == 1 ? "" : "s")")
                .typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
        }
    }

    private func cycleMenu(_ cycle: JobSearchCycle) -> some View {
        moreMenu("Actions for \(cycle.name)") {
            if cycle.isActive {
                Button("End this cycle") { end(cycle) }
            } else {
                Button("Make this the current cycle") { activate(cycle) }
            }
            Button("Import applications") {
                importTargetCycle = cycle
                importSourceCycle = nil
                selectedAppIDs = []
                showImportPicker = true
            }
            Divider()
            Button("Delete", role: .destructive) {
                cycleToDelete = cycle
                showDeleteConfirmation = true
            }
        }
    }

    private func goalRow(_ goal: SearchGoal) -> some View {
        HStack(spacing: DesignSystem.Spacing.ms) {
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.title).typography(.body).fontWeight(.semibold)
                    .foregroundStyle(goal.isArchived ? DesignSystem.Colors.ink3 : DesignSystem.Colors.ink)
                Text("\(goal.targetValue) \(goal.cadence.displayName.lowercased())\(goal.isArchived ? " · archived" : "")")
                    .typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
            }
            Spacer(minLength: DesignSystem.Spacing.sm)
            moreMenu("Actions for \(goal.title)") {
                Button("Edit goal") { editGoal(goal) }
                Button(goal.isArchived ? "Restore goal" : "Archive goal") { toggleArchive(goal) }
            }
        }
        .padding(.vertical, 6)
        .formRowFrame()
    }

    private func moreMenu<Items: View>(_ label: String, @ViewBuilder items: () -> Items) -> some View {
        Menu { items() } label: {
            Icon(.more, size: DesignSystem.dense(20, mac: 16))
                .foregroundStyle(DesignSystem.Colors.ink2)
                .frame(width: DesignSystem.dense(44, mac: 28), height: DesignSystem.dense(36, mac: 28))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
    }

    // MARK: - Computed Properties

    private func cycleDurationText(_ cycle: JobSearchCycle) -> String {
        let end = cycle.endDate ?? Date()
        let days = max(1, Calendar.current.dateComponents([.day], from: cycle.startDate, to: end).day ?? 1)
        return "\(days) day\(days == 1 ? "" : "s")"
    }

    private func activeGoalCount(_ cycle: JobSearchCycle) -> Int {
        (cycle.goals ?? []).filter { !$0.isArchived }.count
    }

    private func applicationCount(for cycle: JobSearchCycle) -> Int {
        let direct = cycle.applications?.count ?? 0
        guard !cycle.isActive else { return direct }
        let originated = cycles
            .filter { $0.id != cycle.id }
            .flatMap { $0.applications ?? [] }
            .filter { $0.originCycle?.id == cycle.id }
            .count
        return direct + originated
    }

    private func cycleDateText(for cycle: JobSearchCycle) -> String {
        let start = cycle.startDate.formatted(date: .abbreviated, time: .omitted)
        if let endDate = cycle.endDate {
            return "\(start) \u{2013} \(endDate.formatted(date: .abbreviated, time: .omitted))"
        }
        return "Started \(start)"
    }

    // MARK: - Actions

    private func handleStartCycle() {
        let outgoing = activeCycle
        guard let newCycle = createCycle() else { return }

        if let outgoing, hasEligibleApps(in: outgoing) {
            importSourceCycle = outgoing
            importTargetCycle = newCycle
            selectedAppIDs = preSelectedAppIDs(from: outgoing)
            showImportPicker = true
        }
    }

    @discardableResult
    private func createCycle() -> JobSearchCycle? {
        do {
            let cycle = JobSearchCycle(
                name: newCycleName.trimmingCharacters(in: .whitespacesAndNewlines),
                startDate: newCycleStartDate,
                isActive: true
            )
            for existing in cycles where existing.isActive {
                existing.isActive = false
                existing.updateTimestamp()
            }
            modelContext.insert(cycle)
            try modelContext.save()
            newCycleName = ""
            newCycleStartDate = Date()
            return cycle
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func hasEligibleApps(in cycle: JobSearchCycle) -> Bool {
        (cycle.applications ?? []).contains { !isTerminalStatus($0.status) }
    }

    private func isTerminalStatus(_ status: ApplicationStatus) -> Bool {
        status == .rejected || status == .archived
    }

    private func preSelectedAppIDs(from cycle: JobSearchCycle) -> Set<UUID> {
        let eligible = (cycle.applications ?? []).filter { app in
            let s = app.status
            return s == .saved || s == .applied || s == .interviewing
        }
        return Set(eligible.map(\.id))
    }

    private func importApplications() {
        guard let target = importTargetCycle else { return }
        let allApps: [JobApplication]
        if let source = importSourceCycle {
            allApps = source.applications ?? []
        } else {
            allApps = cycles.flatMap { cycle in
                guard cycle.id != target.id else { return [JobApplication]() }
                return cycle.applications ?? []
            }
        }
        for app in allApps where selectedAppIDs.contains(app.id) {
            app.assignCycle(target)
        }
        do {
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
        resetImportState()
    }

    private func resetImportState() {
        showImportPicker = false
        importSourceCycle = nil
        importTargetCycle = nil
        selectedAppIDs = []
    }

    private func activate(_ cycle: JobSearchCycle) {
        do {
            try JobSearchCycleMigrationService.activate(cycle, in: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func end(_ cycle: JobSearchCycle) {
        do {
            cycle.end()
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteCycle(_ cycle: JobSearchCycle) {
        do {
            for app in (cycle.applications ?? []) {
                app.assignCycle(nil)
            }
            for goal in (cycle.goals ?? []) {
                modelContext.delete(goal)
            }
            modelContext.delete(cycle)
            try modelContext.save()
            cycleToDelete = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveGoal(for cycle: JobSearchCycle) {
        guard let target = Int(targetValue), target > 0 else { return }

        do {
            if let editingGoal {
                editingGoal.metric = selectedMetric
                editingGoal.cadence = selectedCadence
                editingGoal.targetValue = target
                editingGoal.updateTimestamp()
            } else {
                let goal = SearchGoal(
                    metric: selectedMetric,
                    cadence: selectedCadence,
                    targetValue: target,
                    cycle: cycle
                )
                modelContext.insert(goal)
            }

            cycle.updateTimestamp()
            try modelContext.save()
            resetGoalForm()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func editGoal(_ goal: SearchGoal) {
        editingGoal = goal
        selectedMetric = goal.metric
        selectedCadence = goal.cadence
        targetValue = String(goal.targetValue)
    }

    private func resetGoalForm() {
        editingGoal = nil
        selectedMetric = .applicationsSubmitted
        selectedCadence = .weekly
        targetValue = ""
    }

    private func toggleArchive(_ goal: SearchGoal) {
        do {
            if goal.isArchived {
                goal.unarchive()
            } else {
                goal.archive()
            }
            goal.cycle?.updateTimestamp()
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Application Import Picker

private struct ApplicationImportPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \JobSearchCycle.startDate, order: .reverse) private var allCycles: [JobSearchCycle]

    let targetCycle: JobSearchCycle?
    let sourceCycle: JobSearchCycle?
    @Binding var selectedAppIDs: Set<UUID>
    let onImport: () -> Void
    let onCancel: () -> Void

    @State private var selectedSourceID: UUID?

    private var isAdHocMode: Bool { sourceCycle == nil }

    private var sourceCycles: [JobSearchCycle] {
        allCycles.filter { $0.id != targetCycle?.id }
    }

    private var resolvedSource: JobSearchCycle? {
        if let sourceCycle { return sourceCycle }
        if let selectedSourceID {
            return allCycles.first { $0.id == selectedSourceID }
        }
        return nil
    }

    private var eligibleApps: [JobApplication] {
        let apps: [JobApplication]
        if let source = resolvedSource {
            apps = source.applications ?? []
        } else if isAdHocMode {
            apps = sourceCycles.flatMap { $0.applications ?? [] }
        } else {
            apps = []
        }
        return apps.filter { !isTerminal($0.status) }
    }

    private var statusGroups: [(status: ApplicationStatus, apps: [JobApplication])] {
        let order: [ApplicationStatus] = [.saved, .applied, .interviewing, .offered]
        var result: [(ApplicationStatus, [JobApplication])] = []

        for status in order {
            let matching = eligibleApps.filter { $0.status == status }
                .sorted { ($0.companyName, $0.role) < ($1.companyName, $1.role) }
            if !matching.isEmpty {
                result.append((status, matching))
            }
        }

        // Custom statuses
        let customApps = eligibleApps.filter {
            if case .custom = $0.status { return true }
            return false
        }.sorted { ($0.companyName, $0.role) < ($1.companyName, $1.role) }

        if !customApps.isEmpty {
            result.append((.custom("Other"), customApps))
        }

        return result
    }

    private func isTerminal(_ status: ApplicationStatus) -> Bool {
        status == .rejected || status == .archived
    }

    var body: some View {
        FormPage {
            if isAdHocMode {
                FormCard {
                    FormMenu(
                        label: "From",
                        selection: $selectedSourceID,
                        options: [(nil, "All cycles")] + sourceCycles.map { (Optional($0.id), $0.isActive ? "\($0.name) (current)" : $0.name) }
                    )
                }
            }
            if eligibleApps.isEmpty {
                emptyState
            } else {
                ForEach(statusGroups, id: \.status) { group in
                    statusGroupView(status: group.status, apps: group.apps)
                }
            }
        }
        .sheetFrame(
            "Import applications",
            detail: "They move to “\(targetCycle?.name ?? "this cycle")” and leave the cycle they were in.",
            note: "\(selectedAppIDs.count) of \(eligibleApps.count) selected. Rejected and archived ones are left out.",
            action: SheetAction(title: "Import (\(selectedAppIDs.count))", isEnabled: !selectedAppIDs.isEmpty) {
                onImport()
                dismiss()
            },
            onDismiss: {
                onCancel()
                dismiss()
            }
        )
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 520, idealHeight: 620)
        #endif
    }

    // MARK: - Content

    private func statusGroupView(status: ApplicationStatus, apps: [JobApplication]) -> some View {
        let allSelected = apps.allSatisfy { selectedAppIDs.contains($0.id) }
        return FormCard {
            FormRow("\(status.displayName) · \(apps.count)") {
                Button(allSelected ? "Deselect all" : "Select all") {
                    for app in apps {
                        if allSelected { selectedAppIDs.remove(app.id) } else { selectedAppIDs.insert(app.id) }
                    }
                }
                .buttonStyle(.ghost)
                .controlSize(.small)
            }
            ForEach(apps) { app in
                Hairline()
                applicationRow(app)
            }
        }
    }

    private func applicationRow(_ app: JobApplication) -> some View {
        let isSelected = selectedAppIDs.contains(app.id)
        return Button {
            if isSelected { selectedAppIDs.remove(app.id) } else { selectedAppIDs.insert(app.id) }
        } label: {
            HStack(spacing: DesignSystem.Spacing.ms) {
                CheckCircle(isOn: isSelected)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.role).typography(.body).fontWeight(.semibold).foregroundStyle(DesignSystem.Colors.ink)
                    Text(isAdHocMode && app.cycle != nil ? "\(app.companyName) · \(app.cycle?.name ?? "")" : app.companyName)
                        .typography(.caption).foregroundStyle(DesignSystem.Colors.ink3)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .formRowFrame()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var emptyState: some View {
        ApplicationStateLine(text: "There are no active applications to import from \(resolvedSource != nil ? "this cycle" : "other cycles").")
    }
}

#Preview {
    SearchCycleSheet()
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
