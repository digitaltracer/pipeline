import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// One application in Pipeline: initial, role, company and place, the rail with its state, and the match ring.
struct PipelineRow: View {
    let application: JobApplication
    let score: Int?
    var isSelected = false
    var onScore: (() -> Void)?
    @State private var isHovering = false

    private var summary: PipelineRowSummary { PipelineRowSummary(application) }

    var body: some View {
        #if os(macOS)
        macRow
        #else
        phoneRow
        #endif
    }

    private var phoneRow: some View {
        HStack(alignment: .top, spacing: DS.Spacing.ms) {
            Avatar(name: application.companyName)
            VStack(alignment: .leading, spacing: 2) {
                title
                place
                status.padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            scoreView
        }
        .padding(.vertical, 14)
        .padding(.horizontal, DS.Spacing.md)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var macRow: some View {
        MacRowColumns(spacing: 14) {
            HStack(spacing: DS.Spacing.ms) {
                Avatar(name: application.companyName)
                VStack(alignment: .leading, spacing: 1) {
                    title
                    place
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            status.frame(maxWidth: .infinity, alignment: .leading)
            scoreView.frame(width: 34)
        }
        .padding(.horizontal, DS.Spacing.ms)
        .frame(height: 62)
        .background {
            if isSelected || isHovering {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colors.inset)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var title: some View {
        Text(application.role)
            .typography(.body)
            .fontWeight(.semibold)
            .foregroundStyle(DS.Colors.ink)
            .lineLimit(1)
    }

    private var place: some View {
        Text([application.companyName, application.location].filter { !$0.isEmpty }.joined(separator: " · "))
            .typography(.footnote)
            .foregroundStyle(DS.Colors.ink2)
            .lineLimit(1)
    }

    private var status: some View {
        HStack(spacing: DS.Spacing.sm) {
            if let stage = summary.stage {
                StageRail(stage: stage, reached: summary.reached)
            } else {
                Circle().fill(DS.Colors.line2).frame(width: 8, height: 8)
            }
            Text(summary.label)
                .typography(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(summary.stage?.text ?? DS.Colors.ink2)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var scoreView: some View {
        if let score {
            MatchRing(score: score)
        } else if let onScore, application.matchAssessment == nil {
            Button("Score", action: onScore)
                .buttonStyle(ChipButtonStyle(isOn: false))
                .controlSize(.small)
                .accessibilityLabel("Score the match for \(application.role)")
        } else {
            Circle()
                .strokeBorder(DS.Colors.line2, lineWidth: 3)
                .overlay(Text("–").font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.Colors.ink3))
                .frame(width: DS.dense(38, mac: 34), height: DS.dense(38, mac: 34))
                .accessibilityLabel(application.matchAssessment == nil ? "Not scored yet" : "Score out of date")
        }
    }
}

/// The board's 1.5 : 1 split between the role and the state line; the state line never gets less than its own width.
private struct MacRowColumns: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        let ideal = subviews.reduce(spacing * CGFloat(max(subviews.count - 1, 0))) { $0 + $1.sizeThatFits(.unspecified).width }
        return CGSize(width: proposal.width ?? ideal, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let trailing = subviews[2].sizeThatFits(.unspecified).width
        let available = max(0, bounds.width - trailing - spacing * 2)
        let state = min(available, max(available * 0.4, subviews[1].sizeThatFits(.unspecified).width))
        var x = bounds.minX
        for (subview, width) in zip(subviews, [available - state, state, trailing]) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}
