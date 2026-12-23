import Foundation
import Observation

/// What the share panel does and shows: save, look for the job, read it, score it.
@MainActor
@Observable
public final class SharePanelModel {
    public enum Phase: Equatable {
        case saving
        /// Saved; the page is being read.
        case reading
        /// Read; the score is being worked out.
        case scoring(SharedJobDetails)
        case scored(SharedJobDetails, JobMatchAssessmentDraft)
        case read(SharedJobDetails, MissingScore)
        /// Nil when the earlier share hasn't been read yet, so nothing is known about it.
        case alreadyTracked(TrackedJob?)
        case needsDetails
        case savedOnly(WaitingFor)
        case undone
        case notSaved
    }

    /// Why a job that was read has no score.
    public enum MissingScore: Equatable {
        case noDescription, noResume
        /// Not worked out yet; with what the AI service's trouble is, if that is why.
        case later(String?)
        case failed(String)
    }

    /// Why a job was saved and not read.
    public enum WaitingFor: Equatable {
        case appLock, apiKey, app, connection
        /// The AI service gave no answer; says which one.
        case service(String)
        case failed(String)
    }

    public private(set) var phase: Phase = .saving
    /// Another application for the same company and role under a different link.
    public private(set) var similarJob: TrackedJob?
    /// The job saved earlier without a description that these screenshots complete, so no new one is added.
    public private(set) var completedJob: TrackedJob?
    public var isFromScreenshots: Bool { capture?.screenshotCount != nil }

    private let queue: SharedJobQueue?
    private let storeURL: URL
    private let apiKeys: (AIProvider) -> [String]
    private var capture: SharedJobCapture?
    private var work: Task<Void, Never>?

    public init(queue: SharedJobQueue?, storeURL: URL, apiKeys: @escaping (AIProvider) -> [String]) {
        self.queue = queue
        self.storeURL = storeURL
        self.apiKeys = apiKeys
    }

    public var canUndo: Bool {
        switch phase {
        case .saving, .alreadyTracked, .undone, .notSaved: return false
        default: return true
        }
    }

    /// `images` are the shared screenshots' files, which are moved away.
    public func start(with capture: SharedJobCapture?, images: [URL] = []) {
        guard phase == .saving, let queue, let capture else {
            phase = .notSaved
            return
        }
        do {
            try queue.save(capture)
            try queue.addImages(images, to: capture.id)
        } catch {
            queue.remove(capture.id)
            phase = .notSaved
            return
        }
        self.capture = capture
        work = Task { await run(capture, queue: queue) }
    }

    /// For tests: returns once the panel has nothing left to do.
    func finish() async { await work?.value }

    public func undo() {
        guard canUndo, let queue, let capture else { return }
        work?.cancel()
        do {
            try queue.markUndone(capture.id)
            phase = .undone
        } catch {
            // Still saved, so the panel keeps saying so.
        }
        queue.stopReading(capture.id)
    }

    /// Lets the app take over at once instead of waiting for the panel's lease to run out.
    public func close() {
        work?.cancel()
        if let capture { queue?.stopReading(capture.id) }
    }

    private func run(_ capture: SharedJobCapture, queue: SharedJobQueue) async {
        queue.markReading(capture.id)
        let lease = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(SharedJobQueue.readingLease / 3))
                if !Task.isCancelled { queue.markReading(capture.id) }
            }
        }
        defer {
            lease.cancel()
            queue.stopReading(capture.id)
        }
        var capture = capture
        if capture.screenshotCount != nil {
            phase = .reading
            capture = await queue.readScreenshots(of: capture)
            guard !Task.isCancelled else { return }
        }
        guard let settings = SharePanelSettings.load(from: queue) else {
            phase = .savedOnly(.app)
            return
        }
        // With app lock on, nothing about this job or any other is looked up or shown.
        guard !settings.isAppLockOn else {
            phase = .savedOnly(.appLock)
            return
        }
        guard let store = SharedStoreReader.read(storeAt: storeURL), let provider = settings.provider else {
            phase = .savedOnly(.app)
            return
        }
        if let tracked = store.job(withSameLinkAs: capture.url) {
            try? queue.markUndone(capture.id)
            phase = .alreadyTracked(tracked)
            return
        }
        if queue.earlierCapture(ofSameLinkAs: capture) != nil {
            try? queue.markUndone(capture.id)
            phase = .alreadyTracked(nil)
            return
        }
        let reader = SharedJobReader(
            provider: provider, model: settings.model, apiKeys: apiKeys(provider), preferences: settings.preferences,
            resumeJSON: store.resumeJSON, resumeRevisionID: store.resumeRevisionID
        )
        guard reader.isConfigured else {
            phase = .savedOnly(.apiKey)
            return
        }

        phase = .reading
        let reading = await reader.read(capture) { [self] partial in
            guard !Task.isCancelled else { return }
            // Kept now, so closing the panel here doesn't pay for the reading again.
            try? queue.saveReading(partial, for: capture.id)
            if let details = partial.details {
                note(details, in: store)
                phase = .scoring(details)
            }
        }
        guard !Task.isCancelled else { return }
        guard let reading else {
            phase = .savedOnly(.connection)
            return
        }
        try? queue.saveReading(reading, for: capture.id)
        show(reading, hasResume: store.resumeJSON != nil, store: store)
    }

    private func note(_ details: SharedJobDetails, in store: SharedStoreContents) {
        if let capture, let queue {
            completedJob = .toComplete(with: details, from: capture, among: store.jobs + queue.unsavedJobs())
        }
        similarJob = completedJob == nil ? store.job(company: details.company, role: details.role) : nil
    }

    private func show(_ reading: SharedJobReading, hasResume: Bool, store: SharedStoreContents) {
        guard let details = reading.details, reading.outcome == .read else {
            if reading.outcome == .unreadable {
                phase = .needsDetails
            } else {
                phase = .savedOnly(reading.step == 0 ? .service(reading.retry?.message ?? "") : .failed(reading.problem ?? ""))
            }
            return
        }
        note(details, in: store)
        if let score = reading.score, score.overallScore != nil {
            phase = .scored(details, score)
        } else if details.description.isEmpty {
            phase = .read(details, .noDescription)
        } else if let problem = reading.problem {
            phase = .read(details, .failed(problem))
        } else {
            phase = .read(details, hasResume ? .later(reading.retry?.message) : .noResume)
        }
    }
}

public extension SharedJobCapture {
    /// From what the other app handed over. Nil when there is neither a web link nor any text.
    static func make(link: URL?, text: String?) -> SharedJobCapture? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let url = [link, firstLink(in: text)].compactMap { $0?.absoluteString }.first(where: URLHelpers.isValidWebURL)
        let words = text == url ? "" : String(text.prefix(Constants.Limits.maxJobDescriptionLength))
        guard url != nil || !words.isEmpty else { return nil }
        return SharedJobCapture(url: url, text: words.isEmpty ? nil : words)
    }

    /// Messages carry the link in their text: "Check out this job at Acme: https://…".
    private static func firstLink(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        // A posting's own text may link anywhere, so only a short message's link is the job's.
        guard text.count < SharedJobReader.shortestPosting else { return nil }
        return detector?.matches(in: text, range: range).compactMap(\.url).first { $0.scheme?.hasPrefix("http") == true }
    }
}
