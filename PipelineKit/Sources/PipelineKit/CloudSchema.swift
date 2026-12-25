#if DEBUG
import CoreData
import SwiftData

/// Gets the development iCloud database ready for a release. Run with `-prepareCloudSchema check` or `upload`; see "Releasing" in the README.
public enum CloudSchema {
    /// Does what the launch argument asks and quits; returns when there is none.
    public static func runIfAsked() {
        guard let step = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["prepareCloudSchema"] as? String else { return }
        do {
            guard ["check", "upload"].contains(step) else { throw CocoaError(.featureUnsupported) }
            let types = try prepare(uploads: step == "upload")
            for type in types { print("CD_\(type.name): \(type.fields.joined(separator: ", "))") }
            print(step == "upload" ? "Uploaded \(types.count) record types to the development database." : "\(types.count) record types are valid. Nothing was sent.")
            exit(0)
        } catch {
            print("Failed: \(error)")
            exit(1)
        }
    }

    /// Checks every synced model, and with `uploads` adds its fields to iCloud. Works on an empty store of its own.
    static func prepare(uploads: Bool) throws -> [(name: String, fields: [String])] {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: SharedContainer.modelTypes) else { throw CocoaError(.persistentStoreIncompatibleSchema) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CloudSchema-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = NSPersistentStoreDescription(url: folder.appendingPathComponent("Schema.store"))
        store.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: Constants.iCloud.containerID)
        store.shouldAddStoreAsynchronously = false
        let container = NSPersistentCloudKitContainer(name: "Schema", managedObjectModel: model)
        container.persistentStoreDescriptions = [store]
        var failure: Error?
        container.loadPersistentStores { failure = $1 }
        if let failure { throw failure }
        defer { container.persistentStoreCoordinator.persistentStores.forEach { try? container.persistentStoreCoordinator.remove($0) } }
        try container.initializeCloudKitSchema(options: uploads ? [] : .dryRun)
        return model.entities.map { (name: $0.name ?? "", fields: $0.propertiesByName.keys.sorted()) }.sorted { $0.name < $1.name }
    }
}
#endif
