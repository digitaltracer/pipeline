import CloudKit
import XCTest
@testable import PipelineKit

@MainActor
final class CloudSyncMonitorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let download = 1, upload = 2

    private func error(_ code: CKError.Code, _ info: [String: Any] = [:]) -> NSError { NSError(domain: CKErrorDomain, code: code.rawValue, userInfo: info) }

    func testRefusedUploadShowsUntilAnUploadWorks() {
        let monitor = CloudSyncMonitor()
        let refused = error(.invalidArguments, [NSLocalizedDescriptionKey: "Cannot create new type CD_PrepPlan in production schema"])
        monitor.record(kind: upload, endDate: now, error: error(.partialFailure, [CKPartialErrorsByItemIDKey: ["a": error(.batchRequestFailed), "b": refused]]))
        guard case .failing(let message, let detail) = monitor.state else { return XCTFail("\(monitor.state)") }
        XCTAssertEqual(message, "iCloud is refusing Pipeline's changes, so they stay on this device.")
        XCTAssertTrue(detail.contains("CD_PrepPlan"), detail)

        monitor.record(kind: download, endDate: now, error: nil)
        guard case .failing = monitor.state else { return XCTFail("a working download hid the refused upload") }
        monitor.record(kind: upload, endDate: now, error: nil)
        XCTAssertEqual(monitor.state, .synced(now))
    }

    func testBeingOfflineIsNotAFailure() {
        let monitor = CloudSyncMonitor()
        monitor.record(kind: upload, endDate: now, error: error(.networkUnavailable))
        XCTAssertEqual(monitor.state, .waiting)
        monitor.record(kind: download, endDate: nil, error: nil)
        XCTAssertEqual(monitor.state, .waiting, "a step that hasn't ended says nothing")
    }

    func testFullStorageAndSignedOutSaySo() {
        for (code, words) in [(CKError.Code.quotaExceeded, "storage is full"), (.notAuthenticated, "isn't signed in")] {
            let monitor = CloudSyncMonitor()
            monitor.record(kind: upload, endDate: now, error: error(code))
            guard case .failing(let message, _) = monitor.state else { return XCTFail("\(code)") }
            XCTAssertTrue(message.contains(words), message)
        }
    }
}
