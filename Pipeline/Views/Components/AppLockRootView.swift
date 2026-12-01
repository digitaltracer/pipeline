import SwiftUI

#if os(macOS)
import AppKit
#endif

struct AppLockRootView<Content: View>: View {
    @Environment(AppLockCoordinator.self) private var appLockCoordinator
    @Environment(\.scenePhase) private var scenePhase

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ZStack {
            protectedContent

            if appLockCoordinator.shouldObscureContent {
                AppLockOverlayView()
                    .transition(.opacity)
            }
        }
        .task {
            await appLockCoordinator.authenticateIfNeeded()
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appLockCoordinator.handleAppDidBecomeActive()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            appLockCoordinator.handleAppWillResignActive()
        }
        #else
        .onChange(of: scenePhase) { _, newPhase in
            appLockCoordinator.handleProtectedScenePhase(newPhase)
        }
        #endif
    }

    @ViewBuilder
    private var protectedContent: some View {
        if appLockCoordinator.shouldObscureContent {
            content
                .privacySensitive()
                .allowsHitTesting(false)
                .hidden()
        } else {
            content
                .privacySensitive()
        }
    }
}

/// Pipeline is locked: the mark, one line, the unlock button and the result line, per PhoneLock.
private struct AppLockOverlayView: View {
    @Environment(AppLockCoordinator.self) private var appLockCoordinator

    private var mechanism: String { appLockCoordinator.availability.mechanismDescription.lowercased() }

    private var icon: AppIcon {
        if mechanism.contains("face id") { return .faceID }
        if mechanism.contains("touch id") { return .touchID }
        return .lock
    }

    private var buttonTitle: String {
        if mechanism.contains("face id") { return "Unlock with Face ID" }
        if mechanism.contains("touch id") { return "Unlock with Touch ID" }
        if mechanism.contains("optic id") { return "Unlock with Optic ID" }
        return "Unlock with passcode"
    }

    /// The error if there is one, otherwise what unlocking uses or why it can't.
    private var statusLine: String {
        appLockCoordinator.errorMessage ?? appLockCoordinator.availability.supportSummary
    }

    var body: some View {
        ZStack {
            DesignSystem.Colors.ground.ignoresSafeArea()

            VStack(spacing: 0) {
                AppMark(side: 72)
                Text("Pipeline is locked")
                    .typography(.title)
                    .foregroundStyle(DesignSystem.Colors.ink)
                    .padding(.top, 24)
                Text("Unlock to see your job search.")
                    .typography(.body)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .padding(.top, 6)

                Button {
                    Task { await appLockCoordinator.authenticateIfNeeded() }
                } label: {
                    HStack(spacing: 10) {
                        if appLockCoordinator.isAuthenticating {
                            ProgressView().controlSize(.small).tint(DesignSystem.Colors.onInk)
                        } else {
                            Icon(icon, size: 22)
                        }
                        Text(buttonTitle)
                    }
                }
                .buttonStyle(LockButtonStyle())
                .disabled(appLockCoordinator.isAuthenticating || !appLockCoordinator.availability.isAvailable)
                .padding(.top, 28)

                Text(statusLine)
                    .typography(.caption)
                    .foregroundStyle(DesignSystem.Colors.ink3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 300)
                    .padding(.top, 14)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, DesignSystem.dense(100, mac: 40))
        }
    }
}

/// The board's 52pt ink button, 18pt radius, sized to its label.
private struct LockButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: DesignSystem.dense(17, mac: 14), weight: .semibold))
            .foregroundStyle(DesignSystem.Colors.onInk)
            .padding(.horizontal, DesignSystem.dense(26, mac: 20))
            .frame(minHeight: DesignSystem.dense(52, mac: 36))
            .background(DesignSystem.Colors.ink, in: RoundedRectangle(cornerRadius: DesignSystem.dense(18, mac: 10), style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}
