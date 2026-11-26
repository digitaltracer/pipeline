import Foundation
import SwiftData

@Model
public final class DiscoveryBoardScanState {
    @Attribute(.unique) public var boardKey: String = ""
    public var lastCompleteScanAt: Date?
    public var lastAttemptAt: Date?
    public var lastErrorMessage: String?
    public var consecutiveNotFound: Int = 0

    public init(
        boardKey: String,
        lastCompleteScanAt: Date? = nil,
        lastAttemptAt: Date? = nil,
        lastErrorMessage: String? = nil,
        consecutiveNotFound: Int = 0
    ) {
        self.boardKey = boardKey
        self.lastCompleteScanAt = lastCompleteScanAt
        self.lastAttemptAt = lastAttemptAt
        self.lastErrorMessage = lastErrorMessage
        self.consecutiveNotFound = consecutiveNotFound
    }
}
