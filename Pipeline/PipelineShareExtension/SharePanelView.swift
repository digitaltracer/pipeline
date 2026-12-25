import PipelineKit
import SwiftUI

private typealias DS = DesignSystem

/// The panel over the app the user shared from.
struct SharePanelView: View {
    let model: SharePanelModel
    let fillsSheet: Bool
    let onClose: () -> Void

    @State private var contentHeight: CGFloat = 0
    @State private var buttonsHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var copy: PanelCopy { PanelCopy(model) }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if !fillsSheet {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onClose)
                        .accessibilityHidden(true)
                }
                card.frame(height: fillsSheet ? proxy.size.height : cardHeight(in: proxy.size.height))
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .onChange(of: copy.title) { _, title in
            AccessibilityNotification.Announcement([title, copy.message].compactMap { $0 }.joined(separator: ". ")).post()
        }
    }

    /// As tall as its content, and at least enough to cover the system's share sheet, which stays open underneath
    /// and is taller at large text sizes.
    private func cardHeight(in available: CGFloat) -> CGFloat {
        let needed = DS.Spacing.lg + contentHeight + DS.Spacing.md + buttonsHeight + DS.Spacing.xl
        return min(max(needed, available * (typeSize.isAccessibilitySize ? 0.65 : 0.53)), available - DS.Spacing.sm)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            buttons
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { buttonsHeight = $0 }
        }
        .padding(.horizontal, DS.Spacing.ml)
        .padding(.top, DS.Spacing.lg)
        .padding(.bottom, DS.Spacing.xl)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: fillsSheet ? 0 : 28, topTrailingRadius: fillsSheet ? 0 : 28, style: .continuous)
                .fill(DS.Colors.surface)
                .ignoresSafeArea()
        }
        .animation(DS.Motion.standard(0.35, reduceMotion: reduceMotion), value: model.phase)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack(alignment: .top, spacing: DS.Spacing.ms) {
                Icon(copy.icon, size: 20)
                    .foregroundStyle(copy.isWarning ? DS.Colors.warning : DS.Colors.ink)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(copy.title)
                        .typography(.headline)
                        .foregroundStyle(DS.Colors.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("share-title")
                    if let message = copy.message {
                        Text(message)
                            .typography(.footnote)
                            .foregroundStyle(DS.Colors.ink2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            switch model.phase {
            case .saving, .reading:
                VStack(alignment: .leading, spacing: 10) {
                    ShimmerBar(width: 210, height: 14)
                    ShimmerBar(width: 140)
                }
            case .scoring(let details):
                job(details)
            case .scored(let details, let score):
                job(details, score: score.overallScore)
                gaps(score.missingSkills)
            case .read(let details, _):
                job(details)
            case .alreadyTracked(let tracked?):
                VStack(alignment: .leading, spacing: 2) {
                    names(role: tracked.role, place: tracked.company)
                    Text(tracked.status.displayName)
                        .typography(.footnote)
                        .fontWeight(.semibold)
                        .foregroundStyle(DS.Stage(tracked.status)?.text ?? DS.Colors.ink2)
                        .padding(.top, 2)
                }
                .accessibilityElement(children: .combine)
            default:
                EmptyView()
            }
            if model.completedJob != nil, model.canUndo {
                Text("You saved this job earlier without its text. The screenshots filled it in, so no second one was added.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let similar = model.similarJob, model.canUndo {
                Text("You also have \(similar.role) at \(similar.company) from another link (\(similar.status.displayName.lowercased())).")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func job(_ details: SharedJobDetails, score: Int? = nil) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Spacing.md))
            : AnyLayout(HStackLayout(alignment: .center, spacing: DS.Spacing.md))
        return layout {
            names(
                role: details.role.isEmpty ? "Role not found" : details.role,
                place: [details.company.isEmpty ? "Company not found" : details.company, details.location]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
            )
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let score {
                MatchRing(score: score, size: .large)
            }
        }
    }

    private func names(role: String, place: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(role).typography(.title).foregroundStyle(DS.Colors.ink)
            Text(place).typography(.body).foregroundStyle(DS.Colors.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func gaps(_ skills: [String]) -> some View {
        if !skills.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Main gaps").typography(.caption).foregroundStyle(DS.Colors.ink3)
                ForEach(skills.prefix(3), id: \.self) { skill in
                    Text(skill)
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Spacing.md)
            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    private var buttons: some View {
        HStack(spacing: DS.Spacing.sm) {
            if model.canUndo {
                Button { model.undo() } label: { Text("Undo").frame(maxWidth: .infinity) }
                    .buttonStyle(.quiet)
                    .accessibilityLabel("Undo, don't save this job")
                    .accessibilityIdentifier("share-undo")
            }
            Button(action: onClose) { Text("Done").frame(maxWidth: .infinity) }
                .buttonStyle(.ink)
                .accessibilityIdentifier("share-done")
        }
        .controlSize(.large)
    }
}

/// The panel's title and line of explanation in each state.
private struct PanelCopy {
    var icon: AppIcon = .check
    var title: String
    var message: String?
    var isWarning = false

    @MainActor init(_ model: SharePanelModel) {
        switch model.phase {
        case .saving:
            title = "Saving"
        case .reading:
            title = "Saved to Pipeline"
            message = "Reading the job. You can close this; Pipeline finishes it when you open it."
        case .scoring:
            title = "Saved to Pipeline"
            message = "Comparing it with your resume."
        case .scored:
            title = "Saved to Pipeline"
        case .read(_, .noDescription):
            title = "Saved, but the job text is missing"
            message = "Without it there is no match score. Add the text in Pipeline."
            isWarning = true
        case .read(_, .noResume):
            title = "Saved to Pipeline"
            message = "Add your resume in Pipeline to get a match score."
        case .read(_, .later(let problem)):
            title = "Saved to Pipeline"
            message = [problem, "There is no score yet. Pipeline works it out when you open it."].compactMap { $0 }.joined(separator: " ")
        case .read(_, .failed(let problem)):
            title = "Saved, but scoring failed"
            message = problem
            isWarning = true
        case .alreadyTracked(let tracked):
            title = "Already in Pipeline"
            message = tracked == nil ? "You shared this link earlier. Nothing was added." : nil
        case .needsDetails:
            title = "Saved, needs details"
            message = "Pipeline couldn't read \(model.isFromScreenshots ? "a job here" : "this page"). Open the job in Pipeline and paste its text to get a score."
            isWarning = true
        case .savedOnly(.appLock):
            title = "Saved to Pipeline"
            message = "App lock is on, so details stay in the app. Pipeline reads the job when you unlock it."
        case .savedOnly(.apiKey):
            title = "Saved to Pipeline"
            message = "Add an AI provider key in Pipeline to read jobs and score them."
        case .savedOnly(.app):
            title = "Saved to Pipeline"
            message = "Open Pipeline to read the job and score it."
        case .savedOnly(.connection):
            title = "Saved to Pipeline"
            message = "There was no connection to read the job. Pipeline tries again when you open it."
        case .savedOnly(.service(let problem)):
            title = "Saved, not read yet"
            message = "\(problem) Pipeline tries again when you open it."
        case .savedOnly(.failed(let problem)):
            title = "Saved, but reading and scoring failed"
            message = "The AI request failed, and Pipeline won't send it again by itself. \(problem)"
            isWarning = true
        case .undone:
            icon = .close
            title = "Not saved"
            message = model.completedJob == nil ? "This job won't be added to Pipeline." : "The job you saved earlier stays as it was."
        case .notSaved:
            icon = .close
            title = "Nothing was saved"
            message = "Pipeline found no link, text or picture to save here."
            isWarning = true
        }
        if isWarning, icon == .check { icon = .warning }
    }
}
