#if DEBUG
import Foundation
import Testing
import UserNotifications
@testable import PipelineKit

private final class RecordingScheduler: NotificationScheduling {
    var calls: [String] = []

    func add(_ request: UNNotificationRequest) async throws { calls.append("add \(request.identifier)") }
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) { calls.append("remove pending") }
    func removeAllPendingNotificationRequests() { calls.append("remove all") }
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) { calls.append("remove delivered") }
}

@Suite(.serialized)
struct NotificationSuppressionTests {
    private let request = UNNotificationRequest(identifier: "followup-test", content: UNMutableNotificationContent(), trigger: nil)

    @Test func suppressedCenterNeitherAddsNorRemoves() async throws {
        let scheduler = RecordingScheduler()
        let center = SuppressibleNotificationCenter(scheduler: scheduler)
        NotificationService.isSuppressed = true
        defer { NotificationService.isSuppressed = false }

        try await center.add(request)
        center.removePendingNotificationRequests(withIdentifiers: ["followup-test"])
        center.removeAllPendingNotificationRequests()
        center.removeDeliveredNotifications(withIdentifiers: ["followup-test"])

        #expect(scheduler.calls.isEmpty)
    }

    @Test func unsuppressedCenterForwards() async throws {
        let scheduler = RecordingScheduler()
        let center = SuppressibleNotificationCenter(scheduler: scheduler)
        NotificationService.isSuppressed = false

        try await center.add(request)
        center.removePendingNotificationRequests(withIdentifiers: ["followup-test"])

        #expect(scheduler.calls == ["add followup-test", "remove pending"])
    }
}
#endif
