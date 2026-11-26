import Foundation
import SwiftData

/// On-device store for discovered postings; kept apart from `SharedContainer` so it never syncs, and only the app opens it.
public enum DiscoveryContainer {
    public static let storeFileName = "Discovery.store"

    public static func makeModelContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([
            DiscoveredJob.self,
            DiscoveryBoardScanState.self
        ])

        let modelConfiguration = inMemory
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            : ModelConfiguration(schema: schema, url: resolvedStoreURL(), cloudKitDatabase: .none)

        return try ModelContainer(
            for: schema,
            configurations: [modelConfiguration]
        )
    }

    /// Sits beside the shared store, so it follows the same app-group lookup and Application Support fallback.
    public static func resolvedStoreURL() -> URL {
        SharedContainer.resolvedStoreURL()
            .deletingLastPathComponent()
            .appendingPathComponent(storeFileName)
    }
}
