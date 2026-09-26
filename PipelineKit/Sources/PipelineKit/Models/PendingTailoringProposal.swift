import Foundation

public enum PendingTailoringProposalError: LocalizedError {
    case encodingFailed
    case tooLarge(byteCount: Int)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Could not store the tailored resume proposal."
        case .tooLarge:
            return "The tailored resume proposal is too large to store. Open the resume editor to tailor this job."
        }
    }
}

/// Batch-generated resume patches held for review in the resume editor.
public struct PendingTailoringProposal: Codable, Sendable, Equatable {
    public static let maxEncodedByteCount = 64 * 1024

    public let result: ResumeTailoringResult
    public let safetyRejectionReasons: [String]
    public let sourceMasterRevisionID: UUID?
    public let jobDescriptionHash: String?
    public let createdAt: Date

    public init(
        result: ResumeTailoringResult,
        safetyRejectionReasons: [String],
        sourceMasterRevisionID: UUID?,
        jobDescriptionHash: String?,
        createdAt: Date = Date()
    ) {
        self.result = result
        self.safetyRejectionReasons = safetyRejectionReasons
        self.sourceMasterRevisionID = sourceMasterRevisionID
        self.jobDescriptionHash = jobDescriptionHash
        self.createdAt = createdAt
    }

    public func isFresh(currentMasterRevisionID: UUID?, currentDescriptionHash: String?) -> Bool {
        guard let sourceMasterRevisionID, let jobDescriptionHash else { return false }
        return sourceMasterRevisionID == currentMasterRevisionID && jobDescriptionHash == currentDescriptionHash
    }

    public func encodedJSON() throws -> String {
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxEncodedByteCount else {
            throw PendingTailoringProposalError.tooLarge(byteCount: data.count)
        }
        guard let json = String(data: data, encoding: .utf8) else {
            throw PendingTailoringProposalError.encodingFailed
        }
        return json
    }

    public static func decode(fromJSON json: String) throws -> PendingTailoringProposal {
        try JSONDecoder().decode(PendingTailoringProposal.self, from: Data(json.utf8))
    }
}
