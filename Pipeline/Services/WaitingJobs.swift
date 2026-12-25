import Foundation
import PipelineKit

/// Jobs the app will try again by itself, with what to say about each meanwhile. Rebuilt at every pass.
@MainActor
@Observable
final class WaitingJobs {
    static let shared = WaitingJobs()

    /// Shared jobs nobody has read yet.
    var reading: [UUID: String] = [:]
    /// Jobs whose first score got no answer.
    var scoring: [UUID: String] = [:]

    enum Kind { case reading, scoring }
    @ObservationIgnored private var nextTries: [Kind: Task<Void, Never>] = [:]

    private init() {}

    /// Asks for another pass then, if the app is still open. Replaces the last request of the same kind; nil only cancels it.
    func tryAgain(_ kind: Kind, at date: Date?) {
        nextTries[kind]?.cancel()
        nextTries[kind] = date.map { date in
            // One already due was held up by something else, such as a missing key, so it isn't asked for at once.
            let wait = date > Date() ? date.timeIntervalSinceNow + 0.5 : AIRetryState.firstPause
            return Task {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                NotificationCenter.default.post(name: .waitingJobsAreDue, object: nil)
            }
        }
    }
}

extension Notification.Name {
    static let waitingJobsAreDue = Notification.Name("waitingJobsAreDue")
}
