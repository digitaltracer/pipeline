import Foundation
import SwiftData

public enum PipelineImportOrigin: String, Codable, CaseIterable, Identifiable, Sendable {
    case assistant
    case paste
    case file
    case link

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .assistant: return "Assistant"
        case .paste: return "Pasted"
        case .file: return "File"
        case .link: return "Link"
        }
    }
}

/// One applied import item. It stops the same item being applied twice and lists what assistants changed.
@Model
public final class PipelineImportReceipt {
    public var id: UUID = UUID()
    public var sourceKey: String = ""
    public var itemKey: String = ""
    private var itemTypeRawValue: String = PipelineImportItemType.application.rawValue
    private var originRawValue: String = PipelineImportOrigin.paste.rawValue
    public var applicationID: UUID?
    public var summary: String = ""
    public var sourceURL: String?
    public var appliedAt: Date = Date()

    public var itemType: PipelineImportItemType {
        get { PipelineImportItemType(rawValue: itemTypeRawValue) ?? .application }
        set { itemTypeRawValue = newValue.rawValue }
    }

    public var origin: PipelineImportOrigin {
        get { PipelineImportOrigin(rawValue: originRawValue) ?? .paste }
        set { originRawValue = newValue.rawValue }
    }

    public init(
        id: UUID = UUID(),
        sourceKey: String,
        itemKey: String,
        itemType: PipelineImportItemType,
        origin: PipelineImportOrigin,
        applicationID: UUID?,
        summary: String,
        sourceURL: String? = nil,
        appliedAt: Date = Date()
    ) {
        self.id = id
        self.sourceKey = sourceKey
        self.itemKey = itemKey
        self.itemTypeRawValue = itemType.rawValue
        self.originRawValue = origin.rawValue
        self.applicationID = applicationID
        self.summary = summary
        self.sourceURL = sourceURL
        self.appliedAt = appliedAt
    }
}
