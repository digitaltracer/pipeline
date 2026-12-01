import SwiftUI

private typealias DS = DesignSystem

/// The four stages the track draws; rejection colours the stages reached instead.
private let trackStages: [DesignSystem.Stage] = [.saved, .applied, .interview, .offer]

struct StageDot: View {
    let stage: DesignSystem.Stage

    var body: some View {
        Circle().fill(stage.fill).frame(width: 8, height: 8).accessibilityHidden(true)
    }
}

/// The small track for rows: one segment per stage reached, in the current stage's colour.
struct StageRail: View {
    let stage: DesignSystem.Stage
    /// Stages reached; needed for a rejection, otherwise taken from the stage.
    var reached: Int?

    private var count: Int { reached ?? min(stage.rawValue + 1, 4) }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(index < count ? stage.fill : DS.Colors.line2)
                    .frame(height: 4)
            }
        }
        .frame(width: 56)
        .animation(DS.Motion.ease(0.5), value: count)
        .accessibilityHidden(true)
    }
}

/// The full track for an application's header. Each reached stage fills in its own colour, one after another.
struct StageTrack: View {
    let stage: DesignSystem.Stage
    /// How far through the current stage, 0 to 1.
    var progress: Double = 1
    /// Stages reached before a rejection.
    var reached: Int = 0
    @State private var shown = false
    @State private var sheen = false
    @State private var sheenSwept = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(trackStages.indices, id: \.self) { index in
                segment(index)
            }
        }
        .overlay {
            if sheen {
                GeometryReader { proxy in
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0.42), .init(color: .white.opacity(0.85), location: 0.5), .init(color: .clear, location: 0.58)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: proxy.size.width * 2.6)
                    .offset(x: sheenSwept ? -proxy.size.width * 1.6 : proxy.size.width * 0.3)
                }
                .frame(height: 12)
                .frame(maxHeight: .infinity, alignment: .top)
                .offset(y: -3)
                .mask(alignment: .top) { HStack(spacing: 4) { ForEach(0..<4, id: \.self) { _ in Capsule().frame(height: 6) } }.padding(.top, 3) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .onAppear { shown = true }
        .onChange(of: stage) { old, new in
            guard new == .offer, old != .offer, !reduceMotion else { return }
            sheenSwept = false
            sheen = true
            withAnimation(DS.Motion.ease(1).delay(0.5)) { sheenSwept = true } completion: { sheen = false }
        }
        .sensoryFeedback(.success, trigger: stage) { old, new in new != .reject && new.rawValue > old.rawValue }
        .accessibilityElement()
        .accessibilityLabel("Stage: \(stage.title)")
    }

    private func segment(_ index: Int) -> some View {
        let isNow = stage != .reject && index == stage.rawValue
        return VStack(alignment: .leading, spacing: 7) {
            Capsule()
                .fill(DS.Colors.line2)
                .overlay(alignment: .leading) {
                    // Under Reduce Motion a changed fill swaps by cross-fade instead of sliding.
                    Capsule()
                        .fill(stage == .reject ? stage.fill : trackStages[index].fill)
                        .scaleEffect(x: shown || reduceMotion ? fraction(index) : 0, anchor: .leading)
                        .id(reduceMotion ? "\(fraction(index))-\(stage.rawValue)" : "fill")
                        .transition(.opacity)
                        .animation(
                            reduceMotion ? .easeInOut(duration: 0.2) : DS.Motion.ease(0.5).delay(Double(index) * 0.08),
                            value: shown
                        )
                        .animation(
                            reduceMotion ? .easeInOut(duration: 0.2) : DS.Motion.ease(0.5).delay(Double(index) * 0.08),
                            value: fraction(index)
                        )
                }
                .clipShape(Capsule())
                .frame(height: 6)
            Text(trackStages[index].title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isNow ? stage.text : DS.Colors.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fraction(_ index: Int) -> Double {
        if stage == .reject { return index < reached ? 1 : 0 }
        if index < stage.rawValue { return 1 }
        if index == stage.rawValue { return min(max(progress, 0), 1) }
        return 0
    }
}

/// Every active application in proportion, one segment per stage. The segments are also the stage filter.
struct FlowBar: View {
    struct Segment: Identifiable {
        let stage: DesignSystem.Stage
        let count: Int
        var id: DesignSystem.Stage { stage }
    }

    let segments: [Segment]
    var selection: DesignSystem.Stage?
    var onSelect: ((DesignSystem.Stage) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var visible: [Segment] { segments.filter { $0.count > 0 } }

    /// iPhone grows the tap area to 44pt when the bar filters.
    private var height: CGFloat { onSelect == nil ? 10 : DS.dense(44, mac: 20) }

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 3) {
                ForEach(visible) { segment in
                    bar(segment, width: width(of: segment, in: proxy.size.width))
                }
            }
        }
        .frame(height: height)
        .animation(DS.Motion.standard(0.5, reduceMotion: reduceMotion), value: selection)
    }

    private func bar(_ segment: Segment, width: CGFloat) -> some View {
        Capsule()
            .fill(segment.stage.fill)
            .opacity(selection == nil || selection == segment.stage ? 1 : 0.2)
            .frame(width: width, height: 10)
            .frame(height: height)
            .contentShape(Rectangle())
            .onTapGesture { onSelect?(segment.stage) }
            .accessibilityElement()
            .accessibilityLabel("\(segment.stage.title), \(segment.count)")
            .accessibilityAddTraits(onSelect == nil ? [] : .isButton)
            .accessibilityAddTraits(selection == segment.stage ? .isSelected : [])
    }

    /// Proportional width with a 6pt floor, so a single application still shows.
    private func width(of segment: Segment, in total: CGFloat) -> CGFloat {
        let items = visible
        let sum = items.reduce(0) { $0 + $1.count }
        guard sum > 0 else { return 0 }
        let free = max(0, total - CGFloat(items.count - 1) * 3 - CGFloat(items.count) * 6)
        return 6 + free * CGFloat(segment.count) / CGFloat(sum)
    }
}
