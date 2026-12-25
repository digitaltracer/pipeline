import CloudKit
import CoreData
import Observation

/// Whether iCloud is taking what the app sends. SwiftData starts sync but never says when a later step is refused.
@MainActor
@Observable
public final class CloudSyncMonitor {
    public static let shared = CloudSyncMonitor()

    public enum State: Equatable {
        case waiting
        case synced(Date)
        case failing(message: String, detail: String)
    }

    public private(set) var state: State = .waiting
    /// By kind of step, so a working download doesn't hide a refused upload.
    private var failures: [Int: State] = [:]
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {}

    /// Call before the store opens, so its first steps are heard.
    public func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return }
            let (kind, endDate, error) = (event.type.rawValue, event.endDate, event.error as NSError?)
            MainActor.assumeIsolated { self?.record(kind: kind, endDate: endDate, error: error) }
        }
    }

    func record(kind: Int, endDate: Date?, error: NSError?) {
        guard let endDate else { return }
        if let error {
            let cause = Self.cause(of: error)
            // Core Data tries these again by itself.
            guard !Self.isPassing(cause) else { return }
            failures[kind] = .failing(message: Self.message(for: cause), detail: "\(cause.domain) \(cause.code): \(cause.localizedDescription)")
        } else {
            failures[kind] = nil
        }
        state = failures.min { $0.key > $1.key }?.value ?? .synced(endDate)
    }

    /// The first real reason inside an error that only says some records failed.
    private static func cause(of error: NSError) -> NSError {
        let items = (error.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: Error])?.values.map { $0 as NSError } ?? []
        if let item = items.first(where: { $0.code != CKError.Code.batchRequestFailed.rawValue }) { return cause(of: item) }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return cause(of: underlying) }
        return error
    }

    private static func isPassing(_ error: NSError) -> Bool {
        if error.domain == NSURLErrorDomain { return true }
        let codes: [CKError.Code] = [.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy, .operationCancelled]
        return error.domain == CKErrorDomain && codes.contains { $0.rawValue == error.code }
    }

    private static func message(for error: NSError) -> String {
        guard error.domain == CKErrorDomain else { return "iCloud sync stopped, so new changes stay on this device." }
        switch CKError.Code(rawValue: error.code) {
        case .notAuthenticated: return "This device isn't signed in to iCloud, so new changes stay here."
        case .quotaExceeded: return "Your iCloud storage is full, so new changes stay on this device."
        default: return "iCloud is refusing Pipeline's changes, so they stay on this device."
        }
    }
}
