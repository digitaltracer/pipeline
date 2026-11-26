import Foundation
import Testing
@testable import PipelineKit

private let origin = "chrome-extension://onkppiodpcchcgjcfkpdbaiadjdcaejf/"
private let host = "/Applications/Pipeline.app/Contents/MacOS/PipelineNativeHost"

// MARK: - Launch routing

@Test func nativeHostLaunchModeKeepsChromePathsAndAddsDiscoveryRun() {
    let cases: [([String], NativeHostLaunchMode)] = [
        // Chrome, as today.
        ([host], .chromeMessaging),
        ([host, origin], .chromeMessaging),
        ([host, origin, "--parent-window=0"], .chromeMessaging),
        ([host, "chrome-extension://someoneelse/"], .unauthorizedOrigin("chrome-extension://someoneelse/")),
        ([host, "--unknown-flag"], .unauthorizedOrigin("--unknown-flag")),
        // The flag never overrides a Chrome origin.
        ([host, origin, "--discovery-run"], .chromeMessaging),
        ([host, "chrome-extension://someoneelse/", "--discovery-run"], .unauthorizedOrigin("chrome-extension://someoneelse/")),
        // LaunchAgent, whether launchd passes ProgramArguments as argv or after the program path.
        ([host, "--discovery-run"], .discoveryRun),
        (["PipelineNativeHost", "--discovery-run"], .discoveryRun),
        ([host, "PipelineNativeHost", "--discovery-run"], .discoveryRun),
        // argv[0] alone is never treated as a flag.
        (["--discovery-run"], .chromeMessaging),
        ([], .chromeMessaging)
    ]

    for (arguments, expected) in cases {
        #expect(NativeHostLaunchMode.resolve(arguments: arguments, expectedOrigin: origin) == expected, "\(arguments)")
    }
}

// MARK: - Exit codes and summary

@Test func discoveryHeadlessReportExitsNonZeroOnlyForFailures() {
    var summary = DiscoveryRunSummary()
    summary.newCount = 3
    summary.updatedCount = 1
    summary.succeededBoardCount = 2
    summary.boardErrors = ["lever:acme": "HTTP 500"]
    summary.fetchedSearchSourceIDs = ["remotive", "hn"]
    summary.saveErrorMessage = "disk full"

    let cases: [(DiscoveryRunOutcome, Int32, String)] = [
        (.notDue, 0, "Pipeline discovery: not due"),
        (.nothingToCheck, 0, "Pipeline discovery: nothing to check"),
        (.locked, 0, "Pipeline discovery: skipped, another run is in progress"),
        (.completed(DiscoveryRunSummary(), isFullRun: false), 0, "Pipeline discovery: alert import, 0 new, 0 updated, 0 closed, 0 boards ok"),
        (.completed(summary, isFullRun: true), 0, "Pipeline discovery: full run, 3 new, 1 updated, 0 closed, 2 boards ok, 1 boards failed, sources: hn,remotive, save failed: disk full"),
        (.failed("No discovery settings yet."), 1, "Pipeline discovery: failed: No discovery settings yet.")
    ]

    for (outcome, code, line) in cases {
        #expect(DiscoveryHeadlessReport.exitCode(for: outcome) == code, "\(outcome)")
        #expect(DiscoveryHeadlessReport.summaryLine(for: outcome) == line)
        #expect(!DiscoveryHeadlessReport.summaryLine(for: outcome).contains("\n"))
    }
}

// MARK: - LaunchAgent property list

@Test func discoveryLaunchAgentPlistMatchesTheAgentConstants() throws {
    let plistURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("../../../Pipeline/PipelineNativeHost/\(DiscoveryBackgroundAgent.plistName)")
        .standardizedFileURL
    let data = try Data(contentsOf: plistURL)
    let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

    #expect(plist["Label"] as? String == DiscoveryBackgroundAgent.label)
    #expect(plist["BundleProgram"] as? String == DiscoveryBackgroundAgent.bundleProgram)
    #expect(plist["ProgramArguments"] as? [String] == ["PipelineNativeHost", DiscoveryBackgroundAgent.runArgument])
    #expect(plist["StartInterval"] as? Int == DiscoveryBackgroundAgent.startInterval)
    #expect(plist["RunAtLoad"] as? Bool == false)
    #expect(Set(plist.keys) == ["Label", "BundleProgram", "ProgramArguments", "StartInterval", "RunAtLoad"])

    // The runner's own throttle is what limits fetches to every 12 hours.
    #expect(TimeInterval(DiscoveryBackgroundAgent.startInterval) < DiscoveryRunner.refreshInterval)
    #expect(DiscoveryBackgroundAgent.plistName == "io.github.digitaltracer.pipeline.discovery.plist")
    #expect(NativeHostLaunchMode.resolve(arguments: plist["ProgramArguments"] as? [String] ?? [], expectedOrigin: origin) == .discoveryRun)
}

@Test func discoveryBackgroundChecksPreferenceStaysOnDevice() {
    #expect(!Constants.Sync.syncableUserDefaultsKeys.contains(Constants.UserDefaultsKeys.discoveryBackgroundChecksEnabled))
}
