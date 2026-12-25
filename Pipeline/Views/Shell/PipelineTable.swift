import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// A match score as a number with a short bar; a button when it hasn't been scored, a dash when it is out of date.
private struct MatchCell: View {
    let application: JobApplication
    let score: Int?
    let onScore: (() -> Void)?

    var body: some View {
        if let score {
            #if os(macOS)
            HStack(spacing: 9) {
                bar(score, width: 44)
                number(score)
            }
            .accessibilityElement()
            .accessibilityLabel("Match \(score) percent")
            #else
            VStack(alignment: .trailing, spacing: 5) {
                number(score)
                bar(score, width: 30)
            }
            .accessibilityElement()
            .accessibilityLabel("Match \(score) percent")
            #endif
        } else if let onScore, application.matchAssessment == nil {
            Button("Score", action: onScore)
                .buttonStyle(ChipButtonStyle(isOn: false))
                .controlSize(.small)
                .accessibilityLabel("Score the match for \(application.role)")
        } else {
            Text("–")
                .typography(.body)
                .foregroundStyle(DS.Colors.ink3)
                .accessibilityLabel(application.matchAssessment == nil ? "Not scored yet" : "Score out of date")
        }
    }

    private func number(_ score: Int) -> some View {
        Text("\(score)")
            .font(.system(size: DS.dense(16, mac: 13), weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(DS.Colors.ink)
    }

    private func bar(_ score: Int, width: CGFloat) -> some View {
        ProgressBar(value: Double(score) / 100, height: 4).frame(width: width)
    }
}

/// A heading over one group of applications.
struct PipelineSectionHeader: View {
    let title: String
    let detail: String
    let stage: DesignSystem.Stage?

    var body: some View {
        HStack(spacing: 9) {
            if let stage { StageDot(stage: stage) }
            Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
            Text(detail).typography(.footnote).monospacedDigit().foregroundStyle(DS.Colors.ink3)
        }
        .lineLimit(1)
        .padding(.top, DS.Spacing.sm)
        .frame(maxWidth: .infinity, minHeight: DS.dense(46, mac: 42), alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

#if os(macOS)
/// Column widths for the space there is. Added goes first, then Place, then the stage shrinks to its dot.
struct PipelineColumns: Equatable {
    static let gap: CGFloat = 14
    static let match: CGFloat = 78

    let company: CGFloat
    let role: CGFloat
    let place: CGFloat?
    let stage: CGFloat
    let added: CGFloat?

    var showsStageLabel: Bool { stage > 20 }

    init(width: CGFloat) {
        let showsAdded = width >= 800
        let showsPlace = width >= 700
        added = showsAdded ? 92 : nil
        stage = width >= 540 ? 150 : 8
        let columns: CGFloat = 4 + (showsAdded ? 1 : 0) + (showsPlace ? 1 : 0)
        let free = max(0, width - Self.match - stage - (added ?? 0) - Self.gap * (columns - 1))
        company = (free * (showsPlace ? 0.27 : 0.38)).rounded(.down)
        place = showsPlace ? (free * 0.30).rounded(.down) : nil
        role = free - company - (place ?? 0)
    }
}

/// Column headings that sort the list; clicking the sorted one turns it around.
struct PipelineTableHeader: View {
    let columns: PipelineColumns
    @Bindable var listViewModel: ApplicationListViewModel

    var body: some View {
        HStack(spacing: PipelineColumns.gap) {
            heading("Company", .companyName).frame(width: columns.company, alignment: .leading)
            heading("Role", .role).frame(width: columns.role, alignment: .leading)
            if let place = columns.place { heading("Place", .location).frame(width: place, alignment: .leading) }
            if columns.showsStageLabel {
                heading("Stage", .stage).frame(width: columns.stage, alignment: .leading)
            } else {
                Color.clear.frame(width: columns.stage, height: 1)
            }
            if let added = columns.added { heading("Added", .createdAt).frame(width: added, alignment: .leading) }
            heading("Match", .matchScore).frame(width: PipelineColumns.match, alignment: .trailing)
        }
        // No minimum width, or the fixed columns would stop the window's column from narrowing.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func heading(_ title: String, _ order: ApplicationListViewModel.SortOrder) -> some View {
        let isSorted = listViewModel.sortOrder == order
        return Button { listViewModel.sort(by: order) } label: {
            HStack(spacing: 4) {
                Text(title)
                if isSorted { Icon(isAscending(order) ? .ascending : .descending, size: 11) }
            }
            .font(.system(size: 12, weight: isSorted ? .semibold : .medium))
            .foregroundStyle(isSorted ? DS.Colors.ink : DS.Colors.ink3)
            .lineLimit(1)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort by \(title.lowercased())")
        .accessibilityValue(isSorted ? (isAscending(order) ? "Ascending" : "Descending") : "")
        .accessibilityIdentifier("column-\(title)")
    }

    /// Names start at A; scores, dates and stages start with the highest, newest and furthest along.
    private func isAscending(_ order: ApplicationListViewModel.SortOrder) -> Bool {
        let startsAscending = [.companyName, .role, .location].contains(order)
        return startsAscending != listViewModel.isSortReversed
    }
}

/// One application as a line of the table.
struct PipelineTableRow: View {
    let application: JobApplication
    let columns: PipelineColumns
    let score: Int?
    let isSelected: Bool
    let isLast: Bool
    let onScore: (() -> Void)?
    @State private var isHovering = false

    private static let added: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        formatter.formattingContext = .beginningOfSentence
        return formatter
    }()

    var body: some View {
        HStack(spacing: PipelineColumns.gap) {
            HStack(spacing: 10) {
                Avatar(name: application.companyName, size: .small)
                text(application.companyName, DS.Colors.ink, weight: .semibold)
            }
            .frame(width: columns.company, alignment: .leading)
            text(application.role, DS.Colors.ink).frame(width: columns.role, alignment: .leading)
            if let place = columns.place {
                text(application.location, DS.Colors.ink2).frame(width: place, alignment: .leading)
            }
            stage.frame(width: columns.stage, alignment: .leading)
            if let added = columns.added {
                text(addedLabel, DS.Colors.ink2)
                    .frame(width: added, alignment: .leading)
            }
            MatchCell(application: application, score: score, onScore: onScore)
                .frame(width: PipelineColumns.match, alignment: .trailing)
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline().opacity(isLast ? 0 : 1) }
        .background {
            if isSelected || isHovering {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? DS.Colors.inset : DS.Colors.hover)
                    .padding(.horizontal, -10)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var addedLabel: String {
        let now = Date()
        if now.timeIntervalSince(application.createdAt) < 60 { return "Just now" }
        return Self.added.localizedString(for: application.createdAt, relativeTo: now)
    }

    private var stage: some View {
        let summary = PipelineRowSummary(application)
        return HStack(spacing: 7) {
            Circle().fill(summary.stage?.fill ?? DS.Colors.line2).frame(width: 8, height: 8)
            if columns.showsStageLabel { text(summary.shortLabel, DS.Colors.ink) }
        }
        .help(summary.label)
        .accessibilityElement()
        .accessibilityLabel(summary.label)
    }

    private func text(_ value: String, _ color: Color, weight: Font.Weight = .regular) -> some View {
        Text(value)
            .font(.system(size: 13, weight: weight))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}
#else
/// One application in the iPhone list. A stage line appears once there is more to say than that it is saved.
struct PipelineListRow: View {
    let application: JobApplication
    let score: Int?
    let isLast: Bool
    let onScore: (() -> Void)?

    var body: some View {
        let summary = PipelineRowSummary(application)
        HStack(spacing: DS.Spacing.ms) {
            Avatar(name: application.companyName)
            VStack(alignment: .leading, spacing: 1) {
                Text(application.role)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.ink)
                Text([application.companyName, application.location].filter { !$0.isEmpty }.joined(separator: " · "))
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                if summary.shortLabel != "Saved" {
                    HStack(spacing: 6) {
                        Circle().fill(summary.stage?.fill ?? DS.Colors.line2).frame(width: 7, height: 7)
                        Text(summary.label)
                            .typography(.footnote)
                            .fontWeight(.medium)
                            .foregroundStyle(summary.stage?.text ?? DS.Colors.ink2)
                    }
                    .padding(.top, 2)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            MatchCell(application: application, score: score, onScore: onScore)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Hairline().opacity(isLast ? 0 : 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
#endif
