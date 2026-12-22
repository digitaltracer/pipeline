import Foundation

/// An import waiting in the review screen, kept as the JSON it arrived as so it is checked again when opened.
public struct PendingPipelineImport: Identifiable, Sendable, Codable, Equatable {
    public var id: UUID
    public var json: String
    public var originRawValue: String
    /// Items still waiting for a person; nil means all of them.
    public var pendingIndices: [Int]?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        json: String,
        origin: PipelineImportOrigin,
        pendingIndices: [Int]? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.json = json
        self.originRawValue = origin.rawValue
        self.pendingIndices = pendingIndices
        self.createdAt = createdAt
    }

    public var origin: PipelineImportOrigin {
        PipelineImportOrigin(rawValue: originRawValue) ?? .paste
    }
}

public enum PendingPipelineImportError: LocalizedError, Equatable {
    case storageUnavailable
    case tooMany(limit: Int)
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return "Pipeline shared storage is unavailable."
        case .tooMany(let limit):
            return "Pipeline already has \(limit) imports waiting for review. Review or discard some in Pipeline first."
        case .tooLarge:
            return "Pipeline's waiting imports are too large to store another one. Review or discard some in Pipeline first."
        }
    }
}

/// The review screen's waiting list, in the shared app group so every process sees it.
public enum PendingPipelineImportService {
    private static let storageKey = "PendingPipelineImportService.imports"
    public static let maxCount = 20
    public static let maxTotalBytes = 5 * 1024 * 1024
    public static let reviewURLString = "pipeline://imports/review"

    public static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: SharedContainer.appGroupID)
    }

    @discardableResult
    public static func enqueue(
        _ pending: PendingPipelineImport,
        in defaults: UserDefaults? = sharedDefaults
    ) throws -> PendingPipelineImport {
        var all = loadAll(in: defaults)
        all.insert(pending, at: 0)
        guard all.count <= maxCount else { throw PendingPipelineImportError.tooMany(limit: maxCount) }
        try save(all, to: defaults)
        return pending
    }

    /// Newest first.
    public static func loadAll(in defaults: UserDefaults? = sharedDefaults) -> [PendingPipelineImport] {
        guard let defaults, let data = defaults.data(forKey: storageKey) else { return [] }
        let all = (try? JSONDecoder().decode([PendingPipelineImport].self, from: data)) ?? []
        return all.sorted { $0.createdAt > $1.createdAt }
    }

    public static func load(id: UUID, in defaults: UserDefaults? = sharedDefaults) -> PendingPipelineImport? {
        loadAll(in: defaults).first { $0.id == id }
    }

    public static func remove(id: UUID, in defaults: UserDefaults? = sharedDefaults) {
        var all = loadAll(in: defaults)
        all.removeAll { $0.id == id }
        try? save(all, to: defaults)
    }

    /// Keeps only the items still waiting; removes the import when none are left.
    public static func setPendingIndices(
        _ indices: [Int],
        for id: UUID,
        in defaults: UserDefaults? = sharedDefaults
    ) throws {
        var all = loadAll(in: defaults)
        guard let position = all.firstIndex(where: { $0.id == id }) else { return }
        if indices.isEmpty {
            all.remove(at: position)
        } else {
            all[position].pendingIndices = indices.sorted()
        }
        try save(all, to: defaults)
    }

    private static func save(_ all: [PendingPipelineImport], to defaults: UserDefaults?) throws {
        guard let defaults else { throw PendingPipelineImportError.storageUnavailable }
        let data = try JSONEncoder().encode(all)
        guard data.count <= maxTotalBytes else { throw PendingPipelineImportError.tooLarge }
        defaults.set(data, forKey: storageKey)
    }
}
