import SwiftUI
import SwiftData
import PipelineKit

// MARK: - Search Cycle Sheet

/// Cycles and goals, opened from the Insights header.
struct SearchCycleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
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
        NavigationStack {
            #if os(macOS)
            VStack(spacing: 0) {
                macHeader

                Divider().overlay(DesignSystem.Colors.line)

                ScrollView {
                    modalContent
                        .padding(24)
                }

                Divider().overlay(DesignSystem.Colors.line)

                macFooter
            }
            .frame(minWidth: 760, idealWidth: 820, minHeight: 650, idealHeight: 720)
            .background(DesignSystem.Colors.ground)
            #else
            ScrollView {
                modalContent
                    .padding(16)
            }
            .background(DesignSystem.Colors.ground.ignoresSafeArea())
            .navigationTitle("Cycles and goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #endif
        }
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

    // MARK: - Modal Content

    private var modalContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            heroCard
            newCycleCard
            if activeCycle != nil {
                goalsCard
            }
            allCyclesCard
        }
    }

    // MARK: - Hero Card

    private var heroCard: some View {
        HStack(alignment: .top, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.2 : 0.12))
                    .frame(width: 58, height: 58)

                Icon(.goal, size: 26)
                    .foregroundStyle(DesignSystem.Colors.ink)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    Text(activeCycle?.name ?? "No active cycle")
                        .typography(.headline)
                        .foregroundStyle(DesignSystem.Colors.ink)

                    statusTag(activeCycle != nil ? "Active" : "None", isOn: activeCycle != nil)
                }

                if let cycle = activeCycle {
                    Text("Started \(cycle.startDate.formatted(date: .abbreviated, time: .omitted)) \u{00B7} \(cycleDurationText(cycle)) \u{00B7} \(applicationCount(for: cycle)) applications \u{00B7} \(activeGoalCount(cycle)) goals")
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                } else {
                    Text("Start or activate a search cycle to begin tracking your job search progress.")
                        .typography(.footnote)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .appCard(cornerRadius: 18, elevated: true, shadow: false)
    }

    // MARK: - New Cycle Card

    private var newCycleCard: some View {
        sectionCard(
            title: "New cycle",
            icon: .add,
            description: "Start a new search cycle. The previous active cycle will be deactivated automatically."
        ) {
            #if os(macOS)
            let columns = [
                GridItem(.flexible(), spacing: 14, alignment: .top),
                GridItem(.flexible(), spacing: 14, alignment: .top)
            ]
            #else
            let columns = [GridItem(.flexible(), spacing: 14, alignment: .top)]
            #endif

            LazyVGrid(columns: columns, spacing: 14) {
                fieldSurface(title: "Cycle name", caption: "A memorable label for this search phase.") {
                    TextField("e.g. Q2 2026 Search", text: $newCycleName)
                        .textFieldStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .appInput()
                }

                fieldSurface(title: "Start date", caption: "When this search phase begins.") {
                    DatePicker("", selection: $newCycleStartDate, displayedComponents: .date)
                        .labelsHidden()
                        #if os(macOS)
                        .datePickerStyle(.compact)
                        #endif
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .appInput()
                }
            }

            if activeCycle != nil {
                banner(
                    text: "Starting a new cycle will deactivate \"\(activeCycle!.name)\". You\u{2019}ll be able to carry over in-progress applications.",
                    icon: .warning,
                    tint: DesignSystem.Colors.warning
                )
            }

            HStack {
                Spacer()
                Button("Start cycle") { handleStartCycle() }
                    .buttonStyle(.ink)
                    .controlSize(.large)
                    .disabled(newCycleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Goals Card

    private var goalsCard: some View {
        sectionCard(
            title: editingGoal == nil ? "Goals" : "Edit goal",
            icon: .goal,
            description: "Set weekly or monthly targets for the active cycle to keep your search accountable."
        ) {
            #if os(macOS)
            let columns = [
                GridItem(.flexible(), spacing: 14, alignment: .top),
                GridItem(.flexible(), spacing: 14, alignment: .top),
                GridItem(.flexible(), spacing: 14, alignment: .top)
            ]
            #else
            let columns = [GridItem(.flexible(), spacing: 14, alignment: .top)]
            #endif

            LazyVGrid(columns: columns, spacing: 14) {
                fieldSurface(title: "Metric") {
                    Picker("", selection: $selectedMetric) {
                        ForEach(SearchGoalMetric.allCases) { metric in
                            Label(metric.displayName, systemImage: metric.icon).tag(metric)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appInput()
                }

                fieldSurface(title: "Cadence") {
                    Picker("", selection: $selectedCadence) {
                        ForEach(SearchGoalCadence.allCases) { cadence in
                            Text(cadence.displayName).tag(cadence)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appInput()
                }

                fieldSurface(title: "Target") {
                    TextField("e.g. 10", text: $targetValue)
                        .textFieldStyle(.plain)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .appInput()
                }
            }

            HStack {
                if editingGoal != nil {
                    Button("Cancel edit") { resetGoalForm() }
                        .buttonStyle(.quiet)
                        .controlSize(.regular)
                }
                Spacer()
                Button(editingGoal == nil ? "Add goal" : "Update goal") {
                    if let cycle = activeCycle {
                        saveGoal(for: cycle)
                    }
                }
                .buttonStyle(.ink)
                .controlSize(.regular)
                .disabled(Int(targetValue) == nil || (Int(targetValue) ?? 0) <= 0)
            }

            if let cycle = activeCycle, !cycle.sortedGoals.isEmpty {
                Divider().overlay(DesignSystem.Colors.line)

                ForEach(cycle.sortedGoals) { goal in
                    goalRow(goal)
                }
            }
        }
    }

    // MARK: - All Cycles Card

    private var allCyclesCard: some View {
        sectionCard(
            title: "All cycles",
            icon: .history,
            description: "Your search history. Activate a past cycle or remove cycles you no longer need."
        ) {
            if cycles.isEmpty {
                banner(
                    text: "No cycles yet. Create your first cycle above to start tracking your job search.",
                    icon: .tip,
                    tint: DesignSystem.Colors.ink2
                )
            } else {
                ForEach(cycles) { cycle in
                    cycleRow(cycle)
                }
            }
        }
    }

    // MARK: - Row Views

    private func cycleRow(_ cycle: JobSearchCycle) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(cycle.isActive ? DesignSystem.Colors.ink : DesignSystem.Colors.line2)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 3) {
                Text(cycle.name)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink)
                Text(cycleDateText(for: cycle))
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
                #if os(iOS)
                // A phone row has no room beside the name for the count and state.
                HStack(spacing: 8) {
                    cycleState(cycle)
                    cycleCount(cycle)
                }
                .padding(.top, 2)
                #endif
            }
            .layoutPriority(1)

            Spacer(minLength: 0)

            #if os(macOS)
            cycleCount(cycle)
            cycleState(cycle)
            #endif

            HStack(spacing: 6) {
                if !cycle.isActive {
                    Button {
                        activate(cycle)
                    } label: {
                        Icon(.start, size: 13)
                            .foregroundStyle(DesignSystem.Colors.ink)
                            .frame(width: 28, height: 28)
                            .background(
                                Circle()
                                    .fill(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.18 : 0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .fastTooltip("Activate this cycle")
                    .interactiveHandCursor()
                }

                if cycle.isActive {
                    Button {
                        end(cycle)
                    } label: {
                        Icon(.stop, size: 13)
                            .foregroundStyle(DesignSystem.Colors.ink)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(DesignSystem.Colors.surface))
                    }
                    .buttonStyle(.plain)
                    .fastTooltip("End this cycle")
                    .interactiveHandCursor()
                }

                Button {
                    importTargetCycle = cycle
                    importSourceCycle = nil
                    selectedAppIDs = []
                    showImportPicker = true
                } label: {
                    Icon(.download, size: 13)
                        .foregroundStyle(DesignSystem.Colors.ink)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.18 : 0.12))
                        )
                }
                .buttonStyle(.plain)
                .fastTooltip("Import applications")
                .accessibilityLabel("Import applications")
                .interactiveHandCursor()

                Button {
                    cycleToDelete = cycle
                    showDeleteConfirmation = true
                } label: {
                    Icon(.delete, size: 13)
                        .foregroundStyle(DesignSystem.Colors.destructive)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(DesignSystem.Colors.destructive.opacity(colorScheme == .dark ? 0.18 : 0.12))
                        )
                }
                .buttonStyle(.plain)
                .fastTooltip("Delete this cycle")
                .interactiveHandCursor()
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DesignSystem.Colors.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    cycle.isActive ? DesignSystem.Colors.ink : DesignSystem.Colors.line,
                    lineWidth: cycle.isActive ? 1.5 : 1
                )
        )
    }

    private func goalRow(_ goal: SearchGoal) -> some View {
        HStack(spacing: 12) {
            Image(systemName: goal.metric.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(goal.isArchived ? DesignSystem.Colors.ink2 : DesignSystem.Colors.ink)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(goal.title)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(goal.isArchived ? DesignSystem.Colors.ink3 : DesignSystem.Colors.ink)
                Text("\(goal.targetValue) per \(goal.cadence.displayName.lowercased())")
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
            }

            Spacer()

            if goal.isArchived {
                statusTag("Archived", isOn: false)
            }

            Button {
                editGoal(goal)
            } label: {
                Icon(.edit, size: 14)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(DesignSystem.Colors.inset))
            }
            .buttonStyle(.plain)
            .fastTooltip("Edit goal")
            .interactiveHandCursor()

            Button {
                toggleArchive(goal)
            } label: {
                Icon(goal.isArchived ? .history : .archive, size: 14)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(DesignSystem.Colors.inset))
            }
            .buttonStyle(.plain)
            .fastTooltip(goal.isArchived ? "Restore goal" : "Archive goal")
            .interactiveHandCursor()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DesignSystem.Colors.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(DesignSystem.Colors.line, lineWidth: 1)
        )
    }

    // MARK: - macOS Header & Footer

    #if os(macOS)
    private var macHeader: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Cycles and goals")
                    .typography(.headline)
                    .foregroundStyle(DesignSystem.Colors.ink)

                Text("Manage cycles and goals for your job search")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Icon(.close, size: 14)
                    .foregroundColor(DesignSystem.Colors.ink2)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(DesignSystem.Colors.inset)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var macFooter: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Icon(.goal, size: 16)
                    .foregroundStyle(DesignSystem.Colors.ink)

                Text(activeCycle != nil ? "Active: \(activeCycle!.name)" : "No active cycle")
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
            }

            Spacer()

            Button("Done") { dismiss() }
                .buttonStyle(.quiet)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }
    #endif

    // MARK: - Helpers

    private func sectionCard<Content: View>(
        title: String,
        icon: AppIcon,
        description: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Icon(icon, size: 18)
                    Text(title).typography(.headline)
                }
                .foregroundStyle(DesignSystem.Colors.ink)
                .accessibilityAddTraits(.isHeader)

                Text(description)
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: 16, elevated: true, shadow: false)
    }

    private func fieldSurface<Content: View>(
        title: String,
        caption: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .typography(.caption)
                .foregroundStyle(DesignSystem.Colors.ink3)

            content()

            if let caption {
                Text(caption)
                    .typography(.caption)
                    .foregroundColor(DesignSystem.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DesignSystem.Colors.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(DesignSystem.Colors.line, lineWidth: 1)
        )
    }

    private func banner(text: String, icon: AppIcon, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(icon, size: 16)
                .foregroundStyle(tint)
                .frame(width: 20, alignment: .center)

            Text(text)
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(colorScheme == .dark ? 0.10 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(colorScheme == .dark ? 0.25 : 0.15), lineWidth: 1)
        )
    }

    private func cycleCount(_ cycle: JobSearchCycle) -> some View {
        HStack(spacing: 4) {
            Icon(.resume, size: 12)
                .foregroundStyle(DesignSystem.Colors.ink3)
            Text("\(applicationCount(for: cycle))")
                .typography(.caption)
                .monospacedDigit()
                .foregroundStyle(DesignSystem.Colors.ink2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(applicationCount(for: cycle)) applications")
    }

    private func cycleState(_ cycle: JobSearchCycle) -> some View {
        statusTag(cycle.isActive ? "Active" : (cycle.endDate != nil ? "Ended" : "Inactive"), isOn: cycle.isActive)
    }

    /// Sentence-case state tag: ink when on, inset otherwise.
    private func statusTag(_ text: String, isOn: Bool) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(isOn ? DesignSystem.Colors.onInk : DesignSystem.Colors.ink2)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule(style: .continuous).fill(isOn ? DesignSystem.Colors.ink : DesignSystem.Colors.inset))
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
    @Environment(\.colorScheme) private var colorScheme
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
        #if os(macOS)
        VStack(spacing: 0) {
            macHeader

            Divider().overlay(DesignSystem.Colors.line)

            ScrollView {
                pickerContent
                    .padding(24)
            }

            Divider().overlay(DesignSystem.Colors.line)

            macFooter
        }
        .frame(minWidth: 680, idealWidth: 740, minHeight: 520, idealHeight: 620)
        .background(DesignSystem.Colors.ground)
        #else
        NavigationStack {
            ScrollView {
                pickerContent
                    .padding(16)
            }
            .background(DesignSystem.Colors.ground.ignoresSafeArea())
            .navigationTitle("Import applications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import (\(selectedAppIDs.count))") {
                        onImport()
                        dismiss()
                    }
                    .disabled(selectedAppIDs.isEmpty)
                }
            }
        }
        #endif
    }

    // MARK: - Content

    private var pickerContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            moveBanner

            if isAdHocMode {
                sourceFilterCard
            }

            if eligibleApps.isEmpty {
                emptyState
            } else {
                applicationListCard
            }
        }
    }

    private var moveBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Icon(.copy, size: 14)
                .foregroundColor(DesignSystem.Colors.ink)
                .frame(width: 20, alignment: .center)

            Text("Selected applications will be **moved** to \"\(targetCycle?.name ?? "the target cycle")\". They will no longer appear in their source cycle.")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.10 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.25 : 0.15), lineWidth: 1)
        )
    }

    private var sourceFilterCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                AppLabel("Source", icon: .funnel)
                    .typography(.headline)

                Text("Choose which cycle to import applications from, or browse all.")
                    .typography(.body)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }

            Picker("", selection: $selectedSourceID) {
                Text("All cycles").tag(nil as UUID?)
                ForEach(sourceCycles) { cycle in
                    HStack {
                        Text(cycle.name)
                        if cycle.isActive {
                            Text("(Active)")
                        }
                    }.tag(cycle.id as UUID?)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appInput()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: 16, elevated: true, shadow: false)
    }

    private var applicationListCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                AppLabel("Applications", icon: .copy)
                    .typography(.headline)

                Text("\(eligibleApps.count) eligible application\(eligibleApps.count == 1 ? "" : "s"). Rejected and archived applications are excluded.")
                    .typography(.body)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }

            ForEach(statusGroups, id: \.status) { group in
                statusGroupView(status: group.status, apps: group.apps)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: 16, elevated: true, shadow: false)
    }

    private func statusGroupView(status: ApplicationStatus, apps: [JobApplication]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                StatusBadge(status: status, showIcon: true, size: .small)

                Text("\(apps.count)")
                    .typography(.caption).fontWeight(.semibold)
                    .foregroundColor(DesignSystem.Colors.ink2)

                Spacer()

                let allSelected = apps.allSatisfy { selectedAppIDs.contains($0.id) }
                Button(allSelected ? "Deselect all" : "Select all") {
                    if allSelected {
                        for app in apps { selectedAppIDs.remove(app.id) }
                    } else {
                        for app in apps { selectedAppIDs.insert(app.id) }
                    }
                }
                .typography(.caption).fontWeight(.medium)
                .foregroundColor(DesignSystem.Colors.ink)
                .buttonStyle(.plain)
                .interactiveHandCursor()
            }

            ForEach(apps) { app in
                applicationRow(app)
            }
        }
    }

    private func applicationRow(_ app: JobApplication) -> some View {
        let isSelected = selectedAppIDs.contains(app.id)

        return Button {
            if isSelected {
                selectedAppIDs.remove(app.id)
            } else {
                selectedAppIDs.insert(app.id)
            }
        } label: {
            HStack(spacing: 12) {
                CheckCircle(isOn: isSelected)

                CompanyAvatar(
                    companyName: app.companyName,
                    logoURL: app.googleS2FaviconURL(size: 64)?.absoluteString,
                    size: 34,
                    cornerRadius: 8
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(app.role)
                        .typography(.body).fontWeight(.medium)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(app.companyName)
                        .typography(.caption)
                        .foregroundColor(DesignSystem.Colors.ink2)
                        .lineLimit(1)
                }

                Spacer()

                if isAdHocMode, let cycleName = app.cycle?.name {
                    Text(cycleName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DesignSystem.Colors.ink2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(DesignSystem.Colors.ink2.opacity(colorScheme == .dark ? 0.14 : 0.08))
                        )
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected
                        ? DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.10 : 0.05)
                        : Color.clear
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isSelected
                            ? DesignSystem.Colors.ink.opacity(colorScheme == .dark ? 0.30 : 0.20)
                            : DesignSystem.Colors.line,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .interactiveHandCursor()
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Icon(.inbox, size: 16)
                .typography(.title)
                .foregroundColor(DesignSystem.Colors.ink2)

            Text("No eligible applications")
                .typography(.body).fontWeight(.medium)

            Text("There are no active applications to import from \(resolvedSource != nil ? "this cycle" : "other cycles").")
                .typography(.caption)
                .foregroundColor(DesignSystem.Colors.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
        .appCard(cornerRadius: 16, elevated: true, shadow: false)
    }

    // MARK: - macOS Header & Footer

    #if os(macOS)
    private var macHeader: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import applications")
                    .typography(.headline)

                Text("Select applications to move into \"\(targetCycle?.name ?? "cycle")\"")
                    .typography(.body)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }

            Spacer()

            Button {
                onCancel()
                dismiss()
            } label: {
                Icon(.close, size: 14)
                    .foregroundColor(DesignSystem.Colors.ink2)
                    .frame(width: 30, height: 30)
                    .background(
                        Circle()
                            .fill(DesignSystem.Colors.inset)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var macFooter: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Icon(.success, size: 16)
                    .foregroundColor(DesignSystem.Colors.ink)

                Text("\(selectedAppIDs.count) of \(eligibleApps.count) selected")
                    .typography(.body)
                    .foregroundColor(DesignSystem.Colors.ink2)
            }

            Spacer()

            Button("Cancel") {
                onCancel()
                dismiss()
            }
            .buttonStyle(.quiet)
            .controlSize(.large)

            Button("Import \(selectedAppIDs.count) application\(selectedAppIDs.count == 1 ? "" : "s")") {
                onImport()
                dismiss()
            }
            .buttonStyle(.ink)
            .controlSize(.large)
            .disabled(selectedAppIDs.isEmpty)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }
    #endif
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
