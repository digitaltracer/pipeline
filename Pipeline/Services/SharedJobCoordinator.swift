#if os(iOS)
import Foundation
import PipelineKit
import SwiftData

/// Moves jobs from the share panel into the store when the app is open, and reads the ones the panel didn't.
@MainActor
enum SharedJobCoordinator {
    private static var laterPass: Task<Void, Never>?

    /// Nil during the UI tour, except in the walk that drives the share sheet, which has a queue of its own.
    static var queue: SharedJobQueue? {
        UITestSupport.usesIsolatedStore && !UITestSupport.usesShareTour ? nil : SharedJobQueue.shared
    }

    static func shareSettings(_ settings: SharePanelSettings) {
        guard let queue else { return }
        do {
            try settings.save(to: queue)
        } catch {
            print("Share panel settings not saved: \(error)")
        }
    }

    /// Call while the app is open and unlocked, one pass at a time. New jobs get their score from the usual automatic scoring.
    static func run(modelContext: ModelContext, settingsViewModel: SettingsViewModel) async {
        guard let queue else { return }
        var result = SharedJobIngestor.ingest(from: queue, into: modelContext)
        guard !result.couldNotStart else { return }
        let provider = settingsViewModel.selectedAIProvider
        let reader = SharedJobReader(
            provider: provider,
            model: settingsViewModel.preferredModel(for: provider),
            apiKeys: result.unread.isEmpty ? [] : (try? settingsViewModel.apiKeys(for: provider)) ?? [],
            preferences: settingsViewModel.jobMatchPreferences
        )
        if reader.isConfigured {
            for capture in result.unread {
                guard let reading = await reader.read(capture, after: queue.reading(for: capture.id)) else { break }
                do {
                    try queue.saveReading(reading, for: capture.id)
                } catch {
                    print("Shared job \(capture.id): what was read couldn't be kept: \(error)")
                    continue
                }
                result = SharedJobIngestor.ingest(from: queue, into: modelContext)
                guard !result.couldNotStart else { return }
            }
        }
        recordCalls(in: queue, modelContext: modelContext)

        laterPass?.cancel()
        if result.isWaitingForPanel {
            laterPass = Task {
                try? await Task.sleep(for: .seconds(SharedJobQueue.readingLease))
                guard !Task.isCancelled else { return }
                NotificationCenter.default.post(name: .sharedJobsNeedAnotherPass, object: nil)
            }
        }
    }

    /// Adds the panel's AI calls to AI spend, each once: a record keeps its call's id.
    private static func recordCalls(in queue: SharedJobQueue, modelContext: ModelContext) {
        for capture in queue.captures() where queue.receipt(for: capture.id) != nil {
            for call in queue.reading(for: capture.id)?.calls ?? [] {
                let id = call.id
                let known = (try? modelContext.fetchCount(FetchDescriptor<AIUsageRecord>(predicate: #Predicate { $0.id == id }))) ?? 0
                guard known == 0, let provider = AIProvider.allCases.first(where: { $0.providerID == call.providerID }) else { continue }
                _ = try? AIUsageLedgerService.record(
                    id: id, feature: call.feature, provider: provider, model: call.model, usage: call.usage,
                    status: call.errorMessage == nil ? .succeeded : .failed, applicationID: capture.id,
                    startedAt: call.startedAt, finishedAt: call.finishedAt, errorMessage: call.errorMessage, in: modelContext
                )
            }
        }
    }
}

extension Notification.Name {
    static let sharedJobsNeedAnotherPass = Notification.Name("sharedJobsNeedAnotherPass")
}
#endif
