import Foundation

/// The macOS LaunchAgent that runs discovery through the embedded native host while the user is logged in.
public enum DiscoveryBackgroundAgent {
    public static let label = "io.github.digitaltracer.pipeline.discovery"
    /// The file in the app's Contents/Library/LaunchAgents that `SMAppService.agent(plistName:)` registers.
    public static let plistName = "\(label).plist"
    public static let runArgument = "--discovery-run"
    public static let bundleProgram = "Contents/MacOS/PipelineNativeHost"
    /// launchd wakes it this often; the shared 12-hour throttle decides whether a run fetches.
    public static let startInterval = 7_200
}

/// How the native host executable was launched.
public enum NativeHostLaunchMode: Equatable, Sendable {
    case discoveryRun
    case chromeMessaging
    /// Chrome passes the caller's origin first; anything but the Pipeline extension is refused.
    case unauthorizedOrigin(String)

    /// The discovery flag is only honoured when no Chrome origin is present, so Chrome launches behave exactly as before.
    public static func resolve(arguments: [String], expectedOrigin: String) -> NativeHostLaunchMode {
        let passed = Array(arguments.dropFirst())
        if passed.contains(DiscoveryBackgroundAgent.runArgument),
           !passed.contains(where: { $0.hasPrefix("chrome-extension://") }) {
            return .discoveryRun
        }
        if let callerOrigin = passed.first, callerOrigin != expectedOrigin {
            return .unauthorizedOrigin(callerOrigin)
        }
        return .chromeMessaging
    }
}

/// Exit status and the one stderr line a headless discovery run reports.
public enum DiscoveryHeadlessReport {
    /// Zero for every outcome except a failure, so launchd only logs real problems.
    public static func exitCode(for outcome: DiscoveryRunOutcome) -> Int32 {
        if case .failed = outcome {
            return 1
        }
        return 0
    }

    public static func summaryLine(for outcome: DiscoveryRunOutcome) -> String {
        let prefix = "Pipeline discovery:"
        switch outcome {
        case .notDue:
            return "\(prefix) not due"
        case .nothingToCheck:
            return "\(prefix) nothing to check"
        case .locked:
            return "\(prefix) skipped, another run is in progress"
        case .failed(let message):
            return "\(prefix) failed: \(message)"
        case .completed(let summary, let isFullRun):
            var parts = [
                isFullRun ? "full run" : "alert import",
                "\(summary.newCount) new",
                "\(summary.updatedCount) updated",
                "\(summary.closedCount) closed",
                "\(summary.succeededBoardCount) boards ok"
            ]
            if !summary.boardErrors.isEmpty {
                parts.append("\(summary.boardErrors.count) boards failed")
            }
            if !summary.fetchedSearchSourceIDs.isEmpty {
                parts.append("sources: \(summary.fetchedSearchSourceIDs.sorted().joined(separator: ","))")
            }
            if !summary.searchSourceErrors.isEmpty {
                parts.append("\(summary.searchSourceErrors.count) sources failed")
            }
            if let saveError = summary.saveErrorMessage {
                parts.append("save failed: \(saveError)")
            }
            return "\(prefix) " + parts.joined(separator: ", ")
        }
    }
}
