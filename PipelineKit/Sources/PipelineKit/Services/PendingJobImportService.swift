import Foundation

public struct PendingJobImport: Identifiable, Sendable, Codable, Equatable {
    public var id: UUID
    public var capturedPage: JobCapturedPage
    public var createdAt: Date
    public var savedApplicationID: UUID?
    public var savedAttachmentIDs: [UUID]?
    public var autoPresented: Bool?

    public init(
        id: UUID = UUID(),
        capturedPage: JobCapturedPage,
        createdAt: Date = Date(),
        savedApplicationID: UUID? = nil,
        savedAttachmentIDs: [UUID]? = nil,
        autoPresented: Bool? = nil
    ) {
        self.id = id
        self.capturedPage = capturedPage
        self.createdAt = createdAt
        self.savedApplicationID = savedApplicationID
        self.savedAttachmentIDs = savedAttachmentIDs
        self.autoPresented = autoPresented
    }
}

public enum PendingJobImportError: LocalizedError, Equatable {
    case storageUnavailable
    case tooManyCaptures(limit: Int)
    case capturesTooLarge

    public var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return "Pipeline shared storage is unavailable."
        case .tooManyCaptures(let limit):
            return "Pipeline already has \(limit) captures waiting. Review or discard some in Pipeline before capturing more."
        case .capturesTooLarge:
            return "Pipeline's waiting captures are too large to store another one. Review or discard some in Pipeline, or capture without attachments."
        }
    }
}

public enum PendingJobImportService {
    private static let importsKey = "PendingJobImportService.imports"
    public static let reviewURLString = "pipeline://job-imports/review"
    public static let maxImportCount = 20
    public static let maxTotalEncodedBytes = 25 * 1024 * 1024

    public static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: SharedContainer.appGroupID)
    }

    /// Replaces any capture of the same URL, keeping its ID and save progress; throws instead of dropping existing captures.
    public static func enqueue(
        _ capturedPage: JobCapturedPage,
        in defaults: UserDefaults? = sharedDefaults
    ) throws -> PendingJobImport {
        var imports = loadAll(in: defaults)
        let replaced = imports.first { $0.capturedPage.url == capturedPage.url }
        let importItem = PendingJobImport(
            id: replaced?.id ?? UUID(),
            capturedPage: capturedPage,
            savedApplicationID: replaced?.savedApplicationID,
            savedAttachmentIDs: replaced?.savedAttachmentIDs
        )
        imports.removeAll { $0.capturedPage.url == capturedPage.url }
        imports.insert(importItem, at: 0)

        guard imports.count <= maxImportCount else {
            throw PendingJobImportError.tooManyCaptures(limit: maxImportCount)
        }
        let data = try JSONEncoder().encode(imports)
        guard data.count <= maxTotalEncodedBytes else {
            throw PendingJobImportError.capturesTooLarge
        }
        try write(data, to: defaults)
        return importItem
    }

    public static func loadLatest(in defaults: UserDefaults? = sharedDefaults) -> PendingJobImport? {
        loadAll(in: defaults).sorted { $0.createdAt > $1.createdAt }.first
    }

    public static func load(id: UUID, in defaults: UserDefaults? = sharedDefaults) -> PendingJobImport? {
        loadAll(in: defaults).first { $0.id == id }
    }

    public static func remove(id: UUID, in defaults: UserDefaults? = sharedDefaults) {
        var imports = loadAll(in: defaults)
        imports.removeAll { $0.id == id }
        try? save(imports, to: defaults)
    }

    /// Re-reads storage and mutates one capture so concurrent enqueues are preserved.
    @discardableResult
    public static func update(
        id: UUID,
        in defaults: UserDefaults? = sharedDefaults,
        _ mutate: (inout PendingJobImport) -> Void
    ) throws -> PendingJobImport? {
        var imports = loadAll(in: defaults)
        guard let index = imports.firstIndex(where: { $0.id == id }) else { return nil }
        mutate(&imports[index])
        try save(imports, to: defaults)
        return imports[index]
    }

    /// Marks every not-yet-presented capture as presented and returns those captures.
    @discardableResult
    public static func claimUnpresented(in defaults: UserDefaults? = sharedDefaults) -> [PendingJobImport] {
        var imports = loadAll(in: defaults)
        let unpresentedIDs = Set(imports.filter { $0.autoPresented != true }.map(\.id))
        guard !unpresentedIDs.isEmpty else { return [] }

        for index in imports.indices where unpresentedIDs.contains(imports[index].id) {
            imports[index].autoPresented = true
        }
        try? save(imports, to: defaults)
        return imports.filter { unpresentedIDs.contains($0.id) }
    }

    public static func loadAll(in defaults: UserDefaults? = sharedDefaults) -> [PendingJobImport] {
        guard let defaults, let data = defaults.data(forKey: importsKey) else {
            return []
        }

        return (try? JSONDecoder().decode([PendingJobImport].self, from: data)) ?? []
    }

    private static func save(_ imports: [PendingJobImport], to defaults: UserDefaults?) throws {
        try write(JSONEncoder().encode(imports), to: defaults)
    }

    private static func write(_ data: Data, to defaults: UserDefaults?) throws {
        guard let defaults else {
            throw PendingJobImportError.storageUnavailable
        }
        defaults.set(data, forKey: importsKey)
    }
}

public extension Notification.Name {
    static let pipelinePendingJobImportDidChange = Notification.Name("pipelinePendingJobImportDidChange")
}
