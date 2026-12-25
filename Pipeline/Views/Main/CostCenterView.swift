import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// AI spend, opened from AI providers: what AI calls cost, by provider and key, by feature and by model.
struct CostCenterView: View {
    let connections: [AIConnection]
    var onBack: (() -> Void)?
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \JobApplication.updatedAt, order: .reverse) private var applications: [JobApplication]
    @Query(sort: \CompanyProfile.updatedAt, order: .reverse) private var companies: [CompanyProfile]
    @Query(sort: \AIUsageRecord.finishedAt, order: .reverse) private var usageRecords: [AIUsageRecord]

    @State private var selectedWindow: SpendWindow = .thirtyDays
    @State private var actionError: String?
    @State private var showingPrices = false
    @State private var showingLog = false
    @State private var openMenu: PeriodMenu?

    private enum PeriodMenu: Hashable { case period }

    private var filteredRecords: [AIUsageRecord] {
        guard let cutoff = selectedWindow.cutoffDate else { return usageRecords }
        return usageRecords.filter { $0.finishedAt >= cutoff }
    }

    var body: some View {
        let records = filteredRecords
        let summary = SpendSummary(records: records, connections: connections)
        SettingsPage(title: "AI spend", parent: "AI providers", onBack: onBack, accessory: AnyView(periodButton)) {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                DeferredSection { SpendTotal(summary: summary, window: selectedWindow) }
                Hairline()
                DeferredSection { SpendProviders(rows: summary.providers, window: selectedWindow) }
                Hairline()
                DeferredSection { SpendFeatures(rows: summary.features, window: selectedWindow) }
                Hairline()
                DeferredSection { SpendModels(rows: summary.models, unpricedKeys: summary.unpricedModelKeys, window: selectedWindow) }
                Hairline()
                DeferredSection {
                    SpendRecentCalls(
                        records: Array(records.prefix(5)),
                        total: records.count,
                        window: selectedWindow,
                        context: contextLabel,
                        onSeeAll: { showingLog = true }
                    )
                }
                DeferredSection {
                    SpendPrices(missing: summary.missingPrice) { showingPrices = true }
                        .padding(.top, 6)
                }
            }
        }
        .popMenu($openMenu) { _ in
            SpendWindow.allCases.map { window in
                PopMenuItem(title: window.title, isOn: selectedWindow == window) { selectedWindow = window }
            }
        }
        .onAppear {
            do {
                try AIUsageLedgerService.seedDefaultRatesIfNeeded(in: modelContext)
                _ = try AIUsageLedgerService.backfillMissingCostsIfNeeded(in: modelContext)
            } catch {
                actionError = error.localizedDescription
            }
        }
        .sheet(isPresented: $showingPrices) {
            PriceTableSheet()
        }
        .sheet(isPresented: $showingLog) {
            UsageLogSheet(records: filteredRecords, window: selectedWindow, context: contextLabel)
        }
        .alert("AI Spend Error", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Unknown error")
        }
    }

    private var periodButton: some View {
        PopMenuButton(title: selectedWindow.title, label: "Period", isSet: true, isOpen: openMenu != nil) {
            openMenu = openMenu == nil ? .period : nil
        }
        .popMenuAnchor(PeriodMenu.period)
        .accessibilityIdentifier("spend-period")
    }

    /// The company a call was for, if any.
    private func contextLabel(for record: AIUsageRecord) -> String? {
        if let companyID = record.companyID, let company = companies.first(where: { $0.id == companyID }) {
            return company.name
        }
        if let applicationID = record.applicationID, let application = applications.first(where: { $0.id == applicationID }) {
            return application.companyName
        }
        return nil
    }
}

// MARK: - Model

enum SpendWindow: String, CaseIterable, Identifiable {
    case sevenDays, fourteenDays, thirtyDays, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sevenDays: "Last 7 days"
        case .fourteenDays: "Last 14 days"
        case .thirtyDays: "Last 30 days"
        case .all: "All time"
        }
    }

    /// Ends a sentence: "spent on AI in the last 30 days."
    var phrase: String {
        switch self {
        case .sevenDays: "in the last 7 days"
        case .fourteenDays: "in the last 14 days"
        case .thirtyDays: "in the last 30 days"
        case .all: "so far"
        }
    }

    var cutoffDate: Date? {
        let days: Int? = switch self {
        case .sevenDays: 7
        case .fourteenDays: 14
        case .thirtyDays: 30
        case .all: nil
        }
        return days.flatMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }
    }
}

private struct SpendRow: Identifiable {
    let id: String
    let label: String
    var provider = ""
    var runs = 0
    var tokens = 0
    var cost = 0.0
}

/// What one provider cost, and each saved key under it.
private struct SpendProvider: Identifiable {
    struct Key: Identifiable {
        let id: String
        let name: String
        /// Nil for calls made before keys were recorded.
        let ending: String?
        var cost: Double
    }

    let id: String
    let label: String
    let cost: Double
    let keys: [Key]
}

/// Which saved key a call belongs to. Calls from before keys were recorded go to a provider's only key, if it has just one.
struct SpendKeys {
    let connections: [AIConnection]

    func connection(for record: AIUsageRecord) -> AIConnection? {
        let sameProvider = connections.filter { $0.providerID.caseInsensitiveCompare(record.providerID) == .orderedSame }
        if let ending = record.keyEnding { return sameProvider.first { $0.keyEnding == ending } }
        return sameProvider.count == 1 ? sameProvider[0] : nil
    }
}

private struct SpendSummary {
    let calls: Int
    let tokens: Int
    let cost: Double
    let providers: [SpendProvider]
    let features: [SpendRow]
    let models: [SpendRow]
    let unpricedModelKeys: Set<String>
    let missingPrice: (models: [String], calls: Int)?

    init(records: [AIUsageRecord], connections: [AIConnection]) {
        calls = records.count
        tokens = records.reduce(0) { $0 + ($1.totalTokens ?? 0) }
        cost = records.reduce(0) { $0 + ($1.totalCostUSD ?? 0) }

        func group(_ key: (AIUsageRecord) -> String, _ make: (AIUsageRecord) -> SpendRow) -> [SpendRow] {
            var rows: [String: SpendRow] = [:]
            for record in records {
                let id = key(record)
                var row = rows[id] ?? make(record)
                row.runs += 1
                row.tokens += record.totalTokens ?? 0
                row.cost += record.totalCostUSD ?? 0
                rows[id] = row
            }
            return rows.values.sorted { $0.cost == $1.cost ? $0.runs > $1.runs : $0.cost > $1.cost }
        }
        let owner = SpendKeys(connections: connections)
        providers = group(\.providerID) { SpendRow(id: $0.providerID, label: SpendFormat.provider($0.providerID)) }.map { row in
            var keys: [String: SpendProvider.Key] = [:]
            for record in records where record.providerID == row.id {
                let connection = owner.connection(for: record)
                let id = connection?.id.uuidString ?? record.keyEnding ?? ""
                var key = keys[id] ?? SpendProvider.Key(
                    id: id,
                    name: connection?.name ?? record.keyName ?? "Earlier calls",
                    ending: connection?.keyEnding ?? record.keyEnding,
                    cost: 0
                )
                key.cost += record.totalCostUSD ?? 0
                keys[id] = key
            }
            // Failed calls carry no key and cost nothing.
            let shown = keys.values.filter { $0.ending != nil || $0.cost > 0 }.sorted { $0.cost > $1.cost }
            return SpendProvider(id: row.id, label: row.label, cost: row.cost, keys: shown)
        }
        features = group(\.feature.title) { SpendRow(id: $0.feature.title, label: $0.feature.title) }
        models = group({ "\($0.providerID)::\($0.model)" }) { record in
            SpendRow(id: "\(record.providerID)::\(record.model)", label: record.model, provider: SpendFormat.provider(record.providerID))
        }

        let unpriced = records.filter { $0.promptTokens != nil && $0.completionTokens != nil && $0.totalCostUSD == nil }
        unpricedModelKeys = Set(unpriced.map { "\($0.providerID)::\($0.model)" })
        missingPrice = unpriced.isEmpty ? nil : (Array(Set(unpriced.map(\.model))).sorted(), unpriced.count)
    }
}

enum SpendFormat {
    static func provider(_ providerID: String) -> String {
        AIProviderRegistry.allDescriptors.first {
            $0.providerID.caseInsensitiveCompare(providerID) == .orderedSame
        }?.provider.rawValue ?? providerID.capitalized
    }

    static func usd(_ value: Double) -> String {
        let small = value > 0 && value < 0.01
        return value.formatted(.currency(code: "USD").precision(.fractionLength(small ? 4 : 2)))
    }

    /// 1.25M, 742k, 980.
    static func tokensShort(_ value: Int) -> String {
        if value >= 1_000_000 {
            return (Double(value) / 1_000_000).formatted(.number.precision(.fractionLength(0...2))) + "M"
        }
        if value >= 1_000 {
            return "\(Int((Double(value) / 1_000).rounded()))k"
        }
        return "\(value)"
    }

    static func when(_ date: Date) -> String {
        let calendar = Calendar.current
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDateInToday(date) { return "Today \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday \(time)" }
        return "\(date.formatted(.dateTime.day().month(.abbreviated))) \(time)"
    }
}

// MARK: - Sections

private struct SpendTotal: View {
    let summary: SpendSummary
    let window: SpendWindow

    var body: some View {
        let size: CGFloat = DS.dense(84, mac: 76)
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            HStack(alignment: .bottom, spacing: DS.Spacing.ms) {
                Text(SpendFormat.usd(summary.cost))
                    .font(.system(size: size, weight: .bold))
                    .monospacedDigit()
                    .tracking(-0.045 * size)
                    .foregroundStyle(DS.Colors.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(height: size * 0.95)
                Spacer(minLength: DS.Spacing.sm)
                VStack(alignment: .trailing, spacing: 2) {
                    figure(SpendFormat.tokensShort(summary.tokens), "tokens")
                    figure("\(summary.calls)", summary.calls == 1 ? "call" : "calls")
                }
                .padding(.bottom, 6)
            }
            Text("spent on AI \(window.phrase).")
                .typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ value: String, _ unit: String) -> some View {
        (Text(value).fontWeight(.semibold).foregroundColor(DS.Colors.ink) + Text(" \(unit)").foregroundColor(DS.Colors.ink2))
            .typography(.body)
            .monospacedDigit()
    }
}

/// Each provider's share of the total, with the keys it was spent on.
private struct SpendProviders: View {
    let rows: [SpendProvider]
    let window: SpendWindow

    var body: some View {
        let total = max(rows.reduce(0) { $0 + $1.cost }, 0.0001)
        InsightsSection(title: "By provider and key", spacing: DS.Spacing.ms) {
            if rows.isEmpty {
                InsightsNote(text: "No AI calls \(window.phrase).")
            } else {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    VStack(alignment: .leading, spacing: 0) {
                        InsightsProgressRow(label: row.label, value: SpendFormat.usd(row.cost), fraction: row.cost / total)
                            .fontWeight(.semibold)
                        ForEach(row.keys) { key in
                            HStack(spacing: 5) {
                                Text(key.name).foregroundStyle(DS.Colors.ink2)
                                if let ending = key.ending { Text("ending \(ending)").foregroundStyle(DS.Colors.ink3) }
                                Spacer(minLength: DS.Spacing.sm)
                                Text(SpendFormat.usd(key.cost)).monospacedDigit().foregroundStyle(DS.Colors.ink2)
                            }
                            .typography(.footnote)
                            .lineLimit(1)
                            .frame(minHeight: DS.dense(32, mac: 26))
                            .accessibilityElement(children: .combine)
                        }
                        .padding(.top, 2)
                    }
                    .padding(.top, index == 0 ? 0 : DS.Spacing.sm)
                }
            }
        }
    }
}

private struct SpendFeatures: View {
    let rows: [SpendRow]
    let window: SpendWindow

    var body: some View {
        let largest = max(rows.map(\.cost).max() ?? 0, 0.0001)
        InsightsSection(title: "What it went on") {
            if rows.isEmpty {
                InsightsNote(text: "No AI calls \(window.phrase).")
            } else {
                ForEach(rows) { row in
                    InsightsProgressRow(label: row.label, value: SpendFormat.usd(row.cost), fraction: row.cost / largest)
                }
            }
        }
    }
}

private struct SpendModels: View {
    let rows: [SpendRow]
    let unpricedKeys: Set<String>
    let window: SpendWindow

    var body: some View {
        InsightsSection(title: "By model", spacing: DS.Spacing.xs) {
            if rows.isEmpty {
                InsightsNote(text: "No AI calls \(window.phrase).").padding(.top, DS.Spacing.sm)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        let unpriced = row.cost == 0 && unpricedKeys.contains(row.id)
                        InsightsStackedRow(
                            title: Text(row.label).fontWeight(.semibold),
                            subtitle: "\(row.provider) · \(row.runs) call\(row.runs == 1 ? "" : "s") · \(SpendFormat.tokensShort(row.tokens)) tokens",
                            value: unpriced ? "No price" : SpendFormat.usd(row.cost),
                            valueIsMuted: unpriced,
                            showsDivider: index < rows.count - 1
                        )
                    }
                }
            }
        }
    }
}

private struct SpendRecentCalls: View {
    let records: [AIUsageRecord]
    let total: Int
    let window: SpendWindow
    let context: (AIUsageRecord) -> String?
    let onSeeAll: () -> Void

    var body: some View {
        InsightsSection(title: "Recent calls", trailing: records.isEmpty ? nil : "Newest first", spacing: DS.Spacing.xs) {
            if records.isEmpty {
                InsightsNote(text: "No AI calls \(window.phrase).").padding(.top, DS.Spacing.sm)
            } else {
                VStack(spacing: 0) {
                    ForEach(records) { record in
                        UsageCallRow(record: record, context: context(record))
                    }
                    if total > records.count {
                        InsightsLinkRow(title: "See all \(total) calls", action: onSeeAll)
                            .fontWeight(.semibold)
                    }
                }
            }
        }
    }
}

/// One call: feature and company, when and which model, cost and tokens.
private struct UsageCallRow: View {
    let record: AIUsageRecord
    let context: String?
    var showsDivider = true

    var body: some View {
        InsightsStackedRow(
            title: Text(record.feature.title).fontWeight(.semibold) + Text(context.map { " · \($0)" } ?? "").foregroundColor(DS.Colors.ink2),
            subtitle: ([SpendFormat.when(record.finishedAt), record.model] + (record.requestStatus == .failed ? ["failed"] : [])).joined(separator: " · "),
            value: record.totalCostUSD.map(SpendFormat.usd) ?? "No price",
            valueIsMuted: record.totalCostUSD == nil,
            detail: "\((record.totalTokens ?? 0).formatted()) tokens",
            showsDivider: showsDivider
        )
    }
}

private struct SpendPrices: View {
    let missing: (models: [String], calls: Int)?
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            if let missing {
                missingLine(missing)
                    .typography(.footnote)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: onOpen) {
                CardRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Prices per million tokens").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        Text("Edit rates, add a model or reset to defaults").typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Icon(.forward, size: 14).foregroundStyle(DS.Colors.ink3)
                }
                .contentShape(Rectangle())
                .appCard(shadow: true)
            }
            .buttonStyle(.plain)
            .interactiveHandCursor()
            .accessibilityIdentifier("prices-per-million")
        }
    }

    private func missingLine(_ missing: (models: [String], calls: Int)) -> Text {
        let count = missing.models.count
        let names = missing.models.count > 3
            ? missing.models.prefix(3).joined(separator: ", ") + " and \(count - 3) more"
            : ListFormatter.localizedString(byJoining: missing.models)
        let calls = missing.calls == 1 ? "1 call that is" : "\(missing.calls) calls that are"
        let lead = count == 1 ? "1 model has no price." : "\(count) models have no price."
        let tail = count == 1 ? "Add its price to count them." : "Add their prices to count them."
        return Text(lead).fontWeight(.semibold).foregroundColor(DS.Colors.warning)
            + Text(" \(names) made \(calls) missing from the total. \(tail)").foregroundColor(DS.Colors.ink2)
    }
}

// MARK: - Sheets

/// Every call in the chosen period.
private struct UsageLogSheet: View {
    let records: [AIUsageRecord]
    let window: SpendWindow
    let context: (AIUsageRecord) -> String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(records) { record in
                    UsageCallRow(record: record, context: context(record))
                }
            }
            .padding(.horizontal, FormMetrics.margin)
        }
        .sheetFrame("\(records.count) calls \(window.phrase)")
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 520)
        #endif
    }
}

/// The price table editor: add or update a rate, edit rates in place, remove one, or reset to defaults.
struct PriceTableSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \AIModelRate.updatedAt, order: .reverse) private var modelRates: [AIModelRate]

    @State private var addProvider: AIProvider = .openAI
    @State private var addModel = ""
    @State private var addInputRate: Double = 0
    @State private var addOutputRate: Double = 0
    @State private var actionError: String?

    private var sortedRates: [AIModelRate] {
        modelRates.sorted {
            if $0.providerID == $1.providerID {
                return $0.model.localizedCaseInsensitiveCompare($1.model) == .orderedAscending
            }
            return $0.providerID.localizedCaseInsensitiveCompare($1.providerID) == .orderedAscending
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                addSection
                Hairline()
                ratesSection
            }
            .padding(.horizontal, FormMetrics.margin)
            .padding(.bottom, DS.Spacing.lg)
        }
        .sheetFrame("Prices per million tokens")
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 560)
        #endif
        .alert("AI Spend Error", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "Unknown error")
        }
    }

    private var addSection: some View {
        InsightsSection(title: "Add or update a model") {
            Text("Prices are in US dollars per million tokens. Saving a model that already has a price replaces it.")
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            ChipMenu(title: addProvider.rawValue, accessibilityLabel: "Provider: \(addProvider.rawValue)") {
                Picker("Provider", selection: $addProvider) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }
            }
            InsetField(prompt: "Model, for example gpt-5-mini", text: $addModel)
            HStack(spacing: DS.Spacing.sm) {
                rateField("Input", value: $addInputRate)
                rateField("Output", value: $addOutputRate)
            }
            Button("Save price") { saveRateFromForm() }
                .buttonStyle(.ink)
                .disabled(addModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var ratesSection: some View {
        InsightsSection(title: "Prices", spacing: DS.Spacing.xs) {
            if sortedRates.isEmpty {
                InsightsNote(text: "No prices yet.")
            } else {
                VStack(spacing: 0) {
                    ForEach(sortedRates) { rate in
                        PriceRateRow(rate: rate, onDelete: { deleteRate(rate) })
                    }
                }
            }
            Button("Reset to defaults") {
                do {
                    try AIUsageLedgerService.resetRatesToDefaults(in: modelContext)
                } catch {
                    actionError = error.localizedDescription
                }
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .padding(.top, DS.Spacing.ms)
        }
    }

    private func rateField(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            Text(label).typography(.caption).foregroundStyle(DS.Colors.ink3)
            TextField(label, value: value, format: .number.precision(.fractionLength(4)))
                .textFieldStyle(.plain)
                .monospacedDigit()
                .appInput()
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
        }
    }

    private func saveRateFromForm() {
        do {
            try AIUsageLedgerService.upsertRate(
                providerID: addProvider.providerID,
                model: addModel,
                inputUSDPerMillion: addInputRate,
                outputUSDPerMillion: addOutputRate,
                source: .user,
                in: modelContext
            )
            addModel = ""
            addInputRate = 0
            addOutputRate = 0
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func deleteRate(_ rate: AIModelRate) {
        do {
            modelContext.delete(rate)
            try modelContext.save()
        } catch {
            actionError = error.localizedDescription
        }
    }
}

/// One price: model and provider, input and output rates edited in place, and remove.
private struct PriceRateRow: View {
    @Environment(\.modelContext) private var modelContext
    let rate: AIModelRate
    let onDelete: () -> Void

    var body: some View {
        let layout = DS.dense(AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Spacing.sm)), mac: AnyLayout(HStackLayout(spacing: DS.Spacing.ms)))
        layout {
            HStack(spacing: DS.Spacing.sm) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(rate.model).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
                    Text(SpendFormat.provider(rate.providerID)).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                #if os(iOS)
                deleteButton
                #endif
            }
            HStack(spacing: DS.Spacing.sm) {
                field("Input", \.inputUSDPerMillion)
                field("Output", \.outputUSDPerMillion)
            }
            .frame(maxWidth: DS.dense(.infinity, mac: 240))
            #if os(macOS)
            deleteButton
            #endif
        }
        .padding(.vertical, DS.Spacing.ms)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private var deleteButton: some View {
        Button(action: onDelete) {
            Icon(.delete, size: 16).foregroundStyle(DS.Colors.destructive)
                .frame(width: DS.dense(44, mac: 28), height: DS.dense(44, mac: 28))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove the price for \(rate.model)")
        .fastTooltip("Remove this price")
    }

    private func field(_ label: String, _ keyPath: ReferenceWritableKeyPath<AIModelRate, Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).typography(.caption).foregroundStyle(DS.Colors.ink3)
            TextField(label, value: Binding(
                get: { rate[keyPath: keyPath] },
                set: { newValue in
                    rate[keyPath: keyPath] = max(0, newValue)
                    rate.source = .user
                    rate.updatedAt = Date()
                    try? modelContext.save()
                }
            ), format: .number.precision(.fractionLength(4)))
                .textFieldStyle(.plain)
                .monospacedDigit()
                .appInput()
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
        }
    }
}
