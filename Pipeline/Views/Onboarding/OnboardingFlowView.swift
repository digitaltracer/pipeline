import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// The guided tour: seven full screens on iPhone, one centred panel on Mac.
struct OnboardingFlowView: View {
    let progress: OnboardingProgress
    let onAction: (OnboardingAction) -> Void
    let onComplete: () -> Void
    let onSkip: () -> Void

    @State private var index = 0
    @State private var forward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let steps = OnboardingStep.allCases
    private var step: OnboardingStep { steps[index] }

    var body: some View {
        #if os(iOS)
        VStack(spacing: 0) {
            page
            OnboardingFooter(index: index, count: steps.count, onNext: next, onBack: back, onSkip: onSkip)
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
        }
        .background(DS.Colors.ground.ignoresSafeArea())
        #else
        VStack(spacing: 0) {
            page
            Hairline()
            OnboardingFooter(index: index, count: steps.count, onNext: next, onBack: back, onSkip: onSkip)
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
        }
        .frame(width: 560, height: 660)
        .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).stroke(DS.Colors.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 30, y: 16)
        #endif
    }

    private var page: some View {
        ScrollView {
            OnboardingStepPage(step: step, progress: progress, onAction: completeAndRun)
                .padding(.horizontal, DS.dense(20, mac: 32))
                .padding(.top, DS.dense(92, mac: 36))
                .padding(.bottom, DS.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(step)
                .transition(pageTransition)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var pageTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let edge: Edge = forward ? .trailing : .leading
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: edge == .trailing ? 24 : -24)),
            removal: .opacity
        )
    }

    private func next() {
        guard index < steps.count - 1 else { return onComplete() }
        forward = true
        withAnimation(DS.Motion.standard(0.35, reduceMotion: reduceMotion)) { index += 1 }
    }

    private func back() {
        guard index > 0 else { return }
        forward = false
        withAnimation(DS.Motion.standard(0.35, reduceMotion: reduceMotion)) { index -= 1 }
    }

    private func completeAndRun(_ action: OnboardingAction) {
        onComplete()
        onAction(action)
    }
}

/// Seven segments, then Next or Finish, then Back and Skip tour.
private struct OnboardingFooter: View {
    let index: Int
    let count: Int
    let onNext: () -> Void
    let onBack: () -> Void
    let onSkip: () -> Void

    private var isFirst: Bool { index == 0 }
    private var isLast: Bool { index == count - 1 }

    var body: some View {
        #if os(iOS)
        VStack(spacing: 0) {
            indicator.padding(.bottom, 18)
            Button(isLast ? "Finish" : "Next", action: onNext)
                .buttonStyle(OnboardingPrimaryStyle())
            HStack {
                if !isFirst { Button("Back", action: onBack) }
                if !isFirst && !isLast { Spacer() }
                if !isLast { skip }
            }
            .buttonStyle(.ghost)
            .foregroundStyle(DS.Colors.ink2)
            .padding(.top, 4)
        }
        #else
        HStack(spacing: DS.Spacing.ms) {
            indicator
            Spacer()
            if !isLast { skip.buttonStyle(.ghost) }
            if !isFirst { Button("Back", action: onBack).buttonStyle(.quiet) }
            Button(isLast ? "Finish" : "Next", action: onNext)
                .buttonStyle(.ink)
                .keyboardShortcut(.defaultAction)
        }
        #endif
    }

    private var skip: some View {
        Button("Skip tour", action: onSkip).accessibilityIdentifier("Skip Tour")
    }

    private var indicator: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { segment in
                Capsule()
                    .fill(segment <= index ? DS.Colors.ink : DS.Colors.line2)
                    .frame(width: DS.dense(22, mac: 16), height: 4)
            }
        }
        .animation(DS.Motion.ease(0.3), value: index)
        .accessibilityElement()
        .accessibilityLabel("Step \(index + 1) of \(count)")
    }
}

/// The board's 52pt ink button with an 18pt radius.
private struct OnboardingPrimaryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(DS.Colors.onInk)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(DS.Colors.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(DS.Motion.ease(0.15), value: configuration.isPressed)
    }
}

/// One step: a heading and one real piece of the app with sample data.
private struct OnboardingStepPage: View {
    let step: OnboardingStep
    let progress: OnboardingProgress
    let onAction: (OnboardingAction) -> Void

    var body: some View {
        switch step {
        case .welcome: OnboardingWelcome()
        case .pipeline: OnboardingStep2()
        case .focus: OnboardingStep3()
        case .ai: OnboardingStep4()
        case .googleCalendar: OnboardingStep5()
        case .linkedInImport: OnboardingStep6()
        case .launch: OnboardingSetup(progress: progress, onAction: onAction)
        }
    }
}

// MARK: - Steps

private enum OnboardingSample {
    static let flow: [FlowBar.Segment] = [
        .init(stage: .saved, count: 6), .init(stage: .applied, count: 9), .init(stage: .interview, count: 3),
        .init(stage: .offer, count: 1), .init(stage: .reject, count: 4)
    ]

    /// The coming Thursday at 10:30, so the sample reads naturally in any locale.
    static var interviewDate: Date {
        let calendar = Calendar.current
        let thursday = calendar.nextDate(after: .now, matching: DateComponents(hour: 10, minute: 30, weekday: 5), matchingPolicy: .nextTime)
        return thursday ?? .now
    }
}

private struct OnboardingWelcome: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: DS.Spacing.ms) {
                    AppMark(side: 44)
                    Text("Pipeline").typography(.headline).foregroundStyle(DS.Colors.ink)
                }
                Text("Every application, what it needs next, and how the search is going.")
                    .typography(.title)
                    .foregroundStyle(DS.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                OnboardingCaption("One application and where it stands")
                WelcomeApplicationCard()
            }
            VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                OnboardingCaption("The whole search at a glance")
                FlowBar(segments: OnboardingSample.flow)
                HStack(alignment: .top) {
                    ForEach(OnboardingSample.flow) { segment in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                StageDot(stage: segment.stage)
                                Text("\(segment.count)").typography(.headline).monospacedDigit().foregroundStyle(DS.Colors.ink)
                            }
                            Text(segment.stage.title).typography(.caption).foregroundStyle(DS.Colors.ink3).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        if segment.stage != .reject { Spacer(minLength: 4) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct WelcomeApplicationCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack(spacing: DS.Spacing.ms) {
                Avatar(name: "Northwind")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Senior Backend Engineer").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    Text("Northwind · Remote").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            }
            StageTrack(stage: .interview, progress: 0.6)
            Hairline()
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Next").typography(.caption).foregroundStyle(DS.Colors.ink3)
                Text("Tech round 2 on \(OnboardingSample.interviewDate.formatted(.dateTime.weekday(.wide).hour().minute()))")
                    .typography(.footnote).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, DS.Spacing.md)
        .padding(.bottom, 14)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }
}

private struct OnboardingStep2: View {
    var body: some View {
        OnboardingStepLayout(number: 2, title: "Track everything", detail: "Every job becomes a record with its stage, people and history.") {
            SampleRow(initial: "Tailspin", title: "Backend Lead", subtitle: "Tailspin · Austin", stage: .interview)
            SampleRow(initial: "Initech", title: "Platform Engineer", subtitle: "Initech · Berlin", stage: .saved)
            SampleRow(initial: "Fabrikam", title: "Staff Engineer", subtitle: "Fabrikam · Remote", stage: .applied)
        }
    }
}

private struct SampleRow: View {
    let initial: String
    let title: String
    let subtitle: String
    let stage: DesignSystem.Stage

    var body: some View {
        HStack(alignment: .top, spacing: DS.Spacing.ms) {
            Avatar(name: initial)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Text(subtitle).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                HStack(spacing: DS.Spacing.sm) {
                    StageRail(stage: stage)
                    Text(stage.title).typography(.footnote).fontWeight(.semibold).foregroundStyle(stage.text)
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

private struct OnboardingStep3: View {
    var body: some View {
        OnboardingStepLayout(number: 3, title: "See momentum", detail: "One bar shows where the whole search stands and what is moving.") {
            VStack(alignment: .leading, spacing: 10) {
                FlowBar(segments: OnboardingSample.flow)
                Text("23 applications, by stage").typography(.caption).foregroundStyle(DS.Colors.ink3)
            }
            .padding(.vertical, DS.Spacing.md)
            .overlay(alignment: .bottom) { Hairline() }
            SampleFigureRow(label: "Submitted this month", value: "14")
            SampleFigureRow(label: "Interviews", value: "3")
            SampleFigureRow(label: "Offers", value: "1")
        }
    }
}

private struct SampleFigureRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).typography(.body).foregroundStyle(DS.Colors.ink2)
            Spacer()
            Text(value).typography(.headline).monospacedDigit().foregroundStyle(DS.Colors.ink)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

private struct OnboardingStep4: View {
    var body: some View {
        OnboardingStepLayout(number: 4, title: "Use AI deliberately", detail: "AI fills things in. You check them before they count, and it stays optional.", topRule: false) {
            HStack(spacing: DS.Spacing.sm) {
                Icon(.link, size: 16).foregroundStyle(DS.Colors.ink3)
                Text(verbatim: "jobs.lever.co/northwind").typography(.body).foregroundStyle(DS.Colors.ink).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DS.Spacing.ms)
            .frame(minHeight: 44)
            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
            .padding(.bottom, 4)
            SampleReadRow(label: "Company", value: "Northwind")
            SampleReadRow(label: "Location", value: "Remote")
            SampleReadRow(label: "Pay", value: nil)
        }
    }
}

private struct SampleReadRow: View {
    let label: String
    let value: String?

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            Text(label).typography(.caption).foregroundStyle(DS.Colors.ink3).frame(width: 84, alignment: .leading)
            if let value {
                Text(value).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                Spacer()
                Icon(.ai, size: 18).foregroundStyle(DS.Colors.ink2)
            } else {
                ShimmerBar(width: 120)
                Spacer()
            }
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(value.map { "\(label), \($0), filled from the link" } ?? "\(label), reading")
    }
}

private struct OnboardingStep5: View {
    var body: some View {
        OnboardingStepLayout(number: 5, title: "Sync interview timing", detail: "Connect Google Calendar and interviews find their application.") {
            HStack(alignment: .top, spacing: DS.Spacing.ms) {
                Icon(.today, size: 22).foregroundStyle(DS.Colors.ink).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Northwind interview").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                    Text(OnboardingSample.interviewDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                        .typography(.footnote).monospacedDigit().foregroundStyle(DS.Colors.ink2)
                }
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Hairline() }
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                Text("Matched to").typography(.caption).foregroundStyle(DS.Colors.ink3)
                HStack(alignment: .top, spacing: DS.Spacing.ms) {
                    Avatar(name: "Northwind")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Northwind").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        HStack(spacing: 6) {
                            StageDot(stage: .interview)
                            Text("Tech round 2").typography(.footnote).fontWeight(.semibold).foregroundStyle(DesignSystem.Stage.interview.text)
                        }
                    }
                }
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Hairline() }
        }
    }
}

private struct OnboardingStep6: View {
    var body: some View {
        OnboardingStepLayout(number: 6, title: "Unlock referrals", detail: "Import your LinkedIn connections to see who can open a door.") {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                Text("At Northwind, you know").typography(.caption).foregroundStyle(DS.Colors.ink3)
                HStack(alignment: .top, spacing: DS.Spacing.ms) {
                    ContactInitials(initials: "DO")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dana Okafor").typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        Text("Former colleague").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                }
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Hairline() }
            Text("Ask for a referral")
                .font(.system(size: DS.dense(15, mac: 13), weight: .semibold))
                .foregroundStyle(DS.Colors.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
                .padding(.vertical, 14)
                .accessibilityHidden(true)
        }
    }
}

/// Step N, the title, one sentence, then the sample between hairlines.
private struct OnboardingStepLayout<Content: View>: View {
    let number: Int
    let title: String
    let detail: String
    var topRule = true
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Step \(number)").typography(.caption).foregroundStyle(DS.Colors.ink3)
                Text(title).typography(.largeTitle).foregroundStyle(DS.Colors.ink)
                Text(detail).typography(.body).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 0) {
                if topRule { Hairline() }
                content
            }
        }
    }
}

private struct OnboardingCaption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).typography(.section).foregroundStyle(DS.Colors.ink3)
    }
}

/// The app's mark: the kanban glyph on an ink tile.
struct AppMark: View {
    let side: CGFloat

    var body: some View {
        Icon(.pipeline, size: side * 0.53, filled: true)
            .foregroundStyle(DS.Colors.onInk)
            .frame(width: side, height: side)
            .background(DS.Colors.ink, in: RoundedRectangle(cornerRadius: side * 0.295, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Setup

/// Launch your workspace: four rows that open the real screens.
private struct OnboardingSetup: View {
    let progress: OnboardingProgress
    let onAction: (OnboardingAction) -> Void
    @Query(sort: \GoogleCalendarAccount.createdAt) private var calendarAccounts: [GoogleCalendarAccount]
    @Query private var networkImports: [NetworkImportBatch]

    private var hasIntegration: Bool {
        GoogleCalendarConnection.shared.isConnected(to: calendarAccounts.first) || !networkImports.isEmpty
    }

    private var rows: [OnboardingSetupRow.Item] {
        [
            .init(title: "Add your first application", detail: "Everything else builds on a real one.", isDone: progress.hasApplication, action: .addApplication),
            .init(title: "Set up AI", detail: "Add a key so job links fill themselves in.", isDone: progress.hasConfiguredAI, action: .openAISettings),
            .init(title: "Add your resume", detail: "Tailoring and match scores start from it.", isDone: progress.hasSavedResume, action: .openResumeWorkspace),
            .init(title: "Review integrations", detail: "Sync your calendar and import LinkedIn.", isDone: hasIntegration, action: .openIntegrations)
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Launch your workspace").typography(.largeTitle).foregroundStyle(DS.Colors.ink)
                Text("Four things get the app working for you. Each one opens the real screen.")
                    .typography(.body).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Core setup").typography(.headline).foregroundStyle(DS.Colors.ink)
                    Spacer()
                    Text("\(rows.filter(\.isDone).count) of \(rows.count) done").typography(.caption).monospacedDigit().foregroundStyle(DS.Colors.ink3)
                }
                ForEach(rows) { item in
                    OnboardingSetupRow(item: item) { onAction(item.action) }
                }
                Text("You do not need to do all of this today.")
                    .typography(.footnote).foregroundStyle(DS.Colors.ink2).padding(.top, DS.Spacing.ms)
            }
        }
    }
}

/// A check, the title (struck through once done), one line and a caret.
struct OnboardingSetupRow: View {
    struct Item: Identifiable {
        let title: String
        let detail: String
        let isDone: Bool
        let action: OnboardingAction
        var id: String { title }
    }

    let item: Item
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: DS.Spacing.ms) {
                CheckCircle(isOn: item.isDone)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .typography(.body).fontWeight(.semibold)
                        .foregroundStyle(item.isDone ? DS.Colors.ink3 : DS.Colors.ink)
                        .drawnStrike(item.isDone)
                    Text(item.detail).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink2)
            }
            .padding(.vertical, DS.dense(12, mac: 10))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Hairline() }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.isDone ? "Done" : "Not done yet")
    }
}

#Preview {
    OnboardingFlowView(progress: .preview, onAction: { _ in }, onComplete: {}, onSkip: {})
}
