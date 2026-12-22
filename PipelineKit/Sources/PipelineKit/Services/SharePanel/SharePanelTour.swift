#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Tells the share panel, which gets no launch arguments, that the UI tour is running: the queue and store it should
/// use instead of the real ones, and that AI replies are canned. Compiled only for the simulator, so no build on a
/// phone can take a real shared job for a test one.
public struct SharePanelTour: Codable, Sendable {
    /// Ignored after this, so a tour that never cleaned up can't affect a later debug run.
    public var expiresAt: Date
    /// The canned service answers 400, like a provider that doesn't accept the request.
    public var refusesRequests = false

    public var apiKey: String { refusesRequests ? CannedAI.refusedKey : CannedAI.key }

    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedContainer.appGroupID)?
            .appendingPathComponent("SharePanelTour", isDirectory: true)
    }

    public static var current: SharePanelTour? {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("tour.json")),
              let tour = try? JSONDecoder().decode(SharePanelTour.self, from: data), tour.expiresAt > Date() else { return nil }
        return tour
    }

    public var queueRoot: URL { Self.folder!.appendingPathComponent("SharedJobs", isDirectory: true) }
    public var storeURL: URL { Self.folder!.appendingPathComponent("Tour.store") }

    /// Starts a tour with an empty queue and store, or carries on with the last one's.
    public static func begin(keepingData: Bool, refusesRequests: Bool) {
        guard let folder else { return }
        if !keepingData { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tour = SharePanelTour(
            expiresAt: Date().addingTimeInterval(15 * 60), refusesRequests: refusesRequests
        )
        try? JSONEncoder().encode(tour).write(to: folder.appendingPathComponent("tour.json"), options: .atomic)
    }

    public static func end() {
        guard let folder else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
#endif
