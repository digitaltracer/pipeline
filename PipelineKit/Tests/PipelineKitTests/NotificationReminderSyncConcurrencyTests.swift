#if DEBUG
import Foundation
import SwiftData
import Testing
import UserNotifications
@testable import PipelineKit

/// Overlapping reminder syncs must keep every model read on the main actor, or the process crashes.
private final class SilentScheduler: NotificationScheduling {
    func add(_ request: UNNotificationRequest) async throws {}
    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
    func removeAllPendingNotificationRequests() {}
    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
}

@Suite(.serialized)
struct NotificationReminderSyncConcurrencyTests {
    @MainActor
    @Test func overlappingReminderSyncsDoNotCrash() async throws {
        let service = NotificationService(testCenter: SuppressibleNotificationCenter(scheduler: SilentScheduler()))
        for _ in 0..<400 {
            let container = try SharedContainer.makeInMemoryModelContainer()
            let seedContext = ModelContext(container)
            for index in 0..<3 {
                let application = JobApplication(companyName: "Company \(index)", role: "Engineer", location: "Remote", status: .interviewing)
                seedContext.insert(application)
                seedContext.insert(ApplicationTask(title: "Task \(index)", dueDate: Date(), application: application))
                seedContext.insert(ApplicationActivity(
                    kind: .interview, occurredAt: Date().addingTimeInterval(4 * 86_400), application: application,
                    interviewStage: .technicalRound2, scheduledDurationMinutes: 45
                ))
            }
            try seedContext.save()

            let applications = try container.mainContext.fetch(FetchDescriptor<JobApplication>())
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<4 {
                    group.addTask { @MainActor in
                        await service.syncReminderState(
                            for: applications, notificationsEnabled: true, timing: .dayBefore
                        )
                    }
                }
            }
        }
    }
}
#endif
