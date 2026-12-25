import Foundation
import Observation
import SwiftData
import PipelineKit
import PipelineMCPCore
#if os(macOS)
import AppKit
#endif

/// Listens for the bundled MCP helper that Claude Desktop and Claude Code start. Mac only.
@MainActor
@Observable
final class ClaudeConnectorService {
    static let shared = ClaudeConnectorService()

    private(set) var isListening = false
    private(set) var lastError: String?

    /// Where the helper sits inside this copy of the app; nil on iPhone.
    static var helperPath: String? {
        #if os(macOS)
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/pipeline-mcp").path
        #else
        nil
        #endif
    }

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Constants.UserDefaultsKeys.claudeConnectorEnabled)
    }

    /// The socket this copy of the app listens on; nil on iPhone.
    static var socketPath: String? {
        #if os(macOS)
        PipelineBridgeSocket.forApp().path
        #else
        nil
        #endif
    }

    @ObservationIgnored private var router: ClaudeBridgeRouter?
    @ObservationIgnored private var server: PipelineBridgeSocketServer?
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    /// Called once at launch with the app's container. Every request but a status check is refused while `appLock` is locked.
    func configure(container: ModelContainer, appLock: AppLockCoordinator? = nil) {
        #if os(macOS)
        guard router == nil else { return }
        router = ClaudeBridgeRouter(container: container, isLocked: { appLock?.shouldObscureContent ?? false })
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { ClaudeConnectorService.shared.stop() }
        }
        if Self.isEnabled { start() }
        #endif
    }

    /// Saves the setting and starts or stops listening.
    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Constants.UserDefaultsKeys.claudeConnectorEnabled)
        enabled ? start() : stop()
    }

    private func start() {
        #if os(macOS)
        guard server == nil, let router else { return }
        let server = PipelineBridgeSocketServer(socket: PipelineBridgeSocket.forApp()) { line in
            await router.handle(line)
        }
        do {
            try server.start()
            self.server = server
            isListening = true
            lastError = nil
        } catch {
            isListening = false
            lastError = error.localizedDescription
        }
        #endif
    }

    private func stop() {
        server?.stop()
        server = nil
        isListening = false
    }
}
