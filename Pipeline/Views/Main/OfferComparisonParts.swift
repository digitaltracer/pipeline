import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// One application's value and score for one factor.
struct OfferCellModel: Identifiable {
    let application: JobApplication
    let text: String?
    let field: Binding<String>?
    let score: Binding<Int>

    var id: UUID { application.id }

    static func outOfFive(_ score: Int?) -> String {
        guard let score, score > 0 else { return "Not scored" }
        return "\(score) of 5"
    }
}

/// A factor's name (editable when custom), its weight and, for a custom factor, delete.
struct OfferFactorTitle {
    let title: String
    let customTitle: Binding<String>?
    let weight: Binding<Int>
    let onDelete: (() -> Void)?
}

struct OfferEmptyState: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
            Text(message).typography(.body).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Recommendation

/// The calculated ranking, or what is missing before there can be one.
struct OfferRecommendation: View {
    let evaluation: OfferComparisonEvaluation?
    let offerCount: Int

    var body: some View {
        if let evaluation {
            if evaluation.isComplete, let top = evaluation.results.first {
                VStack(alignment: .leading, spacing: DS.dense(12, mac: 14)) {
                    #if os(iOS)
                    Text("Calculated from your weights and scores").typography(.caption).foregroundStyle(DS.Colors.ink3)
                    #endif
                    Text(headline(top: top, results: evaluation.results))
                        .typography(.title)
                        .foregroundStyle(DS.Colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    #if os(iOS)
                    VStack(spacing: 10) {
                        ForEach(evaluation.results) { result in
                            HStack(spacing: DS.Spacing.ms) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(result.companyName).typography(.headline).foregroundStyle(DS.Colors.ink)
                                    Text(result.role).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                                }
                                .frame(width: 130, alignment: .leading)
                                ProgressBar(value: result.weightedAverage / 5)
                                Text(String(format: "%.2f", result.weightedAverage))
                                    .typography(.headline).monospacedDigit().foregroundStyle(DS.Colors.ink)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    #endif
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No recommendation yet").typography(.title).foregroundStyle(DS.Colors.ink)
                    ApplicationStateLine(text: missingLine(evaluation), tone: .warning)
                }
            }
        }
    }

    private func headline(top: OfferComparisonScoreResult, results: [OfferComparisonScoreResult]) -> String {
        let score = String(format: "%.2f", top.weightedAverage)
        guard results.count > 1 else { return "\(top.companyName) scores \(score) of 5." }
        if results.count == 2 {
            let other = results[1]
            return "\(top.companyName) ranks higher, \(score) to \(String(format: "%.2f", other.weightedAverage)) of 5."
        }
        return "\(top.companyName) ranks highest of \(results.count), at \(score) of 5."
    }

    private func missingLine(_ evaluation: OfferComparisonEvaluation) -> String {
        if evaluation.activeFactorCount == 0 { return "Turn on at least one factor to calculate a recommendation." }
        if offerCount < 2 { return "Include at least two offers to compare them." }
        let missing = evaluation.missingScoreCount == 1 ? "1 score is" : "\(evaluation.missingScoreCount) scores are"
        return "\(missing) still empty. Score every factor for every offer to see which ranks higher."
    }
}

// MARK: - iPhone worksheet

#if os(iOS)
/// Factors down the side and a column for each offer. Pressing a cell fills it in.
struct OfferPhoneTable: View {
    struct Row: Identifiable {
        let id: UUID
        let title: OfferFactorTitle
        let cells: [OfferCellModel]
    }

    let applications: [JobApplication]
    let rows: [Row]
    @State private var editing: OfferCellSelection?
    @State private var showingWeights = false

    /// Two offers share the width; more scroll sideways.
    private var columnWidth: CGFloat { applications.count > 2 ? 112 : 104 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if applications.count > 2 {
                ScrollView(.horizontal, showsIndicators: false) { table(factorWidth: 118) }
            } else {
                table(factorWidth: nil)
            }
            Button { showingWeights = true } label: {
                HStack(spacing: DS.Spacing.sm) {
                    Text("What matters most to you").fontWeight(.semibold)
                    Icon(.forward, size: 12)
                }
                .typography(.body)
                .foregroundStyle(DS.Colors.ink2)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("offer-weights")
        }
        .sheet(item: $editing) { OfferCellSheet(selection: $0) }
        .sheet(isPresented: $showingWeights) { OfferWeightsSheet(titles: rows.map(\.title)) }
    }

    private func table(factorWidth: CGFloat?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: DS.Spacing.sm) {
                Color.clear.frame(width: factorWidth, height: 1).frame(maxWidth: factorWidth == nil ? .infinity : nil)
                ForEach(applications) { application in
                    Text(application.companyName)
                        .typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
                        .frame(width: columnWidth, alignment: .leading)
                }
            }
            .padding(.vertical, DS.Spacing.sm)
            .overlay(alignment: .bottom) { Rectangle().fill(DS.Colors.line2).frame(height: 1) }
            ForEach(rows) { row in
                HStack(spacing: DS.Spacing.sm) {
                    Text(row.title.title)
                        .typography(.body).foregroundStyle(DS.Colors.ink2).lineLimit(2)
                        .frame(width: factorWidth, alignment: .leading)
                        .frame(maxWidth: factorWidth == nil ? .infinity : nil, alignment: .leading)
                    ForEach(row.cells) { cell in
                        Button { editing = OfferCellSelection(factor: row.title.title, cell: cell) } label: { OfferPhoneCell(cell: cell) }
                            .buttonStyle(.plain)
                            .frame(width: columnWidth, alignment: .leading)
                            .accessibilityLabel("\(row.title.title), \(cell.application.companyName)")
                            .accessibilityValue(OfferPhoneCell.spoken(cell))
                    }
                }
                .frame(minHeight: 56)
                .overlay(alignment: .bottom) { Hairline() }
            }
        }
    }
}

struct OfferCellSelection: Identifiable {
    let factor: String
    let cell: OfferCellModel
    var id: String { factor + cell.id.uuidString }
}

/// What the offer says, with your score for it underneath.
private struct OfferPhoneCell: View {
    let cell: OfferCellModel

    /// Growth and team fit have no value of their own, only a score.
    private static func value(_ cell: OfferCellModel) -> String? {
        let value = (cell.field?.wrappedValue ?? cell.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value == "—" || value.hasSuffix("of 5") || value == "Not scored" ? nil : value
    }

    static func spoken(_ cell: OfferCellModel) -> String {
        [value(cell), cell.score.wrappedValue > 0 ? "\(cell.score.wrappedValue) of 5" : "not scored"].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        let score = cell.score.wrappedValue
        VStack(alignment: .leading, spacing: 1) {
            if let value = Self.value(cell) {
                Text(value).typography(.body).fontWeight(.semibold).monospacedDigit().foregroundStyle(DS.Colors.ink).lineLimit(1).minimumScaleFactor(0.8)
                Text(score > 0 ? "\(score) of 5" : "Score it").typography(.caption).foregroundStyle(DS.Colors.ink3)
            } else {
                Text(score > 0 ? "\(score) of 5" : "Add")
                    .typography(.body).fontWeight(score > 0 ? .semibold : .regular)
                    .foregroundStyle(score > 0 ? DS.Colors.ink : DS.Colors.ink3)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct OfferCellSheet: View {
    let selection: OfferCellSelection
    @State private var score: Int?

    init(selection: OfferCellSelection) {
        self.selection = selection
        let score = selection.cell.score.wrappedValue
        _score = State(initialValue: score > 0 ? score : nil)
    }

    var body: some View {
        FormPage {
            if let field = selection.cell.field {
                FormCard { FormField(label: "Offer", prompt: "What they offer", text: field) }
            } else if let text = selection.cell.text, text != "Not scored", !text.hasSuffix("of 5") {
                FormCard(note: "This comes from the application.") {
                    FormRow("Offer") { Text(text).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink) }
                }
            }
            FormCard {
                VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                    Text("How good is it for you?").typography(.body).foregroundStyle(DS.Colors.ink)
                    RatingButtons(rating: $score, low: "Poor", high: "Great")
                }
                .padding(DS.Spacing.md)
            }
        }
        .onChange(of: score) { _, score in selection.cell.score.wrappedValue = score ?? 0 }
        .sheetFrame("\(selection.factor), \(selection.cell.application.companyName)")
        .presentationDetents([.medium])
    }
}

/// Every factor's weight in one place.
private struct OfferWeightsSheet: View {
    let titles: [OfferFactorTitle]

    var body: some View {
        FormPage {
            FormCard(note: "A factor set to 10 counts ten times as much as one set to 1.") {
                ForEach(titles.indices, id: \.self) { index in
                    if index > 0 { Hairline() }
                    HStack(spacing: DS.Spacing.ms) {
                        OfferFactorName(title: titles[index]).frame(maxWidth: .infinity, alignment: .leading)
                        if let onDelete = titles[index].onDelete {
                            Button(role: .destructive, action: onDelete) {
                                Icon(.delete, size: 16).foregroundStyle(DS.Colors.destructive).frame(width: 32, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete \(titles[index].title)")
                        }
                        SettingsStepper(value: titles[index].weight, range: 1...10, label: "\(titles[index].title) weight")
                    }
                    .formRowFrame()
                }
            }
        }
        .sheetFrame("What matters most to you")
    }
}
#endif

private struct OfferFactorName: View {
    let title: OfferFactorTitle

    var body: some View {
        if let custom = title.customTitle {
            TextField("Factor", text: custom)
                .textFieldStyle(.plain)
                .typography(.headline)
                .foregroundStyle(DS.Colors.ink)
        } else {
            Text(title.title).typography(.headline).foregroundStyle(DS.Colors.ink)
        }
    }
}

private struct OfferCellValue: View {
    let cell: OfferCellModel
    let factor: String

    var body: some View {
        if let field = cell.field {
            TextField("", text: field, prompt: Text("Add").foregroundColor(DS.Colors.ink3))
                .textFieldStyle(.plain)
                .typography(.body)
                .foregroundStyle(DS.Colors.ink)
                .padding(.horizontal, 10)
                .frame(minHeight: DS.dense(34, mac: 26))
                .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
                .accessibilityLabel("\(factor) for \(cell.application.companyName)")
        } else {
            Text(cell.text ?? "—")
                .typography(.body)
                .monospacedDigit()
                .foregroundStyle(cell.text == "Not scored" ? DS.Colors.ink3 : DS.Colors.ink)
                .lineLimit(1)
        }
    }
}

// MARK: - Mac worksheet

#if os(macOS)
private enum OfferColumns {
    static let factor: CGFloat = 220
    static let weight: CGFloat = 110
}

struct OfferTableHeader: View {
    let applications: [JobApplication]

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            Text("Factor").frame(width: OfferColumns.factor, alignment: .leading)
            Text("Weight").frame(width: OfferColumns.weight, alignment: .leading)
            ForEach(applications) { application in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let stage = DS.Stage(application.status) { StageDot(stage: stage) }
                        Text(application.companyName).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    }
                    Text(application.location.isEmpty ? application.role : application.location).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .typography(.caption)
        .foregroundStyle(DS.Colors.ink2)
        .padding(.vertical, 10)
    }
}

struct OfferTableRow: View {
    let title: OfferFactorTitle
    let cells: [OfferCellModel]

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(spacing: 6) {
                OfferFactorName(title: title)
                if let onDelete = title.onDelete {
                    Button(action: onDelete) { Icon(.delete, size: 13).foregroundStyle(DS.Colors.ink3) }
                        .buttonStyle(.plain)
                        .help("Delete factor")
                        .accessibilityLabel("Delete \(title.title)")
                }
            }
            .frame(width: OfferColumns.factor, alignment: .leading)
            SettingsStepper(value: title.weight, range: 1...10, label: "\(title.title) weight")
                .frame(width: OfferColumns.weight, alignment: .leading)
            ForEach(cells) { cell in
                VStack(alignment: .leading, spacing: 4) {
                    OfferCellValue(cell: cell, factor: title.title)
                    HStack(spacing: 8) {
                        ScoreSegments(rating: cell.score, minRating: 0, size: 16, label: "\(title.title) score for \(cell.application.companyName)")
                        Text("\(cell.score.wrappedValue)").typography(.caption).monospacedDigit().foregroundStyle(DS.Colors.ink3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 60)
    }
}

struct OfferTableTotals: View {
    let applications: [JobApplication]
    let evaluation: OfferComparisonEvaluation?

    var body: some View {
        HStack(spacing: 16) {
            Text("Weighted score").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                .frame(width: OfferColumns.factor, alignment: .leading)
            Color.clear.frame(width: OfferColumns.weight, height: 1)
            ForEach(applications) { application in
                total(for: application).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private func total(for application: JobApplication) -> some View {
        if let evaluation, evaluation.isComplete, let result = evaluation.results.first(where: { $0.applicationID == application.id }) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.2f", result.weightedAverage)).typography(.headline).monospacedDigit().foregroundStyle(DS.Colors.ink)
                Text(evaluation.recommendedApplicationID == application.id ? "of 5 · ranks highest" : "of 5")
                    .typography(.caption).foregroundStyle(DS.Colors.ink2)
            }
        } else {
            Text("Waiting on scores").typography(.caption).foregroundStyle(DS.Colors.ink3)
        }
    }
}
#endif

// MARK: - AI

/// The AI recommendation, the negotiation helper and its citations.
struct OfferAIPanel: View {
    let worksheet: OfferComparisonWorksheet
    let isGenerating: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(24, mac: 22)) {
            section(title: "AI recommendation", text: worksheet.recommendationText, placeholder: "Run the AI analysis for a written recommendation and the main trade-offs.")
            VStack(alignment: .leading, spacing: 10) {
                section(title: "Negotiation helper", text: worksheet.negotiationText, placeholder: "Run the AI analysis for negotiation angles and a script, grounded in a web search.")
                if !worksheet.negotiationCitations.isEmpty {
                    Text("Citations").typography(.section).foregroundStyle(DS.Colors.ink3).padding(.top, 4)
                    citations
                }
            }
            #if os(macOS)
            Text("Written by the AI provider from this worksheet and a web search. Refresh it after you change a score or a weight.")
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
            #endif
        }
    }

    private func section(title: String, text: String?, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Icon(.ai, size: DS.dense(18, mac: 15)).foregroundStyle(DS.Colors.ink)
                Text(title).typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
            }
            if isGenerating && text == nil {
                ProgressView().controlSize(.small)
            } else {
                Text(text ?? placeholder)
                    .typography(.body)
                    .foregroundStyle(text == nil ? DS.Colors.ink3 : DS.Colors.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var citations: some View {
        VStack(spacing: 0) {
            ForEach(Array(worksheet.negotiationCitations.enumerated()), id: \.offset) { index, citation in
                if index > 0 { Hairline() }
                if let url = URL(string: citation.urlString) {
                    Link(destination: url) {
                        HStack(spacing: DS.Spacing.ms) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(citation.title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(2)
                                Text(citation.sourceDomain ?? url.host() ?? citation.urlString)
                                    .typography(.caption).foregroundStyle(DS.Colors.ink3).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Icon(.openExternal, size: 14).foregroundStyle(DS.Colors.ink3)
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, DS.dense(DS.Spacing.md, mac: 0))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        #if os(iOS)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
        #else
        .overlay(alignment: .top) { Hairline() }
        #endif
    }
}
