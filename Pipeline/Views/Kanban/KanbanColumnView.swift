import SwiftUI
import SwiftData
import PipelineKit

struct KanbanColumnView: View {
    let status: ApplicationStatus
    let applications: [JobApplication]
    @Binding var selectedApplication: JobApplication?
    let currentResumeRevisionID: UUID?
    let matchPreferences: JobMatchPreferences
    let onDrop: (UUID, ApplicationStatus) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let stage = DesignSystem.Stage(status) {
                    StageDot(stage: stage)
                } else {
                    Circle().fill(DesignSystem.Colors.line2).frame(width: 8, height: 8)
                }
                Text(status.displayName)
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DesignSystem.Colors.ink)
                Spacer()
                Text("\(applications.count)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(DesignSystem.Colors.ink3)
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)
            .padding(.bottom, 2)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(applications) { application in
                        KanbanCardView(
                            application: application,
                            isSelected: selectedApplication?.id == application.id,
                            currentResumeRevisionID: currentResumeRevisionID,
                            matchPreferences: matchPreferences
                        )
                        .onTapGesture {
                            openDetails(for: application)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(minWidth: 200, idealWidth: 240, maxWidth: .infinity, alignment: .top)
        .background(DesignSystem.Colors.ground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { nsString, _ in
                guard let uuidString = nsString as? String,
                      let uuid = UUID(uuidString: uuidString) else { return }
                DispatchQueue.main.async {
                    onDrop(uuid, status)
                }
            }
            return true
        }
    }

    private func openDetails(for application: JobApplication) {
        selectedApplication = application
    }
}
