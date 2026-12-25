import PipelineKit
import SwiftData
import SwiftUI

private typealias DS = DesignSystem

private enum FirstRunStep {
    case opening, save, add, done
}

/// The first run: an opening, how to save a job from anywhere, then one real application.
struct OnboardingFlowView: View {
    let onAction: (OnboardingAction) -> Void
    let onComplete: () -> Void

    @State private var stage = LightStage()
    @State private var step = FirstRunStep.opening
    @State private var added: JobApplication?
    @State private var size = CGSize.zero
    @State private var topInset: CGFloat = 0
    @State private var isTyping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            FirstRunLight(stage: stage).ignoresSafeArea()
            content
                .id(step)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .firstRunStep.animation(DS.Motion.ease(0.6).delay(0.2)), removal: .opacity.animation(.easeOut(duration: 0.2))))
        }
        .coordinateSpace(name: FirstRunSpace.name)
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: [CGFloat].self) { [$0.size.width, $0.size.height, $0.safeAreaInsets.top, $0.safeAreaInsets.bottom] } action: { values in
            topInset = values[2]
            size = CGSize(width: values[0], height: values[1] + values[2] + values[3])
            place(animated: false)
        }
        .onAppear {
            stage.reduceMotion = reduceMotion
            if reduceMotion { stage.settle() } else { stage.replay() }
        }
        .onChange(of: isTyping) { place(animated: true) }
        #if os(iOS)
        .statusBarHidden()
        #endif
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .opening:
            FirstRunOpening(stage: stage, onStart: { go(.save) }, onSkip: onComplete)
        case .save:
            #if os(iOS)
            FirstRunShareStep(onSave: { stage.fly(from: $0, bend: 70) }, onNext: { go(.add) })
            #else
            FirstRunBrowserStep(onSetUp: { onComplete(); onAction(.openIntegrations) }, onNext: { go(.add) })
            #endif
        case .add:
            FirstRunAddStep(isTyping: $isTyping, onLater: onComplete) { application, point in
                added = application
                stage.fly(from: point, bend: -110)
                go(.done)
            }
        case .done:
            if let added { FirstRunDoneStep(application: added, onFinish: onComplete) }
        }
    }

    private func go(_ next: FirstRunStep) {
        stage.settle()
        step = next
        place(animated: true)
    }

    /// Where the mark sits for each step, in the coordinates of the whole screen.
    private func place(animated: Bool) {
        guard size.width > 0 else { return }
        stage.size = size
        let pose: LightStage.Pose
        switch step {
        case .opening:
            let scale = min(1, size.height / DS.dense(844, mac: 760))
            stage.openingPose = .init(center: CGPoint(x: size.width / 2, y: size.height * DS.dense(0.47, mac: 0.45)), size: DS.dense(326, mac: 350) * scale)
            pose = .init(center: CGPoint(x: size.width / 2, y: size.height * DS.dense(0.355, mac: 0.335)), size: DS.dense(272, mac: 286) * scale)
        #if os(macOS)
        case .save:
            pose = .init(center: CGPoint(x: FirstRunBrowserStep.leading + 58, y: size.height / 2 - 178), size: 128)
        #endif
        default:
            // The keyboard needs the room, so the mark leaves while someone types.
            let y = isTyping ? -110 : topInset + FirstRunPage<EmptyView, EmptyView>.markHeight / 2
            pose = .init(center: CGPoint(x: size.width / 2, y: y), size: 112)
        }
        if step != .opening, stage.openingPose != nil { stage.leaveOpening(to: pose) } else { stage.move(to: pose, animated: animated) }
    }
}

private enum FirstRunSpace {
    static let name = "first-run"
}

private struct FirstRunStepModifier: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1).blur(radius: hidden ? 10 : 0).offset(y: hidden ? 14 : 0)
    }
}

private extension AnyTransition {
    static var firstRunStep: AnyTransition {
        .modifier(active: FirstRunStepModifier(hidden: true), identity: FirstRunStepModifier(hidden: false))
    }
}

// MARK: - Opening

private struct FirstRunOpening: View {
    let stage: LightStage
    let onStart: () -> Void
    let onSkip: () -> Void
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private let title = ["See", "every", "job", "through"]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: onSkip)
                    .buttonStyle(.ghost)
                    .accessibilityLabel("Skip the introduction")
                    .accessibilityIdentifier("Skip Tour")
            }
            Spacer(minLength: 0)
            VStack(spacing: 14) {
                HStack(spacing: 9) {
                    ForEach(title.indices, id: \.self) { index in
                        Text(title[index]).modifier(FirstRunReveal(shown: shown, delay: Double(index) * 0.09))
                    }
                }
                .font(.system(size: DS.dense(37, mac: 44), weight: .medium))
                .tracking(-1.2)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(DS.Colors.ink)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Text("Your whole search in one line, and a short\nlist each morning of what needs you.")
                    .firstRunLede()
                    .modifier(FirstRunReveal(shown: shown, delay: 0.5))
                Button(action: onStart) {
                    Text("Get started").frame(maxWidth: DS.dense(.infinity, mac: 120))
                }
                .buttonStyle(.ink)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 18)
                .modifier(FirstRunReveal(shown: shown, delay: 0.75))
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, DS.Spacing.sm)
        .padding(.bottom, DS.dense(14, mac: 60))
        .contentShape(Rectangle())
        .onTapGesture {
            stage.hurry()
            shown = true
        }
        .task {
            if !reduceMotion, !voiceOver { try? await Task.sleep(for: .seconds(LightStage.wordsDelay)) }
            shown = true
        }
    }
}

/// Words rise from below and come into focus one after another.
private struct FirstRunReveal: ViewModifier {
    let shown: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .blur(radius: shown || reduceMotion ? 0 : 12)
            .offset(y: shown || reduceMotion ? 0 : 90)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : DS.Motion.ease(1.25).delay(delay), value: shown)
    }
}

// MARK: - Steps

private extension View {
    func firstRunLede() -> some View {
        font(.system(size: 16)).lineSpacing(3).foregroundStyle(DS.Colors.ink2)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}

/// A step under the mark: a heading, one line, the content, then the buttons.
private struct FirstRunPage<Content: View, Buttons: View>: View {
    let title: String
    var detail: String?
    var showsMark = true
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    static var markHeight: CGFloat { DS.dense(150, mac: 190) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: DS.Spacing.lg) {
                    VStack(spacing: 10) {
                        Text(title)
                            .font(.system(size: 30, weight: .semibold)).tracking(-0.8)
                            .foregroundStyle(DS.Colors.ink)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if let detail { Text(detail).firstRunLede() }
                    }
                    content
                }
                .padding(.top, showsMark ? Self.markHeight : DS.Spacing.sm)
                .padding(.bottom, DS.Spacing.md)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 4) { buttons }
                .frame(maxWidth: 440)
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.bottom, DS.dense(14, mac: 44))
    }
}

#if os(iOS)
/// A stand-in for the share sheet, to try Save to Pipeline once before needing it.
private struct FirstRunShareStep: View {
    let onSave: (CGPoint) -> Void
    let onNext: () -> Void
    @State private var saved = false
    @State private var origin = CGPoint.zero
    @State private var asking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FirstRunPage(
            title: "Save a job from\nwherever you find it",
            detail: saved ? "That's all it takes, from LinkedIn,\nSafari or a screenshot." : "Share it, then pick Save to Pipeline. Try it now."
        ) {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                HStack(spacing: DS.Spacing.ms) {
                    Avatar(name: "Northwind")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Senior Backend Engineer").typography(.body).fontWeight(.semibold)
                        Text("Northwind · Remote").typography(.footnote).opacity(0.72)
                    }
                }
                .accessibilityElement(children: .combine)
                HStack(alignment: .top, spacing: 0) {
                    action("Copy") { Image(systemName: "doc.on.doc").font(.system(size: 24, weight: .light)) }
                        .accessibilityHidden(true)
                    action("Add to\nReading List") { Image(systemName: "eyeglasses").font(.system(size: 24, weight: .light)) }
                        .accessibilityHidden(true)
                    Button(action: save) {
                        action(saved ? "Saved" : "Save to\nPipeline", highlighted: !saved) {
                            Image("Line/mark").resizable().frame(width: 40, height: 40)
                        }
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(!saved)
                    .accessibilityLabel(saved ? "Saved" : "Save to Pipeline")
                    .accessibilityIdentifier("try-save")
                }
            }
            .foregroundStyle(.white)
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: 0x3A3C43), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
            .padding(.top, DS.Spacing.md)
        } buttons: {
            Button(action: onNext) { Text(saved ? "Next" : "Skip").frame(maxWidth: .infinity) }
                .buttonStyle(saved ? .ink : .quiet)
                .controlSize(.large)
                .accessibilityIdentifier("first-run-next")
        }
        .onAppear { asking = true }
    }

    private func save() {
        onSave(origin)
        Task {
            if !reduceMotion { try? await Task.sleep(for: .seconds(LightStage.flightDuration)) }
            withAnimation(DS.Motion.standard(0.3, reduceMotion: reduceMotion)) { saved = true }
        }
    }

    private func action<Glyph: View>(_ title: String, highlighted: Bool = false, @ViewBuilder glyph: () -> Glyph) -> some View {
        VStack(spacing: 9) {
            glyph()
                .foregroundStyle(highlighted ? Color.black : .white)
                .frame(width: 66, height: 66)
                .background(highlighted ? .white : .white.opacity(0.14), in: Circle())
                .background {
                    if highlighted, !reduceMotion {
                        Circle().stroke(.white, lineWidth: 2)
                            .scaleEffect(asking ? 1.45 : 1).opacity(asking ? 0 : 0.6)
                            .animation(.easeOut(duration: 1.9).repeatForever(autoreverses: false), value: asking)
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FirstRunSpace.name)) } action: { frame in
                    if highlighted { origin = CGPoint(x: frame.midX, y: frame.midY) }
                }
            Text(title)
                .font(.system(size: 13, weight: highlighted ? .semibold : .regular))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
#else
/// On the Mac a job is saved with the browser button.
private struct FirstRunBrowserStep: View {
    let onSetUp: () -> Void
    let onNext: () -> Void

    static let leading: CGFloat = 72

    var body: some View {
        HStack(spacing: 64) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Save a job without leaving the page")
                    .font(.system(size: 34, weight: .semibold)).tracking(-0.9)
                    .foregroundStyle(DS.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("The browser button reads the posting and files it here. Works in Chrome and Safari.")
                    .font(.system(size: 16)).lineSpacing(3).foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Set up the browser button", action: onSetUp).buttonStyle(.ink).keyboardShortcut(.defaultAction)
                    Button("Later", action: onNext).buttonStyle(.ghost).accessibilityIdentifier("first-run-next")
                }
                .controlSize(.large)
                .padding(.top, 14)
            }
            .frame(width: 330)
            .padding(.top, 150)
            page
        }
        .padding(.leading, Self.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipped()
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: "jobs.lever.co/northwind").font(.system(size: 13)).foregroundStyle(DS.Colors.ink2)
                    .padding(.horizontal, 14).frame(width: 300, height: 32, alignment: .leading)
                    .background(DS.Colors.inset, in: Capsule())
                Spacer()
                Image("Line/mark").resizable().frame(width: 22, height: 22).foregroundStyle(DS.Colors.onInk)
                    .frame(width: 34, height: 34)
                    .background(DS.Colors.ink, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 16).frame(height: 52)
            Hairline()
            VStack(alignment: .leading, spacing: 12) {
                Text("Senior Backend Engineer").font(.system(size: 22, weight: .semibold)).foregroundStyle(DS.Colors.ink)
                Text("Northwind · Remote").foregroundStyle(DS.Colors.ink2)
                ForEach([330, 360, 270, 340, 210], id: \.self) { width in
                    Capsule().fill(DS.Colors.inset).frame(width: width, height: 9)
                }
            }
            .padding(32)
            Spacer(minLength: 0)
        }
        .frame(width: 560, height: 480, alignment: .topLeading)
        .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(DS.Colors.line2, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 11) {
                    Avatar(name: "Northwind")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Senior Backend Engineer").font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.Colors.ink)
                        Text("Northwind · Remote").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                }
                Text("Save to Pipeline").font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.Colors.onInk)
                    .frame(maxWidth: .infinity, minHeight: 38).background(DS.Colors.ink, in: Capsule())
            }
            .padding(16).frame(width: 260)
            .background(Color(hex: 0x23252C), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(DS.Colors.line2, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 24, y: 16)
            .padding(.top, 60).padding(.trailing, 14)
        }
        .accessibilityHidden(true)
    }
}
#endif

/// Company, role, location and stage: enough for a real record.
private struct FirstRunAddStep: View {
    @Binding var isTyping: Bool
    let onLater: () -> Void
    let onAdded: (JobApplication, CGPoint) -> Void

    @State private var viewModel = AddEditApplicationViewModel()
    @State private var origin = CGPoint.zero
    @State private var errorMessage: String?
    @FocusState private var focus: Field?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Field { case company, role, location }
    private let stages: [ApplicationStatus] = [.saved, .applied, .interviewing]

    var body: some View {
        FirstRunPage(title: "Now add a real one", detail: isTyping ? nil : "Something you have saved,\napplied to or heard back from.", showsMark: !isTyping) {
            VStack(spacing: 0) {
                field("Company", prompt: "Northwind", text: $viewModel.companyName, tag: .company, next: .role)
                Hairline()
                field("Role", prompt: "Senior Backend Engineer", text: $viewModel.role, tag: .role, next: .location)
                Hairline()
                field("Location", prompt: "Remote", text: $viewModel.location, tag: .location, next: nil)
            }
            .appCard(cornerRadius: DS.Radius.card, shadow: false)
            VStack(spacing: 6) {
                Text("Where does it stand?").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                HStack(spacing: DS.Spacing.sm) {
                    ForEach(stages) { status in
                        Chip(title: status.displayName, stage: DS.Stage(status), isOn: viewModel.status == status) { viewModel.status = status }
                    }
                }
            }
            if let errorMessage {
                Text(errorMessage).typography(.footnote).foregroundStyle(DS.Colors.destructive).multilineTextAlignment(.center)
            }
        } buttons: {
            Button(action: add) { Text("Add it").frame(maxWidth: .infinity) }
                .buttonStyle(.ink)
                .controlSize(.large)
                .disabled(!viewModel.isValid)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("first-run-add")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FirstRunSpace.name)) } action: { origin = CGPoint(x: $0.midX, y: $0.midY) }
            Button("I'll do this later", action: onLater)
                .buttonStyle(.ghost)
        }
        #if os(iOS)
        .onChange(of: focus) { _, field in
            withAnimation(DS.Motion.standard(0.4, reduceMotion: reduceMotion)) { isTyping = field != nil }
        }
        #endif
    }

    private func field(_ label: String, prompt: String, text: Binding<String>, tag: Field, next: Field?) -> some View {
        HStack(spacing: DS.Spacing.ms) {
            Text(label).typography(.body).foregroundStyle(DS.Colors.ink3).frame(width: 78, alignment: .leading)
            TextField(label, text: text, prompt: Text(prompt).foregroundColor(DS.Colors.ink3))
                .textFieldStyle(.plain)
                .font(.system(size: DS.dense(16, mac: 14), weight: .medium))
                .foregroundStyle(DS.Colors.ink)
                .focused($focus, equals: tag)
                .submitLabel(next == nil ? .done : .next)
                .onSubmit { focus = next }
                .autocorrectionDisabled()
                .accessibilityIdentifier("first-run-\(label.lowercased())")
        }
        .padding(.horizontal, DS.Spacing.md)
        .frame(minHeight: DS.dense(54, mac: 44))
    }

    private func add() {
        focus = nil
        do {
            onAdded(try viewModel.save(context: modelContext).application, origin)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The new application with its stage lit, and what comes next for it.
private struct FirstRunDoneStep: View {
    let application: JobApplication
    let onFinish: () -> Void

    private var next: String {
        if let next = ApplicationNext(application) { return next.title }
        return application.status == .interviewing ? "Add the interview time" : "Apply, or set a date to decide"
    }

    var body: some View {
        FirstRunPage(title: "\(application.companyName) is in") {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: DS.Spacing.ms) {
                    Avatar(name: application.companyName)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(application.role).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                        Text("\(application.companyName) · \(application.location)").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                    .lineLimit(1)
                }
                if let stage = DS.Stage(application.status) { StageTrack(stage: stage) }
                Hairline()
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Next").typography(.caption).foregroundStyle(DS.Colors.ink3)
                    Text(next).typography(.footnote).fontWeight(.semibold).foregroundStyle(DS.Colors.ink)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .appCard(cornerRadius: DS.Radius.card, shadow: false)
            Text("That's all the setup there is. Your resume, AI key and calendar can wait until you need them.")
                .font(.system(size: 15)).lineSpacing(3).foregroundStyle(DS.Colors.ink2)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button(action: onFinish) { Text("Go to Today").frame(maxWidth: .infinity) }
                .buttonStyle(.ink)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("first-run-finish")
        }
    }
}

// MARK: - Shared pieces

/// The app's mark: a job arriving in the P, the same drawing as the app icon.
struct AppMark: View {
    let side: CGFloat

    var body: some View {
        Image("AppMark").resizable().frame(width: side, height: side).accessibilityHidden(true)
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
    OnboardingFlowView(onAction: { _ in }, onComplete: {})
}
