import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// A 0 to 5 score as five ink segments. Tap a segment to set it; tap the top one again to step down.
struct ScoreSegments: View {
    @Binding var rating: Int
    var maxRating: Int = 5
    var minRating: Int = 1
    var size: CGFloat = 16
    var spacing: CGFloat = 4
    var isEditable: Bool = true
    var label = "Score"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(1...maxRating, id: \.self) { index in
                Button { set(index) } label: {
                    ScoreSegment(isOn: index <= rating, width: size * 1.15)
                        .frame(height: DS.dense(36, mac: 20))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isEditable)
            }
        }
        .animation(DS.Motion.standard(0.2, reduceMotion: reduceMotion), value: rating)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(rating) of \(maxRating)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: rating = min(maxRating, rating + 1)
            case .decrement: rating = max(minRating, rating - 1)
            @unknown default: break
            }
        }
    }

    private func set(_ index: Int) {
        rating = max(minRating, rating == index ? index - 1 : index)
    }
}

/// The same five segments, read only.
struct ScoreSegmentsDisplay: View {
    let rating: Int
    var maxRating: Int = 5
    var size: CGFloat = 12
    var spacing: CGFloat = 3

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(1...maxRating, id: \.self) { index in
                ScoreSegment(isOn: index <= rating, width: size * 1.15)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rating) of \(maxRating)")
    }
}

/// One to five as buttons with none chosen; pressing the chosen one clears it.
struct RatingButtons: View {
    @Binding var rating: Int?
    var low = "Badly"
    var high = "Very well"

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous)
        VStack(spacing: DS.Spacing.sm) {
            HStack(spacing: DS.Spacing.sm) {
                ForEach(1...5, id: \.self) { value in
                    let isOn = value == rating
                    Button { rating = isOn ? nil : value } label: {
                        Text("\(value)")
                            .typography(.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(isOn ? DS.Colors.onInk : DS.Colors.ink2)
                            .frame(maxWidth: .infinity, minHeight: DS.dense(44, mac: 34))
                            .background(isOn ? DS.Colors.ink : DS.Colors.inset, in: shape)
                            .contentShape(shape)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rate \(value) of 5")
                    .accessibilityAddTraits(isOn ? [.isSelected] : [])
                }
            }
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .typography(.caption)
            .foregroundStyle(DS.Colors.ink3)
        }
    }
}

private struct ScoreSegment: View {
    let isOn: Bool
    let width: CGFloat

    var body: some View {
        Capsule()
            .fill(isOn ? DS.Colors.ink : DS.Colors.line2)
            .frame(width: width, height: DS.dense(5, mac: 4.5))
    }
}
