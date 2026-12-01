import SwiftUI
import PipelineKit

struct KanbanCardView: View {
    let application: JobApplication
    let isSelected: Bool
    let currentResumeRevisionID: UUID?
    let matchPreferences: JobMatchPreferences

    @Environment(\.colorScheme) private var colorScheme

    @State private var isHovering = false
    private let scoring = ApplicationListViewModel()

    var body: some View {
        let summary = PipelineRowSummary(application)
        let score = scoring.freshMatchScore(for: application, currentResumeRevisionID: currentResumeRevisionID, preferences: matchPreferences)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(application.role)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text([application.companyName, application.location].filter { !$0.isEmpty }.joined(separator: " · "))
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                Text(summary.label)
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let score {
                    MatchRing(score: score, size: .small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignSystem.Colors.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? DesignSystem.Colors.ink : (isHovering ? DesignSystem.Colors.line2 : DesignSystem.Colors.line), lineWidth: isSelected ? 2 : 1)
        )
        .shadow(color: DesignSystem.Colors.shadowNear, radius: 1, y: 1)
        .offset(y: isHovering ? -1 : 0)
        .animation(DesignSystem.Motion.ease(0.2), value: isHovering)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .onDrag {
            NSItemProvider(object: application.id.uuidString as NSString)
        }
    }
}
