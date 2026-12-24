import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// Shows what an import would change before anything is saved: from the waiting list, a paste, a file or a link.
struct ImportReviewView: View {
    let request: ImportReviewRequest
    let colorScheme: ColorScheme?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            switch request.content {
            case .waitingList:
                ImportWaitingList()
            case .pending(let entry):
                ImportReviewDetail(input: .pending(entry))
            case .text(let text, let origin):
                ImportReviewDetail(input: .text(text, origin))
            case .unreadable(let message):
                ImportProblemView(
                    title: "Pipeline couldn't open this import",
                    message: message,
                    issues: [],
                    copyText: nil,
                    closeTitle: "Close",
                    onDiscard: nil
                )
                .importNavigation("Review import")
            }
        }
        #if os(macOS)
        .frame(width: 640, height: 720)
        #endif
        .preferredColorScheme(colorScheme)
    }
}

// MARK: - Waiting list

private struct ImportWaitingList: View {
    private struct Entry: Identifiable {
        let pending: PendingPipelineImport
        let decoded: PipelineImport?

        var id: UUID { pending.id }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [Entry] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                if entries.isEmpty {
                    emptyState
                } else {
                    Text("Imports from assistants that need a look before they change anything.")
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Hairline().padding(.leading, 60) }
                            NavigationLink {
                                ImportReviewDetail(input: .pending(entry.pending), isRoot: false)
                            } label: {
                                row(entry)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("import-entry-\(index)")
                        }
                    }
                    .appCard(cornerRadius: DS.Radius.card, shadow: true)
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.ms)
        }
        .background(DS.Colors.ground.ignoresSafeArea())
        .importNavigation("Waiting imports")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
                    .foregroundStyle(DS.Colors.ink2)
                    .accessibilityIdentifier("import-list-done")
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .pipelineImportsDidChange)) { _ in reload() }
    }

    private var emptyState: some View {
        VStack(spacing: DS.Spacing.sm) {
            Icon(.inbox, size: 28).foregroundStyle(DS.Colors.ink3)
            Text("Nothing waiting")
                .typography(.headline)
                .foregroundStyle(DS.Colors.ink)
            Text("Imports that need a look wait here until you apply or discard them.")
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Spacing.xl)
    }

    private func row(_ entry: Entry) -> some View {
        CardRow {
            ImportSourceTile(kind: entry.decoded?.source.kind, warning: entry.decoded == nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(entry))
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.ink)
                    .lineLimit(2)
                Text(subtitle(entry))
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: DS.Spacing.sm)
            Icon(.forward, size: 14).foregroundStyle(DS.Colors.ink3)
        }
        .contentShape(Rectangle())
    }

    private func title(_ entry: Entry) -> String {
        guard let decoded = entry.decoded else { return "Import with problems" }
        var companies: [String] = []
        for item in decoded.items {
            var company = item.effectiveMatch.company
            if company == nil, case .application(let fields) = item.payload { company = fields.company }
            if let company, !companies.contains(where: { $0.caseInsensitiveCompare(company) == .orderedSame }) {
                companies.append(company)
            }
        }
        guard !companies.isEmpty else { return ImportText.sourceName(decoded.source.kind) }
        let shown = companies.prefix(3).joined(separator: ", ")
        return companies.count > 3 ? "\(shown) and \(companies.count - 3) more" : shown
    }

    private func subtitle(_ entry: Entry) -> String {
        var parts: [String] = []
        if let decoded = entry.decoded {
            parts.append(ImportText.sourceName(decoded.source.kind))
            let count = entry.pending.pendingIndices?.count ?? decoded.items.count
            parts.append(count == 1 ? "1 item" : "\(count) items")
        } else {
            parts.append("Can't be read")
        }
        parts.append(ImportText.originName(entry.pending.origin))
        parts.append(entry.pending.createdAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }

    private func reload() {
        entries = PipelineImportCoordinator.waitingImports().map { pending in
            Entry(
                pending: pending,
                decoded: try? PipelineImportDecoder.decode(text: pending.json, options: PipelineImportCoordinator.decodingOptions)
            )
        }
    }
}

// MARK: - One import

private struct ImportReviewDetail: View {
    enum Input {
        case pending(PendingPipelineImport)
        case text(String, PipelineImportOrigin)
    }

    private enum Phase {
        case loading
        case invalid([PipelineImportIssue])
        case failed(String)
        case review
        case applying
        case done(PipelineImportResult)
    }

    let input: Input
    /// False when pushed from the waiting list, which has its own back button.
    var isRoot = true

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \JobApplication.companyName) private var applications: [JobApplication]

    @State private var phase: Phase = .loading
    @State private var decoded: PipelineImport?
    @State private var plan: PipelineImportPlan?
    @State private var overrides: [Int: UUID] = [:]
    @State private var selected: Set<Int> = []
    @State private var confirmingDiscard = false

    private var json: String {
        switch input {
        case .pending(let entry): return entry.json
        case .text(let text, _): return text
        }
    }

    private var origin: PipelineImportOrigin {
        switch input {
        case .pending(let entry): return entry.origin
        case .text(_, let origin): return origin
        }
    }

    private var pendingID: UUID? {
        if case .pending(let entry) = input { return entry.id }
        return nil
    }

    /// Items the MCP route already applied are left out of a waiting entry.
    private var visibleItems: [PlannedImportItem] {
        guard let plan else { return [] }
        guard case .pending(let entry) = input, let indices = entry.pendingIndices else { return plan.items }
        let wanted = Set(indices)
        return plan.items.filter { wanted.contains($0.index) }
    }

    private var applicationsByID: [UUID: JobApplication] {
        Dictionary(applications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var readyCount: Int {
        visibleItems.filter { selected.contains($0.index) }.count
    }

    var body: some View {
        content
            .background(DS.Colors.ground.ignoresSafeArea())
            .importNavigation("Review import")
            #if os(iOS)
            .toolbar {
                if isRoot && !isDone {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(pendingID == nil ? "Cancel" : "Later") { dismiss() }
                            .foregroundStyle(DS.Colors.ink2)
                    }
                }
            }
            #endif
            .navigationBarBackButtonHidden(isDone)
            .onAppear(perform: loadIfNeeded)
    }

    private var isDone: Bool {
        if case .done = phase { return true }
        return false
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .tint(DS.Colors.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .invalid(let issues):
            let nothingFound = issues.count == 1 && issues[0].path.isEmpty
            ImportProblemView(
                title: nothingFound ? "No import found" : "This import can't be used",
                message: nothingFound
                    ? "Copy the whole import your assistant wrote, then paste it again."
                    : "Nothing was saved. Copy these problems back to the assistant that wrote the import and ask it for a corrected one.",
                issues: nothingFound ? [] : issues,
                copyText: nothingFound ? nil : ImportText.problemReport(issues),
                closeTitle: pendingID == nil ? "Close" : "Later",
                onDiscard: pendingID == nil ? nil : discard
            )
        case .failed(let message):
            ImportProblemView(
                title: "Pipeline couldn't read your applications",
                message: message,
                issues: [],
                copyText: nil,
                closeTitle: "Close",
                onDiscard: nil
            )
        case .review, .applying:
            reviewList
        case .done(let result):
            ImportResultView(
                result: result,
                visibleItems: visibleItems,
                selected: selected,
                applicationsByID: applicationsByID,
                keptFailures: pendingID != nil,
                onDone: { dismiss() }
            )
        }
    }

    // MARK: Review

    private var reviewList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                if let decoded {
                    ImportSourceHeader(source: decoded.source, origin: origin)
                }
                if visibleItems.isEmpty {
                    Text("Nothing in this import is left to review.")
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink2)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { position, planned in
                            if position > 0 { Hairline().padding(.leading, DS.dense(56, mac: 48)) }
                            ImportItemRow(
                                planned: planned,
                                application: planned.target.existingApplicationID.flatMap { applicationsByID[$0] },
                                isOverridden: overrides[planned.index] != nil,
                                suggestions: suggestions(for: planned),
                                allApplications: applications,
                                isSelected: Binding(
                                    get: { selected.contains(planned.index) },
                                    set: { isOn in
                                        if isOn { selected.insert(planned.index) } else { selected.remove(planned.index) }
                                    }
                                ),
                                onPick: { pick($0, for: planned.index) }
                            )
                        }
                    }
                    .appCard(cornerRadius: DS.Radius.card, shadow: true)
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.ms)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .disabled(isApplying)
    }

    private var isApplying: Bool {
        if case .applying = phase { return true }
        return false
    }

    private var footerMessage: String {
        let total = visibleItems.count
        guard total > 0 else { return "" }
        if readyCount == 0 { return "Nothing is ticked. Tick the changes you want, or pick an application where it says No match." }
        return "\(readyCount) of \(total) ticked. Nothing changes until you apply."
    }

    private var footer: some View {
        VStack(spacing: DS.Spacing.sm) {
            if !footerMessage.isEmpty {
                Text(footerMessage)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: DS.Spacing.sm) {
                #if os(macOS)
                Button(pendingID == nil ? "Cancel" : "Later") { dismiss() }
                    .buttonStyle(.quiet)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("import-close")
                #endif
                if pendingID != nil {
                    Button("Discard") { confirmingDiscard = true }
                        .buttonStyle(.quiet)
                        .controlSize(.large)
                        .accessibilityIdentifier("import-discard")
                        .discardConfirmation(isPresented: $confirmingDiscard, onConfirm: discard)
                }
                Button(action: apply) {
                    Group {
                        if isApplying {
                            ProgressView().controlSize(.small).tint(DS.Colors.onInk)
                        } else {
                            Text(readyCount == 1 ? "Apply 1 change" : "Apply \(readyCount) changes")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ink)
                .controlSize(.large)
                .disabled(readyCount == 0 || isApplying)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("import-apply")
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, DS.Spacing.sm)
        .padding(.bottom, DS.Spacing.ms)
        .background(DS.Colors.ground)
    }

    /// The candidates Pipeline found, or else the other applications at the same company.
    private func suggestions(for planned: PlannedImportItem) -> [JobApplication] {
        if case .unmatched(let candidates) = planned.target, !candidates.isEmpty {
            return candidates.compactMap { applicationsByID[$0] }
        }
        guard let company = planned.item.effectiveMatch.company else { return [] }
        let wanted = CompanyProfile.normalizedName(from: company)
        return applications.filter { CompanyProfile.normalizedName(from: $0.companyName) == wanted }
    }

    // MARK: Actions

    private func loadIfNeeded() {
        guard case .loading = phase else { return }
        do {
            decoded = try PipelineImportDecoder.decode(text: json, options: PipelineImportCoordinator.decodingOptions)
            replan(initial: true)
        } catch let error as PipelineImportDecodingError {
            phase = .invalid(error.issues)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func replan(initial: Bool = false) {
        guard let decoded else { return }
        do {
            let previous = Set((plan?.items ?? []).filter(\.isApplicable).map(\.index))
            plan = try PipelineImportService.plan(decoded, targetOverrides: overrides, in: modelContext)
            let applicable = Set(visibleItems.filter(\.isApplicable).map(\.index))
            // Anything a new match made ready is ticked; what the user unticked stays unticked.
            selected = initial ? applicable : selected.intersection(applicable).union(applicable.subtracting(previous))
            phase = .review
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func pick(_ applicationID: UUID?, for index: Int) {
        overrides[index] = applicationID
        replan()
    }

    private func apply() {
        guard let plan, readyCount > 0 else { return }
        let indices = selected.intersection(visibleItems.map(\.index))
        phase = .applying
        Task {
            let result = await PipelineImportCoordinator.apply(
                plan,
                indices: indices,
                origin: origin,
                pendingID: pendingID,
                in: modelContext
            )
            phase = .done(result)
        }
    }

    private func discard() {
        if let pendingID { PipelineImportCoordinator.removeFromWaitingList(pendingID) }
        dismiss()
    }
}

// MARK: - Parts

private struct ImportSourceTile: View {
    let kind: PipelineImportSource.Kind?
    var warning = false

    var body: some View {
        Icon(warning ? .warning : ImportText.sourceIcon(kind), size: 18)
            .foregroundStyle(warning ? DS.Colors.warning : DS.Colors.ink2)
            .frame(width: DS.dense(36, mac: 30), height: DS.dense(36, mac: 30))
            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
    }
}

private struct ImportSourceHeader: View {
    let source: PipelineImportSource
    let origin: PipelineImportOrigin

    var body: some View {
        HStack(alignment: .top, spacing: DS.Spacing.ms) {
            ImportSourceTile(kind: source.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(ImportText.sourceName(source.kind))
                    .typography(.headline)
                    .foregroundStyle(DS.Colors.ink)
                Text(detail)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Tick what to apply, and pick the application where Pipeline found no match.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private var detail: String {
        var parts = [ImportText.originName(origin)]
        if let receivedAt = source.receivedAt {
            parts.append("received \(receivedAt.formatted(date: .abbreviated, time: .shortened))")
        }
        if let host = source.url.flatMap(URL.init(string:))?.host() {
            parts.append(host)
        }
        return parts.joined(separator: " · ")
    }
}

private struct ImportItemRow: View {
    let planned: PlannedImportItem
    let application: JobApplication?
    let isOverridden: Bool
    let suggestions: [JobApplication]
    let allApplications: [JobApplication]
    @Binding var isSelected: Bool
    let onPick: (UUID?) -> Void

    private var item: PipelineImportItem { planned.item }

    var body: some View {
        HStack(alignment: .top, spacing: DS.Spacing.ms) {
            leading
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .typography(.body)
                        .foregroundStyle(planned.disposition == .ready ? DS.Colors.ink : DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                matchLine

                if let evidence = item.evidence {
                    HStack(alignment: .top, spacing: DS.Spacing.sm) {
                        Capsule().fill(DS.Colors.line2).frame(width: 2)
                        Text("“\(evidence)”")
                            .typography(.footnote)
                            .italic()
                            .foregroundStyle(DS.Colors.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }

                if let note = dispositionNote {
                    HStack(alignment: .top, spacing: 6) {
                        Icon(note.icon, size: 13).padding(.top, 2)
                        Text(note.text)
                            .typography(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(note.isWarning ? DS.Colors.warning : DS.Colors.ink3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, DS.Spacing.ms)
        .padding(.trailing, DS.Spacing.md)
        .padding(.leading, DS.dense(4, mac: DS.Spacing.sm))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("import-item-\(planned.index)")
    }

    @ViewBuilder
    private var leading: some View {
        if planned.isApplicable {
            Toggle(isOn: $isSelected) { EmptyView() }
                .toggleStyle(.check)
                .labelsHidden()
                .accessibilityLabel(lines.first ?? ImportText.typeName(item))
                .accessibilityIdentifier("import-check-\(planned.index)")
                .frame(width: DS.dense(44, mac: 32))
        } else {
            CheckCircle(isOn: false)
                .opacity(0.35)
                .frame(width: DS.dense(44, mac: 32), height: DS.dense(44, mac: 32))
                .accessibilityHidden(true)
        }
    }

    /// Without an application the plan's "from" is a guess, so an unmatched item says only what it sets.
    private var lines: [String] {
        planned.changes.isEmpty || planned.target.isUnmatched ? [ImportText.summary(item)] : planned.changes
    }

    private var canChangeMatch: Bool {
        if case .alreadyApplied = planned.disposition { return false }
        if case .createdByItem = planned.target { return false }
        return !allApplications.isEmpty
    }

    private var matchLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 1) {
                Text(matchTitle)
                    .typography(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(planned.target.isUnmatched ? DS.Colors.warning : DS.Colors.ink)
                if let reason = matchReason {
                    Text(reason)
                        .typography(.caption)
                        .foregroundStyle(DS.Colors.ink3)
                }
            }
            Spacer(minLength: DS.Spacing.sm)
            if canChangeMatch { matchMenu }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
    }

    private var matchMenu: some View {
        Menu {
            if !suggestions.isEmpty {
                Section("Suggested") {
                    ForEach(suggestions) { candidate in
                        Button(ImportText.applicationName(candidate)) { onPick(candidate.id) }
                    }
                }
            }
            if suggestions.isEmpty {
                ForEach(allApplications) { candidate in
                    Button(ImportText.applicationName(candidate)) { onPick(candidate.id) }
                }
            } else {
                Menu("All applications") {
                    ForEach(allApplications) { candidate in
                        Button(ImportText.applicationName(candidate)) { onPick(candidate.id) }
                    }
                }
            }
            if isOverridden {
                Button("Use Pipeline's match") { onPick(nil) }
            }
        } label: {
            Text(planned.target.isUnmatched ? "Choose" : "Change")
        }
        .menuStyle(.button)
        .buttonStyle(.quiet)
        .controlSize(.small)
        .fixedSize()
        .accessibilityIdentifier("import-pick-\(planned.index)")
    }

    private var matchTitle: String {
        switch planned.target {
        case .existing:
            return application.map(ImportText.applicationName) ?? "An application"
        case .newApplication:
            return "No existing application"
        case .createdByItem:
            return "The new application in this import"
        case .unmatched:
            return "No match"
        }
    }

    private var matchReason: String? {
        switch planned.target {
        case .existing(_, let reason):
            if isOverridden { return "Chosen by you" }
            switch reason {
            case .applicationID: return "Picked by the assistant"
            case .jobURL: return "Same job link"
            case .contactEmail: return "Same contact email"
            case .companyAndRole: return "Same company and role"
            case .onlyOpenAtCompany: return "Only one open there"
            }
        case .newApplication, .createdByItem:
            return nil
        case .unmatched(let candidates):
            if let company = item.effectiveMatch.company {
                return candidates.isEmpty ? "Nothing in Pipeline at \(company)" : "More than one application fits"
            }
            return "Choose the application this is about"
        }
    }

    private var dispositionNote: (icon: AppIcon, text: String, isWarning: Bool)? {
        switch planned.disposition {
        case .ready:
            return nil
        case .alreadyApplied(let date):
            return (.success, "Already applied \(date.formatted(.relative(presentation: .named)))", false)
        case .duplicateInterview:
            return (.history, "Already on the application's timeline", false)
        case .noChange:
            return (.info, "Nothing to change", false)
        case .blocked(let reason):
            return (.warning, reason, true)
        }
    }
}

private struct ImportResultView: View {
    let result: PipelineImportResult
    let visibleItems: [PlannedImportItem]
    let selected: Set<Int>
    let applicationsByID: [UUID: JobApplication]
    let keptFailures: Bool
    let onDone: () -> Void

    private var visible: Set<Int> { Set(visibleItems.map(\.index)) }
    private var skipped: [PipelineImportResult.NotApplied] { result.skipped.filter { visible.contains($0.index) } }
    private var failed: [PipelineImportResult.NotApplied] { result.failed.filter { visible.contains($0.index) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    Icon(result.applied.isEmpty ? .info : .success, size: 28)
                        .foregroundStyle(result.applied.isEmpty ? DS.Colors.ink3 : DS.Colors.ink)
                    Text(headline)
                        .typography(.title)
                        .foregroundStyle(DS.Colors.ink)
                    if !failed.isEmpty, keptFailures {
                        Text("What couldn't be applied stays on the waiting list, so you can try again.")
                            .typography(.footnote)
                            .foregroundStyle(DS.Colors.ink2)
                    }
                }
                .padding(.horizontal, 4)

                section("Applied", rows: result.applied.map { applied in
                    (summary(applied.index), applicationsByID[applied.applicationID].map(ImportText.applicationName), false)
                })
                section("Couldn't apply", rows: failed.map { ($0.reason, summary($0.index), true) })
                section("Skipped", rows: skipped.map { entry in
                    (summary(entry.index), selected.contains(entry.index) ? entry.reason : "Left out", false)
                })
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.ms)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onDone) {
                Text("Done").frame(maxWidth: .infinity)
            }
            .buttonStyle(.ink)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("import-done")
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.ms)
            .background(DS.Colors.ground)
        }
    }

    private var headline: String {
        switch result.applied.count {
        case 0: return "Nothing was applied"
        case 1: return "Applied 1 change"
        default: return "Applied \(result.applied.count) changes"
        }
    }

    private func summary(_ index: Int) -> String {
        guard let planned = visibleItems.first(where: { $0.index == index }) else { return "Item \(index + 1)" }
        return planned.changes.first ?? ImportText.summary(planned.item)
    }

    @ViewBuilder
    private func section(_ title: String, rows: [(String, String?, Bool)]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                Text(title)
                    .typography(.section)
                    .foregroundStyle(DS.Colors.ink3)
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Hairline().padding(.leading, DS.Spacing.md) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.0)
                                .typography(.body)
                                .foregroundStyle(row.2 ? DS.Colors.destructive : DS.Colors.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if let detail = row.1 {
                                Text(detail)
                                    .typography(.footnote)
                                    .foregroundStyle(DS.Colors.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, DS.Spacing.ms)
                        .padding(.horizontal, DS.Spacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .appCard(cornerRadius: DS.Radius.card)
            }
        }
    }
}

/// An import that can't be used: what went wrong, item by item, with a copy for the assistant.
private struct ImportProblemView: View {
    let title: String
    let message: String
    let issues: [PipelineImportIssue]
    let copyText: String?
    let closeTitle: String
    let onDiscard: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    @State private var confirmingDiscard = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.md) {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    Icon(.warning, size: 28).foregroundStyle(DS.Colors.warning)
                    Text(title)
                        .typography(.title)
                        .foregroundStyle(DS.Colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)

                if !issues.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(issues.enumerated()), id: \.offset) { index, issue in
                            if index > 0 { Hairline().padding(.leading, DS.Spacing.md) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ImportText.place(issue.path))
                                    .typography(.caption)
                                    .foregroundStyle(DS.Colors.ink3)
                                Text(issue.message)
                                    .typography(.body)
                                    .foregroundStyle(DS.Colors.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, DS.Spacing.ms)
                            .padding(.horizontal, DS.Spacing.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .appCard(cornerRadius: DS.Radius.card, shadow: true)
                    .accessibilityIdentifier("import-problems")
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.ms)
        }
        .background(DS.Colors.ground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: DS.Spacing.sm) {
                if let copyText {
                    Button {
                        ImportText.copy(copyText)
                        copied = true
                    } label: {
                        Text(copied ? "Copied" : "Copy problems").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ink)
                    .controlSize(.large)
                    .accessibilityIdentifier("import-copy-problems")
                }
                HStack(spacing: DS.Spacing.sm) {
                    if let onDiscard {
                        Button { confirmingDiscard = true } label: { Text("Discard").frame(maxWidth: .infinity) }
                            .buttonStyle(.quiet)
                            .controlSize(.large)
                            .accessibilityIdentifier("import-discard")
                            .discardConfirmation(isPresented: $confirmingDiscard, onConfirm: onDiscard)
                    }
                    Button { dismiss() } label: {
                        Text(closeTitle).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(copyText == nil ? .ink : .quiet)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("import-close")
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.ms)
            .background(DS.Colors.ground)
        }
    }
}

// MARK: - Wording

private enum ImportText {
    static func sourceName(_ kind: PipelineImportSource.Kind) -> String {
        switch kind {
        case .email: return "Email"
        case .calendar: return "Calendar invite"
        case .web: return "Web page"
        case .linkedin: return "LinkedIn message"
        case .other: return "Import"
        }
    }

    static func sourceIcon(_ kind: PipelineImportSource.Kind?) -> AppIcon {
        switch kind {
        case .email: return .email
        case .calendar: return .scheduled
        case .web: return .website
        case .linkedin: return .conversation
        case .other, nil: return .inbox
        }
    }

    static func originName(_ origin: PipelineImportOrigin) -> String {
        switch origin {
        case .assistant: return "From an assistant"
        case .paste: return "Pasted"
        case .file: return "From a file"
        case .link: return "From a link"
        }
    }

    static func typeName(_ item: PipelineImportItem) -> String {
        switch item.payload {
        case .application: return "Job"
        case .status: return "Status"
        case .interview: return "Interview"
        case .contact: return "Contact"
        case .activity(let fields):
            switch fields.kind {
            case .email: return "Email"
            case .call: return "Call"
            case .text: return "Text message"
            default: return "Note"
            }
        case .followUp: return "Follow-up"
        case .task: return "Task"
        case .offer: return "Offer"
        }
    }

    /// A line for items the plan gave no change lines, such as one already applied.
    static func summary(_ item: PipelineImportItem) -> String {
        switch item.payload {
        case .application(let fields):
            let name = [fields.company, fields.role].compactMap { $0 }.joined(separator: " · ")
            return name.isEmpty ? "Job details" : "Job: \(name)"
        case .status(let status, _):
            return "Status: \(status.displayName)"
        case .interview(let fields):
            return "Interview: \(fields.stage?.displayName ?? "Interview"), \(fields.scheduledAt.formatted(date: .abbreviated, time: .shortened))"
        case .contact(let fields):
            return "Contact: \(fields.fullName), \(fields.role.displayName)"
        case .activity(let fields):
            return "\(typeName(item)): \(fields.subject ?? fields.summary ?? "")"
        case .followUp(let date):
            return date.map { "Follow-up: \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Clear the follow-up date"
        case .task(let fields):
            return "Task: \(fields.title)"
        case .offer:
            return "Offer details"
        }
    }

    static func applicationName(_ application: JobApplication) -> String {
        "\(application.companyName) · \(application.role)"
    }

    /// "items[1].status" reads as "Item 2 · status".
    static func place(_ path: String) -> String {
        guard !path.isEmpty else { return "Import" }
        var parts: [String] = []
        for component in path.split(separator: ".") {
            let text = String(component)
            if let open = text.firstIndex(of: "["), text.hasSuffix("]"),
               let number = Int(text[text.index(after: open)..<text.index(before: text.endIndex)]) {
                let name = String(text[..<open])
                parts.append(name == "items" ? "Item \(number + 1)" : "\(name) \(number + 1)")
            } else {
                parts.append(text)
            }
        }
        return parts.joined(separator: " · ")
    }

    /// The same wording the assistant gets from the MCP route, so it can fix the import.
    static func problemReport(_ issues: [PipelineImportIssue]) -> String {
        (["This Pipeline import can't be used:"] + issues.map { "- \($0)" }).joined(separator: "\n")
    }

    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

private extension View {
    /// Anchored to the Discard button, so on iPhone the popover points at it.
    func discardConfirmation(isPresented: Binding<Bool>, onConfirm: @escaping () -> Void) -> some View {
        confirmationDialog("Discard this import?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Discard Import", role: .destructive, action: onConfirm)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing from it is saved, and it leaves the waiting list.")
        }
    }

    func importNavigation(_ title: String) -> some View {
        navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }
}
