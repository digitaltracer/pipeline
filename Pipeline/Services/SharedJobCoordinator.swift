#if os(iOS)
import Foundation
import PipelineKit
import SwiftData

/// Moves jobs from the share panel into the store when the app is open, and reads the ones the panel didn't.
@MainActor
enum SharedJobCoordinator {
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
        if await queue.readWaitingScreenshots() {
            result = SharedJobIngestor.ingest(from: queue, into: modelContext)
            guard !result.couldNotStart else { return }
        }
        showWaiting(result.unread, in: queue)
        let provider = settingsViewModel.selectedAIProvider
        let reader = SharedJobReader(
            provider: provider,
            model: settingsViewModel.preferredModel(for: provider),
            apiKeys: result.unread.isEmpty ? [] : (try? settingsViewModel.apiKeys(for: provider)) ?? [],
            preferences: settingsViewModel.jobMatchPreferences
        )
        var noConnection: Set<UUID> = []
        if reader.isConfigured {
            for capture in result.unread where queue.reading(for: capture.id)?.retry?.isDue() ?? true {
                guard let reading = await reader.read(capture, after: queue.reading(for: capture.id)) else {
                    // One site may be down while the next one answers.
                    noConnection.insert(capture.id)
                    continue
                }
                do {
                    try queue.saveReading(reading, for: capture.id)
                } catch {
                    print("Shared job \(capture.id): what was read couldn't be kept: \(error)")
                    continue
                }
                result = SharedJobIngestor.ingest(from: queue, into: modelContext)
                guard !result.couldNotStart else { return }
                // The next job would meet the same silence.
                if reading.retry != nil { break }
            }
        }
        showWaiting(result.unread, in: queue, noConnection: noConnection)
        recordCalls(in: queue, modelContext: modelContext)

        let retries = result.unread.compactMap { queue.reading(for: $0.id)?.retry?.nextTryAt }
        let panelIsDone = result.isWaitingForPanel ? Date().addingTimeInterval(SharedJobQueue.readingLease) : nil
        WaitingJobs.shared.tryAgain(.reading, at: (retries + [panelIsDone].compactMap { $0 }).min())
    }

    private static func showWaiting(_ unread: [SharedJobCapture], in queue: SharedJobQueue, noConnection: Set<UUID> = []) {
        WaitingJobs.shared.reading = Dictionary(uniqueKeysWithValues: unread.map { capture in
            let message = noConnection.contains(capture.id) ? "The page didn't load." : queue.reading(for: capture.id)?.retry?.message
            return (capture.id, message ?? "")
        })
    }

    /// Adds the panel's AI calls to AI spend, each once: a record keeps its call's id.
    private static func recordCalls(in queue: SharedJobQueue, modelContext: ModelContext) {
        for capture in queue.captures() {
            guard let receipt = queue.receipt(for: capture.id) else { continue }
            for call in queue.reading(for: capture.id)?.calls ?? [] {
                let id = call.id
                let known = (try? modelContext.fetchCount(FetchDescriptor<AIUsageRecord>(predicate: #Predicate { $0.id == id }))) ?? 0
                guard known == 0, let provider = AIProvider.allCases.first(where: { $0.providerID == call.providerID }) else { continue }
                _ = try? AIUsageLedgerService.record(
                    id: id, feature: call.feature, provider: provider, model: call.model, usage: call.usage,
                    status: call.errorMessage == nil ? .succeeded : .failed, applicationID: receipt.applicationID,
                    startedAt: call.startedAt, finishedAt: call.finishedAt, errorMessage: call.errorMessage, in: modelContext
                )
            }
        }
    }
}
#endif
