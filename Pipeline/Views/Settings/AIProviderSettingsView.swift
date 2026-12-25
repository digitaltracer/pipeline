import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// AI providers pane: a model for each job, one that stands in, and the saved keys. Without a key it offers the providers.
struct AIProviderSettingsView: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var sheet: AIProviderSheet?
    @State private var removing: AIConnection?
    @State private var problem: String?
    @State private var showingSpend = false
    @Query private var recentUsage: [AIUsageRecord]

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        let start = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        _recentUsage = Query(filter: #Predicate { $0.finishedAt >= start })
    }

    private var setup: AISetup { viewModel.aiSetup }

    var body: some View {
        #if os(macOS)
        // The Settings window has no navigation stack, so the page swaps in place.
        if showingSpend {
            CostCenterView(connections: setup.connections) { showingSpend = false }
        } else {
            page
        }
        #else
        page.navigationDestination(isPresented: $showingSpend) { CostCenterView(connections: setup.connections) }
        #endif
    }

    private var page: some View {
        SettingsPage(title: "AI providers", subtitle: subtitle) {
            if let error = viewModel.aiSetupError {
                SettingsStatusLine(text: error, failed: true)
            } else if setup.connections.isEmpty {
                AIProviderStart { sheet = .add($0) }
                if !recentUsage.isEmpty { SettingsSection("Spend") { spendRow } }
            } else {
                jobs
                keys
            }
            if let problem { SettingsStatusLine(text: problem, failed: true) }
        }
        .task { await viewModel.refreshModelLists() }
        // A model carried over from an earlier version has never been tried.
        .task { await viewModel.checkResearchModels() }
        .onChange(of: setup) { old, _ in checkNewChoices(from: old) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add(let provider): AIConnectionSheet(viewModel: viewModel, provider: provider)
            case .edit(let connection): AIConnectionSheet(viewModel: viewModel, editing: connection)
            case .pick(let slot): AIModelPicker(setup: setup, slot: slot) { choose($0, for: slot) }
            }
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "this key")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                guard let removing else { return }
                do {
                    try viewModel.removeAIConnection(removing)
                    problem = nil
                } catch {
                    problem = "Could not remove the key: \(error.localizedDescription)"
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removalMessage)
        }
    }

    private var subtitle: String? {
        if setup.connections.isEmpty { return "Pipeline needs one to read postings, score matches and write drafts." }
        return DS.dense(nil, mac: "Choose which model does each job.")
    }

    private var removalMessage: String {
        guard let removing else { return "" }
        let jobs = setup.jobs(using: removing.id).map(\.title)
        guard !jobs.isEmpty else { return "The key is deleted from this device's Keychain." }
        return "The key is deleted from this device's Keychain. \(jobs.formatted(.list(type: .and))) will need another model."
    }

    private func choose(_ choice: AIModelChoice?, for slot: AISlot) {
        switch slot {
        case .job(let job): viewModel.chooseAIModel(choice, for: job)
        case .backup: viewModel.chooseAIBackup(choice)
        }
        if let choice { check(choice, for: slot) }
    }

    private var jobs: some View {
        SettingsSection("Jobs", footer: "The stand-in is asked when a key is rejected or over its limit, or its service or model is unavailable.") {
            ForEach(Array(AISlot.all.enumerated()), id: \.element) { index, slot in
                if index > 0 { Hairline() }
                AISlotRow(setup: setup, slot: slot, onChoose: { choose($0, for: slot) }, onPick: { sheet = .pick(slot) })
                if let choice = slot.choice(in: setup), let connection = setup.connection(choice.connectionID) {
                    AICheckNote(
                        slot: slot, model: choice.model, keyName: connection.name, searchesWeb: setup.searchesWeb(choice),
                        states: slot.checks.map { ($0, viewModel.aiChecks[AIModelTask(choice: choice, kind: $0)]) },
                        onCheck: { check(choice, for: slot) }
                    )
                }
            }
        }
    }

    private func check(_ choice: AIModelChoice, for slot: AISlot) {
        for kind in slot.checks { Task { await viewModel.check(choice, kind) } }
    }

    /// A new first key takes every job at once, so its model shows what it can do.
    private func checkNewChoices(from old: AISetup) {
        guard old.connections.isEmpty, let choice = setup.choice(for: .research) else { return }
        for kind in [AIModelTask.Kind.answer, .search] { Task { await viewModel.check(choice, kind) } }
    }

    private func spent(on connection: AIConnection) -> Double {
        let owner = SpendKeys(connections: setup.connections)
        return recentUsage.filter { owner.connection(for: $0)?.id == connection.id }.reduce(0) { $0 + ($1.totalCostUSD ?? 0) }
    }

    private var spendRow: some View {
        Button { showingSpend = true } label: {
            SettingsRow {
                Text("\(SpendFormat.usd(recentUsage.reduce(0) { $0 + ($1.totalCostUSD ?? 0) })) in the last 30 days")
                    .foregroundStyle(DS.Colors.ink2)
                    .monospacedDigit()
                Spacer(minLength: DS.Spacing.sm)
                Text("See AI spend").fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Icon(.forward, size: 14).foregroundStyle(DS.Colors.ink3)
            }
            .typography(.body)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .interactiveHandCursor()
        .accessibilityIdentifier("ai-spend")
    }

    private var keys: some View {
        SettingsSection("Saved keys", footer: "Keys stay in this device's Keychain.") {
            Button { sheet = .add(nil) } label: {
                HStack(spacing: 6) {
                    Icon(.add, size: 13)
                    Text("Add provider")
                }
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .accessibilityIdentifier("ai-add-provider")
        } content: {
            ForEach(Array(setup.connections.enumerated()), id: \.element.id) { index, connection in
                if index > 0 { Hairline() }
                AIConnectionRow(
                    connection: connection,
                    spent: spent(on: connection),
                    isRefreshing: viewModel.refreshingConnections.contains(connection.id),
                    error: viewModel.modelListErrors[connection.id],
                    onEdit: { sheet = .edit(connection) },
                    onRefresh: { Task { await viewModel.refreshModelLists(of: [connection], force: true) } },
                    onRemove: { removing = connection }
                )
            }
            Hairline()
            spendRow
        }
    }
}

private enum AIProviderSheet: Identifiable {
    case add(AIProvider?), edit(AIConnection), pick(AISlot)

    var id: String {
        switch self {
        case .add(let provider): "add-\(provider?.providerID ?? "")"
        case .edit(let connection): "edit-\(connection.id)"
        case .pick(let slot): "pick-\(slot.title)"
        }
    }
}

/// A place a model can be chosen for: one of the jobs, or the one that stands in.
enum AISlot: Hashable {
    case job(AIJob), backup

    static let all: [AISlot] = AIJob.allCases.map(AISlot.job) + [.backup]

    var title: String {
        switch self {
        case .job(let job): job.title
        case .backup: "If one of these fails"
        }
    }

    var detail: String {
        switch self {
        case .job(let job): job.detail
        case .backup: "This model stands in"
        }
    }

    var icon: AppIcon {
        switch self {
        case .job(let job): job.icon
        case .backup: .standIn
        }
    }

    /// What a model has to show before it can be relied on here.
    var checks: [AIModelTask.Kind] {
        switch self {
        case .job(.research): [.search]
        case .job: [.answer]
        case .backup: [.answer, .search]
        }
    }

    func choice(in setup: AISetup) -> AIModelChoice? {
        switch self {
        case .job(let job): setup.choice(for: job)
        case .backup: setup.backup
        }
    }

    func problem(in setup: AISetup) -> String? {
        guard let choice = choice(in: setup), let connection = setup.connection(choice.connectionID) else {
            return self == .backup ? nil : "Not set, so these features are off."
        }
        if connection.hasDropped(choice.model) { return "No longer offered. Choose another model." }
        return nil
    }
}

// MARK: - Rows

private struct AISlotRow: View {
    let setup: AISetup
    let slot: AISlot
    let onChoose: (AIModelChoice?) -> Void
    let onPick: () -> Void

    private var choice: AIModelChoice? { slot.choice(in: setup) }
    private var model: String { choice?.model ?? (slot == .backup ? "None" : "Choose a model") }
    private var source: String? { choice.flatMap { setup.connection($0.connectionID)?.name } }

    var body: some View {
        #if os(macOS)
        SettingsRow {
            icon
            label(slot.detail)
            Menu { menu } label: { menuLabel }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .frame(width: 226)
                .accessibilityLabel("\(slot.title): \(model)")
                .accessibilityIdentifier("ai-slot-\(slot.title)")
        }
        #else
        Button(action: onPick) {
            SettingsRow {
                icon
                label([model, source].compactMap { $0 }.joined(separator: " · "))
                Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ai-slot-\(slot.title)")
        #endif
    }

    private var icon: some View {
        Icon(slot.icon, size: DS.dense(24, mac: 20)).foregroundStyle(DS.Colors.ink2)
    }

    private func label(_ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(slot.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
            Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(DS.dense(1, mac: 2))
            if let problem = slot.problem(in: setup) {
                Text(problem).typography(.footnote).foregroundStyle(DS.Colors.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    #if os(macOS)
    private var menuLabel: some View {
        HStack(spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model).typography(.body).fontWeight(.medium).foregroundStyle(choice == nil ? DS.Colors.ink2 : DS.Colors.ink).lineLimit(1).truncationMode(.middle)
                if let source { Text(source).typography(.caption).foregroundStyle(DS.Colors.ink3).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Icon(.expand, size: 12).foregroundStyle(DS.Colors.ink3)
        }
        .padding(.horizontal, 11)
        .frame(height: 42)
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var menu: some View {
        let connections = setup.connections
        if slot == .backup {
            Button("None") { onChoose(nil) }
            Divider()
        }
        ForEach(connections) { connection in
            if connections.count == 1 { models(of: connection) } else { Menu(connection.name) { models(of: connection) } }
        }
    }

    private func models(of connection: AIConnection) -> some View {
        ForEach(connection.offeredModels, id: \.self) { model in
            let option = AIModelChoice(connectionID: connection.id, model: model)
            Toggle(model, isOn: Binding(get: { choice == option }, set: { _ in onChoose(option) }))
        }
    }
    #endif
}

/// Shown while a slot's model is being checked, and afterwards only if it can't do the work.
private struct AICheckNote: View {
    let slot: AISlot
    let model: String
    let keyName: String
    let searchesWeb: Bool?
    let states: [(kind: AIModelTask.Kind, state: AICheckState?)]
    let onCheck: () -> Void

    private enum Tone { case busy, neutral, bad }

    private var note: (tone: Tone, text: String)? {
        for (kind, state) in states where state == .running {
            return (.busy, kind == .search ? "Asking \(model) to search the web…" : "Checking \(model)…")
        }
        for (kind, state) in states {
            guard case .failed(let reason) = state else { continue }
            if kind == .answer { return (.bad, "\(model) didn't answer through \(keyName). \(reason)") }
            if searchesWeb == nil { return (.bad, "Couldn't check whether \(model) can search the web. \(reason)") }
            return slot == .backup ? backupCannotSearch : (.bad, "\(model) can't search the web through \(keyName). \(reason)")
        }
        if searchesWeb == false {
            if slot == .backup { return backupCannotSearch }
            if slot == .job(.research) { return (.bad, "\(model) couldn't search the web through \(keyName) when it was checked.") }
        }
        return nil
    }

    private var backupCannotSearch: (Tone, String) { (.neutral, "It answers but can't search the web, so it won't stand in for Web research.") }

    var body: some View {
        if let note {
            HStack(alignment: .center, spacing: DS.Spacing.sm) {
                if note.tone == .busy { ProgressView().controlSize(.small) }
                Text(note.text)
                    .typography(.footnote)
                    .foregroundStyle(note.tone == .bad ? DS.Colors.warning : DS.Colors.ink2)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("ai-check-\(slot.title)")
                if note.tone == .bad {
                    Button("Check again", action: onCheck)
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                        .fixedSize()
                }
            }
            // Under the row's text, past its icon.
            .padding(.leading, DS.dense(52, mac: 46))
            .padding(.trailing, DS.dense(DS.Spacing.md, mac: 14))
            .padding(.bottom, DS.dense(14, mac: 12))
        }
    }
}

private struct AIConnectionRow: View {
    let connection: AIConnection
    /// In the last 30 days.
    let spent: Double
    let isRefreshing: Bool
    let error: String?
    let onEdit: () -> Void
    let onRefresh: () -> Void
    let onRemove: () -> Void

    var body: some View {
        SettingsRow {
            Avatar(name: connection.name, size: .small)
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.name).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
                Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1).truncationMode(.middle)
                if let error {
                    Text("Models not updated: \(error)").typography(.footnote).foregroundStyle(DS.Colors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isRefreshing {
                ProgressView().controlSize(.small)
            } else {
                Text(SpendFormat.usd(spent))
                    .typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).monospacedDigit().fixedSize()
                    .accessibilityLabel("\(SpendFormat.usd(spent)) in the last 30 days")
            }
            Menu {
                Button("Edit or replace key", action: onEdit)
                Button("Check for new models", action: onRefresh)
                Divider()
                Button("Remove", role: .destructive, action: onRemove)
            } label: {
                Icon(.more, size: 20).foregroundStyle(DS.Colors.ink2)
                    .frame(width: DS.dense(36, mac: 28), height: DS.dense(44, mac: 28))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.trailing, -6)
            .accessibilityLabel("More for \(connection.name)")
        }
    }

    private var detail: String {
        let address = connection.address.replacingOccurrences(of: "https://", with: "")
        let key = "key ending \(connection.keyEnding)"
        let models = connection.models.isEmpty ? "" : (connection.models.count == 1 ? " · 1 model" : " · \(connection.models.count) models")
        return (address.isEmpty || address == connection.name ? key.prefix(1).uppercased() + key.dropFirst() : "\(address) · \(key)") + models
    }
}

/// The providers, shown only while no key is saved.
private struct AIProviderStart: View {
    let onChoose: (AIProvider) -> Void

    var body: some View {
        SettingsSection("Choose a provider to add", footer: "You need a key of your own. It stays in this device's Keychain.") {
            ForEach(Array(AIProvider.allCases.enumerated()), id: \.element) { index, provider in
                if index > 0 { Hairline() }
                Button { onChoose(provider) } label: {
                    SettingsRow {
                        Avatar(name: provider.rawValue)
                        SettingsLabel(title: provider.rawValue, subtitle: provider.offer)
                        Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ai-provider-\(provider.providerID)")
            }
        }
    }
}

private extension AIProvider {
    var offer: String {
        switch self {
        case .openAI: "GPT models"
        case .anthropic: "Claude models"
        case .gemini: "Gemini models"
        case .custom: "Your own address, such as a proxy or gateway"
        }
    }
}
