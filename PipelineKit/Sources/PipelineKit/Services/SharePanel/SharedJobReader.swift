import Foundation

/// Reads a capture with one page download and one AI call, then scores it with a second. The panel and the app share it.
public struct SharedJobReader: Sendable {
    /// Shorter shared text is a message about a job, such as LinkedIn's "Check out this job", not the posting.
    static let shortestPosting = 400
    /// A picture with less text than this isn't worth asking the AI about.
    static let shortestScreenshotText = 40

    public var provider: AIProvider
    public var model: String
    public var apiKeys: [String]
    public var preferences: JobMatchPreferences
    public var resumeJSON: String?
    public var resumeRevisionID: UUID?

    /// Without a resume it reads the details and leaves the score out.
    public init(
        provider: AIProvider, model: String, apiKeys: [String], preferences: JobMatchPreferences,
        resumeJSON: String? = nil, resumeRevisionID: UUID? = nil
    ) {
        self.provider = provider
        self.model = model
        self.apiKeys = apiKeys
        self.preferences = preferences
        self.resumeJSON = resumeJSON
        self.resumeRevisionID = resumeRevisionID
    }

    public var isConfigured: Bool { !model.isEmpty && !apiKeys.isEmpty }

    /// Nil when there was no connection, so nothing was learnt or spent. `onDetails` runs before scoring starts.
    /// `textIsPosting` is for text the user pasted as the job's own, however short.
    @MainActor
    public func read(
        _ capture: SharedJobCapture,
        after previous: SharedJobReading? = nil,
        textIsPosting: Bool = false,
        onDetails: (SharedJobReading) -> Void = { _ in }
    ) async -> SharedJobReading? {
        var calls = previous?.calls ?? []
        let shared = capture.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // One picture holds less than a page, but nobody shares a message as a picture.
        let shortest = capture.screenshotCount == nil ? Self.shortestPosting : WebPageReader.shortestText
        var source = previous?.pageText ?? (textIsPosting || shared.count >= shortest ? shared : "")
        if source.isEmpty, let url = capture.url {
            do {
                source = try await SharedPageFetcher.text(from: url)
            } catch SharedPageFetcher.Failure.unreadable {
                source = ""
            } catch {
                return nil
            }
        }
        let isOnlyMessage = source.isEmpty
        if isOnlyMessage { source = shared }
        guard source.count >= (capture.screenshotCount == nil ? 1 : Self.shortestScreenshotText) else {
            return SharedJobReading(outcome: .unreadable, calls: calls)
        }
        let pageText = isOnlyMessage ? nil : source

        let parsed: ParsedJobData
        let started = Date()
        do {
            parsed = try await APIKeyWaterfall.run(keys: apiKeys) { key in
                try await JobParsingServiceFactory
                    .service(for: provider, apiKey: key, contentProvider: FixedTextProvider(text: source))
                    .parseJobPosting(input: .url(capture.url ?? ""), model: model)
            }
            calls.append(call(.jobParsing, usage: parsed.usage, started: started))
        } catch {
            let retry = AIRetryState.after(error, previous: previous?.retry)
            if retry == nil || (error as? AIServiceError)?.isTimeout == true {
                calls.append(call(.jobParsing, usage: nil, started: started, error: error))
            }
            return SharedJobReading(
                outcome: .failed, calls: calls, failedAttempts: retry == nil ? SharedJobReading.refused : 0,
                problem: retry?.message ?? error.localizedDescription, retry: retry,
                // Kept so a later try doesn't fetch the page again, and so its text isn't lost.
                pageText: pageText
            )
        }

        let hasSalary = capture.screenshotCount == nil || ScreenshotReader.namesACurrency(source)
        let details = SharedJobDetails(
            company: parsed.companyName, role: parsed.role, location: parsed.location,
            description: isOnlyMessage ? "" : parsed.jobDescription,
            salaryMin: hasSalary ? parsed.salaryMin : nil, salaryMax: hasSalary ? parsed.salaryMax : nil, currency: parsed.currency
        )
        guard !(details.company.isEmpty && details.role.isEmpty && details.description.isEmpty) else {
            return SharedJobReading(outcome: .unreadable, calls: calls, pageText: previous?.pageText)
        }
        var reading = SharedJobReading(outcome: .read, details: details, calls: calls)
        guard let resumeJSON, !details.description.isEmpty, !Task.isCancelled else { return reading }
        onDetails(reading)

        let scoringStarted = Date()
        do {
            let draft = try await APIKeyWaterfall.run(keys: apiKeys) { key in
                try await JobMatchScoringService.score(
                    provider: provider, apiKey: key, model: model,
                    application: SharedJobIngestor.makeApplication(from: capture, details: details),
                    resumeJSON: resumeJSON, preferences: preferences
                )
            }
            reading.calls.append(call(.jobMatchScoring, usage: draft.usage, started: scoringStarted))
            if draft.status == .ready {
                reading.score = draft
                reading.resumeRevisionID = resumeRevisionID
            }
        } catch {
            // The details stand on their own; when no answer came, the app scores the job once it is saved.
            reading.retry = AIRetryState.after(error, previous: nil)
            if reading.retry == nil {
                reading.calls.append(call(.jobMatchScoring, usage: nil, started: scoringStarted, error: error))
                reading.problem = error.localizedDescription
            }
        }
        return reading
    }

    private func call(_ feature: AIUsageFeature, usage: AIUsageMetrics?, started: Date, error: Error? = nil) -> SharedJobAICall {
        SharedJobAICall(
            id: UUID(), feature: feature, providerID: provider.providerID, model: model, usage: usage,
            errorMessage: error?.localizedDescription, startedAt: started, finishedAt: Date()
        )
    }
}

/// Hands the AI service text that is already here.
private struct FixedTextProvider: WebContentProvider {
    let text: String

    func fetchContent(from url: String) async throws -> WebContentFetchResult {
        WebContentFetchResult(text: String(text.prefix(Constants.Limits.webContentMaxLength)), acquisitionMethod: .urlSession)
    }
}
