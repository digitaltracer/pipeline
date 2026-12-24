import Foundation
import SwiftData
import Testing
@testable import PipelineKit

/// The share panel's queue, reader and hand-over to the store. AI replies and pages come from `CannedAI`.
@MainActor
final class SharePanelTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("share-panel-\(UUID().uuidString)")
    let context: ModelContext
    let queue: SharedJobQueue
    let resume = "{\"name\": \"Sam Doe\", \"skills\": {\"Languages\": [\"Go\"]}}"
    let link = "https://jobs.example.test/42"

    init() throws {
        CannedAI.install()
        queue = SharedJobQueue(root: root.appendingPathComponent("SharedJobs"))
        context = ModelContext(try SharedContainer.makeInMemoryModelContainer())
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func applications() throws -> [JobApplication] { try context.fetch(FetchDescriptor<JobApplication>()) }

    @discardableResult
    private func ingest(now: Date = Date()) throws -> SharedJobIngestor.Result {
        SharedJobIngestor.ingest(from: queue, into: context, now: now)
    }

    private func reader(key: String = CannedAI.key, resume: String? = nil) -> SharedJobReader {
        SharedJobReader(
            routes: [AIRoute(provider: .openAI, model: "gpt-4o", apiKey: key)], preferences: JobMatchPreferences(),
            resumeJSON: resume, resumeRevisionID: nil
        )
    }

    private func capture(_ url: String? = nil, text: String? = nil) throws -> SharedJobCapture {
        let capture = SharedJobCapture(url: url ?? link, text: text)
        try queue.save(capture)
        return capture
    }

    // MARK: Reading

    @Test func aLinkIsReadAndScoredWithOneCallEach() async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let capture = try capture()
        var seenBeforeScore: SharedJobReading?
        let reading = await reader(key: key, resume: resume).read(capture) { seenBeforeScore = $0 }

        #expect(seenBeforeScore?.details?.company == "Tailwind Traders")
        #expect(seenBeforeScore?.score == nil)
        #expect(reading?.outcome == .read)
        #expect(reading?.score?.skillsScore == 84)
        #expect(reading?.score?.missingSkills.first == "Kubernetes in production")
        #expect(reading?.details?.description.hasPrefix("About the role") == true)
        #expect(reading?.details?.description.hasSuffix("yearly learning budget.") == true)
        #expect(reading?.calls.map(\.feature) == [.jobParsing, .jobMatchScoring])
        #expect(CannedAI.requestCount(forKey: key) == 2)
    }

    @Test func aBlockedPageIsUnreadableAndCostsNothing() async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let capture = try capture("https://jobs.example.test/blocked/7")
        let reading = try #require(await reader(key: key, resume: resume).read(capture))
        #expect(reading.outcome == .unreadable)
        #expect(CannedAI.requestCount(forKey: key) == 0)

        try queue.saveReading(reading, for: capture.id)
        #expect(try ingest().unread.isEmpty)
        let saved = try #require(try applications().first)
        #expect(saved.companyName == JobApplication.unknownCompany)
        #expect(saved.role == JobApplication.unknownRole)
        #expect(saved.jobDescription == nil)
        #expect(saved.matchAssessment == nil)
        #expect(saved.jobURL == "https://jobs.example.test/blocked/7")
        #expect(saved.needsDetails)
    }

    @Test func aMessageAboutABlockedJobGivesNamesButNoDescription() async throws {
        let capture = try capture("https://jobs.example.test/blocked/8", text: "Check out this job at Tailwind Traders: Senior Backend Engineer")
        let reading = try #require(await reader(resume: resume).read(capture))
        #expect(reading.details?.company == "Tailwind Traders")
        #expect(reading.details?.description == "")
        #expect(reading.score == nil)
        #expect(reading.calls.count == 1)
    }

    @Test func aPageWithoutAPostingIsUnreadable() async throws {
        let capture = try capture(text: String(repeating: "Sign in to continue. Forgot your password? ", count: 20))
        #expect(await reader().read(capture)?.outcome == .unreadable)
    }

    @Test func aRefusedRequestIsSentOnceAndNeverAgain() async throws {
        let key = "canned-key-refused-declined-\(UUID().uuidString)"
        let capture = try capture()
        let reading = try #require(await reader(key: key, resume: resume).read(capture))
        #expect(reading.outcome == .failed)
        #expect(reading.problem?.contains("This request was declined.") == true)
        #expect(CannedAI.requestCount(forKey: key) == 1)
        try queue.saveReading(reading, for: capture.id)

        for _ in 0..<3 { #expect(try ingest().unread.isEmpty) }
        let saved = try #require(try applications().first)
        #expect(saved.matchAssessment?.status == .failed)
        #expect(saved.matchAssessment?.lastErrorMessage?.contains("This request was declined.") == true)
        #expect(saved.jobDescription?.contains("Requirement 30") == true)
        #expect(!JobMatchScoringService.isDueForFirstScore(saved))
        #expect(saved.needsDetails)
        #expect(try applications().count == 1)
    }

    // MARK: Pages only a web view can read

    /// Other tests load pages at the same time, so each looks for its own address.
    private func isOpen(_ link: String) -> Bool { WebPageReader.openPages.contains { $0.absoluteString == link } }

    @Test func aPageThatRefusesDownloadsIsReadInAWebView() async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let capture = try capture("https://jobs.example.test/walled/1")
        let text = try await SharedPageFetcher.text(from: try #require(capture.url))
        #expect(text.hasPrefix("Senior Backend Engineer at Tailwind Traders"))
        #expect(text.contains("Requirement 30"))
        #expect(!text.contains("Similar jobs"))
        #expect(!text.contains("Sign in"))

        var openWhenScoring: Bool?
        let reading = try #require(await reader(key: key, resume: resume).read(capture) { _ in openWhenScoring = self.isOpen("https://jobs.example.test/walled/1") })
        #expect(reading.details?.company == "Tailwind Traders")
        #expect(reading.details?.description.hasPrefix("About the role") == true)
        #expect(reading.details?.description.hasSuffix("yearly learning budget.") == true)
        #expect(reading.score?.skillsScore == 84)
        #expect(openWhenScoring == false)
        #expect(CannedAI.requestCount(forKey: key) == 2)
    }

    @Test func aPageFilledInByAScriptIsRead() async throws {
        let text = try await SharedPageFetcher.text(from: "https://jobs.example.test/scripted/1")
        #expect(text.contains("Requirement 30"))
    }

    @Test(arguments: ["signin", "blocked"]) func aWallStaysUnreadable(_ path: String) async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let capture = try capture("https://jobs.example.test/\(path)/wall")
        #expect(await reader(key: key).read(capture)?.outcome == .unreadable)
        #expect(CannedAI.requestCount(forKey: key) == 0)
        #expect(!isOpen("https://jobs.example.test/\(path)/wall"))
    }

    @Test func aHeavyPageGivesOnlyItsPosting() async throws {
        let text = try await SharedPageFetcher.text(from: "https://jobs.example.test/heavy/1")
        #expect(text.contains("Requirement 30"))
        #expect(!text.contains("Similar"))
    }

    @Test func closingThePanelTakesTheWebViewDown() async throws {
        let model = try panel()
        let page = "https://jobs.example.test/walled/2"
        model.start(with: SharedJobCapture(url: page))
        let deadline = Date().addingTimeInterval(20)
        while !isOpen(page), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isOpen(page))
        model.close()
        await model.finish()
        #expect(!isOpen(page))
    }

    @Test func signInPagesAreToldApart() {
        func page(_ path: String, password: Bool = false, length: Int = 5_000) -> WebPageReader.Page {
            .init(title: "", posting: "", text: String(repeating: "a", count: length), path: path, hasPassword: password, isParsed: true)
        }
        #expect(page("/authwall").isSignIn)
        #expect(page("/checkpoint/challenge/1").isSignIn)
        #expect(page("/jobs/7", password: true, length: 600).isSignIn)
        #expect(!page("/jobs/7", password: true).isSignIn)
        #expect(!page("/jobs/login-engineer").isSignIn)
    }

    @Test func linkedInIsNeverAskedForAPlainDownload() throws {
        for (link, direct) in [
            ("https://www.linkedin.com/jobs/view/1/", true), ("https://in.linkedin.com/jobs/view/1", true),
            ("https://linkedin.com.example.test/1", false), ("https://jobs.example.test/linkedin.com", false)
        ] {
            #expect(WebPageReader.shouldLoadDirectly(try #require(URL(string: link))) == direct)
        }
    }

    @Test(arguments: [true, false]) func aLinkedInJobSavedWithoutDetailsGetsOneNewTry(_ folderIsGone: Bool) throws {
        let linkedIn = try capture("https://www.linkedin.com/jobs/view/1/")
        let other = try capture("https://jobs.example.test/blocked/9")
        // As the earlier version left them; it had no note of a new try.
        for capture in [linkedIn, other] { try queue.saveReading(SharedJobReading(outcome: .unreadable), for: capture.id) }
        try ingest()
        try FileManager.default.removeItem(at: queue.root.appendingPathComponent("refused-pages-retried"))
        if folderIsGone { queue.remove(linkedIn.id) }

        #expect(try ingest().unread.map(\.id) == [linkedIn.id])
        #expect(try ingest().unread.map(\.id) == [linkedIn.id])
        try queue.saveReading(SharedJobReading(outcome: .unreadable), for: linkedIn.id)
        for _ in 0..<3 { #expect(try ingest().unread.isEmpty) }
        #expect(try applications().count == 2)
    }

    @Test func aNewTryLeavesJobsWithTextOrNamesAlone() throws {
        for (company, text) in [("Acme", nil), (JobApplication.unknownCompany, "Go services")] as [(String, String?)] {
            context.insert(JobApplication(
                companyName: company, role: "Engineer", location: "", jobURL: "https://www.linkedin.com/jobs/view/1/", jobDescription: text, status: .saved
            ))
        }
        try context.save()
        #expect(try ingest().unread.isEmpty)
        #expect(queue.captures().isEmpty)
    }

    // MARK: Outages

    private func outage(_ previous: AIRetryState? = nil, _ reason: AIServiceError.NoAnswerReason = .down(502), at now: Date = Date()) -> AIRetryState? {
        AIRetryState.after(AIServiceError.noAnswer(service: "ai.example.com", reason: reason), previous: previous, now: now)
    }

    @Test func anOutageInThePanelIsNamedAndTheJobWaits() async throws {
        let model = try panel(key: "canned-key-down-\(UUID().uuidString)")
        let capture = await run(model)
        #expect(model.phase == .savedOnly(.service("OpenAI isn't responding (error 502).")))
        let reading = try #require(queue.reading(for: capture.id))
        #expect(reading.step == 0)
        #expect(reading.calls.isEmpty)
        #expect(reading.pageText?.contains("Requirement 30") == true)
        #expect(try ingest().unread == [capture])
        let saved = try #require(try applications().first)
        #expect(saved.matchAssessment == nil)
        #expect(saved.needsDetails)
    }

    @Test func aJobSurvivesManyOpeningsDuringAnOutageAndIsReadAfterIt() async throws {
        let capture = try capture()
        var retry: AIRetryState?
        for opening in 0..<40 {
            retry = outage(retry, opening.isMultiple(of: 3) ? .busy : .down(502))
            try queue.saveReading(SharedJobReading(outcome: .failed, problem: retry?.message, retry: retry, pageText: "x"), for: capture.id)
            // Two days in, too: a waiting job isn't cleared away.
            #expect(try ingest(now: Date().addingTimeInterval(Double(opening) * 3_600)).unread == [capture])
        }
        #expect(retry?.isExhausted == false)
        let saved = try #require(try applications().first)
        #expect(try applications().count == 1)
        #expect(saved.matchAssessment == nil)

        // The first real try meets the outage, the second a working service, and the page isn't fetched for either.
        let page = String(repeating: "Tailwind Traders. About the role: You will own the ledger. We offer holiday and a yearly learning budget. ", count: 6)
        let waiting = SharedJobReading(outcome: .failed, retry: retry, pageText: page)
        let down = try #require(await reader(key: "canned-key-down-\(UUID().uuidString)").read(capture, after: waiting))
        #expect(down.retry?.tries == 41)
        #expect(down.pageText == page)
        let read = try #require(await reader(resume: resume).read(capture, after: down))
        #expect(read.retry == nil)
        #expect(read.details?.description.contains("Requirement") == false)
        try queue.saveReading(read, for: capture.id)
        #expect(try ingest().unread.isEmpty)
        #expect(saved.companyName == "Tailwind Traders")
        #expect(saved.matchAssessment?.status == .ready)
    }

    @Test func triesPauseLongerEachTimeButNeverMoreThanAQuarterHour() throws {
        let start = Date()
        var retry = try #require(outage(at: start))
        #expect(!retry.isDue(now: start.addingTimeInterval(59)))
        #expect(retry.isDue(now: start.addingTimeInterval(61)))
        retry = try #require(outage(retry, at: start))
        #expect(!retry.isDue(now: start.addingTimeInterval(119)))
        #expect(retry.isDue(now: start.addingTimeInterval(121)))
        for _ in 0..<60 { retry = try #require(outage(retry, at: start)) }
        #expect(!retry.isDue(now: start.addingTimeInterval(14 * 60)))
        #expect(retry.isDue(now: start.addingTimeInterval(15 * 60 + 1)))
        #expect(retry.isDue(now: start.addingTimeInterval(-3_600)))
    }

    @Test func timeoutsStopAfterThreeWhateverHappensBetween() throws {
        let capture = try capture()
        var retry: AIRetryState?
        for reason in [AIServiceError.NoAnswerReason.timedOut, .down(503), .timedOut, .busy, .unreachable] { retry = outage(retry, reason) }
        #expect(retry?.isExhausted == false)
        retry = outage(retry, .timedOut)
        #expect(retry?.isExhausted == true)
        #expect(retry?.isDue(now: .distantFuture) == false)
        try queue.saveReading(SharedJobReading(outcome: .failed, problem: retry?.message, retry: retry, pageText: "The page"), for: capture.id)
        #expect(try ingest().unread.isEmpty)
        let saved = try #require(try applications().first)
        #expect(saved.matchAssessment?.lastErrorMessage?.contains("tried 3 times") == true)
        #expect(saved.jobDescription == "The page")
        // It stays that way, unlike an outage.
        #expect(try ingest().unread.isEmpty)
        #expect(saved.matchAssessment?.status == .failed)
    }

    @Test func aTimeoutIsKeptForAISpend() async throws {
        let reading = try #require(await reader(key: "canned-key-slow-\(UUID().uuidString)").read(try capture()))
        #expect(reading.retry?.timeouts == 1)
        #expect(reading.calls.count == 1)
        #expect(reading.problem == "OpenAI didn't answer in time.")
    }

    @Test func aScoreThatMeetsAnOutageWaitsAndTheDetailsStay() throws {
        let capture = try capture()
        let details = SharedJobDetails(company: "Acme", role: "Engineer", description: "Go services")
        try queue.saveReading(SharedJobReading(outcome: .read, details: details, retry: outage()), for: capture.id)
        #expect(try ingest().unread.isEmpty)
        let saved = try #require(try applications().first)
        #expect(saved.companyName == "Acme")
        #expect(saved.matchAssessment == nil)
        #expect(JobMatchScoringService.isDueForFirstScore(saved))
    }

    /// What the version of 22 December left behind: three outages counted, a failed score and the raw page as description.
    private func leaveStuck(_ message: String, folderIsGone: Bool, touched: Bool = false) throws -> (SharedJobCapture, String) {
        let capture = SharedJobCapture(url: link)
        let page = String(repeating: "Tailwind Traders. About the role: You will own the ledger. We offer holiday and a yearly learning budget. ", count: 6)
        let job = SharedJobIngestor.makeApplication(from: capture, details: nil)
        job.jobDescription = page
        context.insert(job)
        let failed = JobMatchAssessment()
        context.insert(failed)
        job.assignMatchAssessment(failed)
        failed.applyFailedState(resumeRevisionID: nil, jobDescriptionHash: nil, preferencesFingerprint: nil, scoringVersion: "1", errorMessage: message)
        let print = SharedJobIngestor.fingerprint(of: job)
        if touched { job.overviewMarkdown = "Ask Priya." }
        try context.save()
        guard !folderIsGone else { return (capture, page) }
        try queue.save(capture)
        // Written by hand in the old shape, which has no "retry".
        let folder = queue.root.appendingPathComponent(capture.id.uuidString)
        let old: [String: Any] = ["outcome": "failed", "calls": [], "failedAttempts": 3, "problem": message, "pageText": page]
        try JSONSerialization.data(withJSONObject: [old]).write(to: folder.appendingPathComponent("reading.json"))
        try queue.markSaved(SharedJobReceipt(applicationID: capture.id, isOwnApplication: true, fingerprint: print, savedAt: Date(), appliedStep: 2), for: capture.id)
        return (capture, page)
    }

    @Test(arguments: ["API error: HTTP 502", "API error: [503] Service Unavailable", "Rate limited. Please try again later.", "Network error: The network connection was lost."], [true, false])
    func aJobStuckByTheEarlierVersionRecovers(_ message: String, _ folderIsGone: Bool) async throws {
        let (capture, page) = try leaveStuck(message, folderIsGone: folderIsGone)
        #expect(try ingest().unread.map(\.id) == [capture.id])
        let job = try #require(try applications().first)
        #expect(job.matchAssessment == nil)
        #expect(try context.fetchCount(FetchDescriptor<JobMatchAssessment>()) == 0)
        #expect(queue.reading(for: capture.id)?.pageText == page)
        #expect(try ingest().unread.map(\.id) == [capture.id])

        let read = try #require(await reader(resume: resume).read(capture, after: queue.reading(for: capture.id)))
        try queue.saveReading(read, for: capture.id)
        #expect(try ingest().unread.isEmpty)
        #expect(try applications().count == 1)
        #expect(job.companyName == "Tailwind Traders")
        #expect(job.jobDescription?.hasPrefix("About the role") == true)
        #expect(job.matchAssessment?.status == .ready)
    }

    @Test func recoveringKeepsWhatTheUserAddedAndItsUndoRule() throws {
        let (capture, _) = try leaveStuck("API error: HTTP 502", folderIsGone: false, touched: true)
        try ingest()
        #expect(try applications().first?.overviewMarkdown == "Ask Priya.")
        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().count == 1)

        let (untouched, _) = try leaveStuck("API error: HTTP 502", folderIsGone: false)
        try ingest()
        try queue.markUndone(untouched.id)
        try ingest()
        #expect(try applications().map(\.id) == [capture.id])
    }

    @Test(arguments: ["API error: [400] This request was declined.", "Network error: The request timed out.", "Network error: The operation couldn’t be completed. (NSURLErrorDomain error -1001.)", "gpt-5 isn't available from OpenAI. Choose another model in Settings › AI providers."])
    func aRealFailureStaysOne(_ message: String) throws {
        _ = try leaveStuck(message, folderIsGone: false)
        #expect(try ingest().unread.isEmpty)
        #expect(try applications().first?.matchAssessment?.status == .failed)
    }

    @Test func aJobFilledInByHandIsNoLongerWaiting() throws {
        let capture = try capture()
        try queue.saveReading(SharedJobReading(outcome: .failed, retry: outage(), pageText: "x"), for: capture.id)
        try ingest()
        let job = try #require(try applications().first)
        (job.companyName, job.role, job.jobDescription) = ("Acme", "Engineer", "Go services")
        try context.save()
        #expect(try ingest().unread.isEmpty)
    }

    // MARK: Stopping and starting

    @Test func aFolderWithoutACaptureIsIgnored() throws {
        try FileManager.default.createDirectory(at: queue.root.appendingPathComponent(UUID().uuidString), withIntermediateDirectories: true)
        let broken = queue.root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{\"id\"".utf8).write(to: broken.appendingPathComponent("capture.json"))
        try ingest()
        #expect(try applications().isEmpty)
    }

    @Test func aCaptureTheAppNeverSawReadIsSavedFirstAndReadLater() async throws {
        let capture = try capture()
        let first = try ingest()
        #expect(first.unread == [capture])
        #expect(try applications().map(\.companyName) == [JobApplication.unknownCompany])

        let reading = try #require(await reader(resume: resume).read(capture))
        try queue.saveReading(reading, for: capture.id)
        #expect(try ingest().unread.isEmpty)
        let saved = try #require(try applications().first)
        #expect(try applications().count == 1)
        #expect(saved.id == capture.id)
        #expect(saved.companyName == "Tailwind Traders")
        #expect(saved.company?.name == "Tailwind Traders")
        #expect(saved.matchAssessment?.overallScore == reading.score?.overallScore)
        #expect(!saved.needsDetails)
    }

    @Test func stoppingBeforeTheReceiptDoesNotSaveTwice() async throws {
        let capture = try capture()
        try queue.saveReading(try #require(await reader(resume: resume).read(capture)), for: capture.id)
        try ingest()
        try FileManager.default.removeItem(at: queue.root.appendingPathComponent(capture.id.uuidString).appendingPathComponent("saved.json"))
        try ingest()
        try ingest()
        #expect(try applications().count == 1)
        #expect(try context.fetchCount(FetchDescriptor<JobMatchAssessment>()) == 1)
        #expect(queue.receipt(for: capture.id)?.isOwnApplication == true)
    }

    @Test func aNoteThatTheDescriptionWasMissingDoesNotBlockTheScore() async throws {
        let capture = try capture()
        try ingest()
        let saved = try #require(try applications().first)
        let note = JobMatchAssessment(status: .blocked, blockedReason: .missingJobDescription)
        context.insert(note)
        saved.assignMatchAssessment(note)
        try context.save()
        try queue.saveReading(try #require(await reader(resume: resume).read(capture)), for: capture.id)
        try ingest()
        #expect(saved.matchAssessment?.status == .ready)
        #expect(saved.matchAssessment?.skillsScore == 84)
        #expect(try context.fetchCount(FetchDescriptor<JobMatchAssessment>()) == 1)
    }

    @Test func detailsSavedBeforeThePanelClosedAreUsed() async throws {
        let capture = try capture()
        var details: SharedJobReading?
        _ = await reader(resume: resume).read(capture) { details = $0 }
        try queue.saveReading(try #require(details), for: capture.id)
        #expect(try ingest().unread.isEmpty)
        let saved = try #require(try applications().first)
        #expect(saved.companyName == "Tailwind Traders")
        #expect(JobMatchScoringService.isDueForFirstScore(saved))
    }

    @Test func theAppWaitsWhileThePanelIsReading() throws {
        let capture = try capture()
        let now = Date()
        queue.markReading(capture.id, now: now)
        #expect(try ingest(now: now.addingTimeInterval(5)).isWaitingForPanel)
        #expect(try applications().isEmpty)
        #expect(try ingest(now: now.addingTimeInterval(SharedJobQueue.readingLease + 1)).unread == [capture])
        #expect(try applications().count == 1)
    }

    @Test func aDeletedApplicationDoesNotComeBack() throws {
        try queue.saveReading(SharedJobReading(outcome: .unreadable), for: try capture().id)
        try ingest()
        context.delete(try #require(try applications().first))
        try context.save()
        try ingest()
        #expect(try applications().isEmpty)
    }

    @Test func aJobDeletedBeforeItWasReadIsNotRead() throws {
        let capture = try capture()
        #expect(try ingest().unread == [capture])
        context.delete(try #require(try applications().first))
        try context.save()
        #expect(try ingest().unread.isEmpty)
        #expect(try applications().isEmpty)
    }

    @Test func savedCapturesAreClearedAfterADay() throws {
        try queue.saveReading(SharedJobReading(outcome: .unreadable), for: try capture().id)
        try ingest()
        #expect(queue.captures().count == 1)
        try ingest(now: Date().addingTimeInterval(25 * 60 * 60))
        #expect(queue.captures().isEmpty)
        #expect(try applications().count == 1)
    }

    // MARK: Duplicates

    @Test func aTrackedLinkIsNotAddedAgain() throws {
        let tracked = JobApplication(companyName: "Acme", role: "Engineer", location: "", jobURL: "https://www.linkedin.com/jobs/view/123456/?trk=mail")
        context.insert(tracked)
        try context.save()
        let capture = try capture("https://linkedin.com/comm/jobs/view/123456")
        #expect(try ingest().unread.isEmpty)
        #expect(try applications().map(\.id) == [tracked.id])
        #expect(queue.receipt(for: capture.id)?.isOwnApplication == false)

        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().map(\.id) == [tracked.id])
    }

    @Test func theSameLinkSharedTwiceIsSavedOnce() throws {
        let first = try capture("https://jobs.example.test/42?utm_source=mail")
        let second = try capture("https://jobs.example.test/42")
        #expect(queue.earlierCapture(ofSameLinkAs: second)?.id == first.id)
        try ingest()
        #expect(try applications().count == 1)
    }

    @Test func aJobDeletedInTheAppCanBeSharedAgainTheSameDay() throws {
        let first = try capture()
        try queue.saveReading(SharedJobReading(outcome: .unreadable), for: first.id)
        try ingest()
        context.delete(try #require(try applications().first))
        try context.save()

        let again = try capture()
        #expect(queue.earlierCapture(ofSameLinkAs: again) == nil)
        try ingest()
        #expect(try applications().map(\.id) == [again.id])
    }

    // MARK: Undo

    @Test func undoBeforeTheAppSawItLeavesNothing() throws {
        let capture = try capture()
        try queue.markUndone(capture.id)
        #expect(queue.earlierCapture(ofSameLinkAs: SharedJobCapture(url: link)) == nil)
        try ingest()
        #expect(try applications().isEmpty)
        #expect(queue.captures().isEmpty)
    }

    @Test func undoAfterTheAppSavedItDeletesThatApplicationOnly() async throws {
        let other = JobApplication(companyName: "Acme", role: "Engineer", location: "")
        context.insert(other)
        let capture = try capture()
        try queue.saveReading(try #require(await reader(resume: resume).read(capture)), for: capture.id)
        try ingest()
        #expect(try applications().count == 2)
        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().map(\.id) == [other.id])
        #expect(queue.captures().isEmpty)
    }

    @Test func undoAfterAReadThatCameLaterStillDeletes() async throws {
        let capture = try capture()
        try ingest()
        try queue.saveReading(try #require(await reader(resume: resume).read(capture)), for: capture.id)
        try ingest()
        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().isEmpty)
    }

    @Test(arguments: ["note", "status", "role", "task"])
    func undoKeepsAnApplicationTheUserChanged(_ change: String) throws {
        let capture = try capture()
        try queue.saveReading(SharedJobReading(outcome: .unreadable), for: capture.id)
        try ingest()
        let saved = try #require(try applications().first)
        switch change {
        case "note": saved.overviewMarkdown = "Ask Priya about this one."
        case "status": saved.status = .applied
        case "role": saved.role = "Backend Engineer"
        default: context.insert(ApplicationTask(title: "Call them", application: saved))
        }
        try context.save()
        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().count == 1)
        #expect(queue.captures().isEmpty)
    }

    @Test func whatTheUserTypedIsNotOverwrittenByALaterRead() async throws {
        let capture = try capture()
        try ingest()
        let saved = try #require(try applications().first)
        saved.companyName = "Tailwind"
        try context.save()
        try queue.saveReading(try #require(await reader(resume: resume).read(capture)), for: capture.id)
        try ingest()
        #expect(saved.companyName == "Tailwind")
        #expect(saved.role == "Senior Backend Engineer")
        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().count == 1)
    }

    // MARK: Search cycles

    private func cycles() throws -> [JobSearchCycle] { try context.fetch(FetchDescriptor<JobSearchCycle>()) }

    private func shareAndIngest(_ url: String? = nil) throws -> SharedJobCapture {
        let capture = try capture(url)
        try queue.saveReading(SharedJobReading(outcome: .unreadable), for: capture.id)
        #expect(try ingest().failed.isEmpty)
        return capture
    }

    /// The launch step that sweeps up applications without a cycle.
    private func expectBackfillChangesNothing() throws {
        let before = try cycles().map(\.id)
        #expect(try JobSearchCycleMigrationService.backfillImportedCycleIfNeeded(in: context) == nil)
        #expect(try cycles().map(\.id) == before)
        #expect(try cycles().filter(\.isActive).count <= 1)
    }

    @Test func aSharedJobJoinsTheActiveCycle() throws {
        let ended = JobSearchCycle(name: "Last year", startDate: Date(timeIntervalSince1970: 1_700_000_000), endDate: Date(timeIntervalSince1970: 1_710_000_000))
        let active = JobSearchCycle(name: "Winter search", startDate: Date(timeIntervalSince1970: 1_790_000_000), isActive: true)
        context.insert(ended)
        context.insert(active)
        try context.save()

        let capture = try shareAndIngest()
        #expect(try applications().first?.cycle?.id == active.id)
        try expectBackfillChangesNothing()

        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().isEmpty)
        #expect(try cycles().count == 2)
        #expect(active.isActive)
        #expect(active.endDate == nil)
        try expectBackfillChangesNothing()
    }

    @Test func aFirstSharedJobStartsACycleAndUndoRemovesIt() throws {
        let capture = try shareAndIngest()
        #expect(try cycles().map(\.name) == ["Current Search"])
        #expect(try applications().first?.cycle?.isActive == true)
        try expectBackfillChangesNothing()

        try queue.markUndone(capture.id)
        try ingest()
        #expect(try cycles().isEmpty)
        #expect(queue.cycleChange == nil)
        try expectBackfillChangesNothing()
    }

    @Test func undoEndsACycleThatSharingReopened() throws {
        let endDate = Date(timeIntervalSince1970: 1_710_000_000)
        let ended = JobSearchCycle(name: "Last year", startDate: Date(timeIntervalSince1970: 1_700_000_000), endDate: endDate)
        context.insert(ended)
        let old = JobApplication(companyName: "Acme", role: "Engineer", location: "", createdAt: Date(timeIntervalSince1970: 1_705_000_000))
        context.insert(old)
        old.assignCycle(ended)
        try context.save()

        let capture = try shareAndIngest()
        #expect(ended.isActive)
        #expect(ended.endDate == nil)
        try expectBackfillChangesNothing()

        try queue.markUndone(capture.id)
        try ingest()
        #expect(!ended.isActive)
        #expect(ended.endDate == endDate)
        #expect(old.cycle?.id == ended.id)
        try expectBackfillChangesNothing()
    }

    @Test func undoKeepsACycleOtherJobsJoined() throws {
        let first = try shareAndIngest()
        let second = try shareAndIngest("https://jobs.example.test/43")
        try queue.markUndone(first.id)
        try ingest()
        #expect(try cycles().count == 1)
        #expect(try applications().first?.cycle?.isActive == true)
        try expectBackfillChangesNothing()

        try queue.markUndone(second.id)
        try ingest()
        #expect(try cycles().isEmpty)
        #expect(try applications().isEmpty)
    }

    @Test func undoNeverRemovesACycleTheUserStarted() throws {
        _ = try shareAndIngest()
        let own = JobSearchCycle(name: "Contract work", startDate: Date(), isActive: true)
        context.insert(own)
        try JobSearchCycleMigrationService.activate(own, in: context)
        let second = try shareAndIngest("https://jobs.example.test/43")
        #expect(own.applications?.map(\.id) == [second.id])

        try queue.markUndone(second.id)
        try ingest()
        #expect(try cycles().filter(\.isActive).map(\.name) == ["Contract work"])
        #expect(try cycles().count == 2)
        try expectBackfillChangesNothing()
    }

    @Test func undoKeepsAJobMovedToAnotherCycle() throws {
        let capture = try shareAndIngest()
        let other = JobSearchCycle(name: "Contract work", isActive: true)
        context.insert(other)
        try applications().first?.assignCycle(other)
        try context.save()
        try queue.markUndone(capture.id)
        try ingest()
        #expect(try applications().first?.cycle?.id == other.id)
    }

    // MARK: Failures

    @Test func oneFailingCaptureDoesNotStopTheOthers() throws {
        let failing = SharedJobCapture(url: link, createdAt: Date(timeIntervalSinceNow: -60))
        try queue.save(failing)
        let fine = try capture("https://jobs.example.test/43")
        for id in [failing.id, fine.id] { try queue.saveReading(SharedJobReading(outcome: .unreadable), for: id) }
        // A folder where the receipt belongs makes writing it fail.
        let blocker = queue.root.appendingPathComponent(failing.id.uuidString).appendingPathComponent("saved.json")
        try FileManager.default.createDirectory(at: blocker.appendingPathComponent("x"), withIntermediateDirectories: true)

        #expect(try ingest().failed == [failing])
        #expect(queue.receipt(for: fine.id) != nil)
        #expect(try applications().contains { $0.id == fine.id })

        try FileManager.default.removeItem(at: blocker)
        #expect(try ingest().failed.isEmpty)
        #expect(queue.receipt(for: failing.id)?.isOwnApplication == true)
        #expect(Set(try applications().map(\.id)) == [failing.id, fine.id])
        #expect(try applications().count == 2)
        try expectBackfillChangesNothing()
    }

    @Test func aStoreThatRefusesToSaveLosesNothing() throws {
        let url = root.appendingPathComponent("ReadOnly.store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try autoreleasepool { try ModelContext(try SharedContainer.makeModelContainer(at: url)).save() }
        let captures = [try capture(), try capture("https://jobs.example.test/43")]
        let refusing = ModelContext(try SharedContainer.makeReadOnlyModelContainer(at: url))
        #expect(SharedJobIngestor.ingest(from: queue, into: refusing).failed.count == 2)
        #expect(!refusing.hasChanges)

        #expect(try ingest().failed.isEmpty)
        #expect(Set(try applications().map(\.id)) == Set(captures.map(\.id)))
        #expect(try cycles().count == 1)
    }

    @Test func anUnsavedEditSurvivesWhenItCannotBeSaved() async throws {
        let url = root.appendingPathComponent("Edited.store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try autoreleasepool {
            let writer = ModelContext(try SharedContainer.makeModelContainer(at: url))
            writer.insert(JobApplication(companyName: "Acme", role: "Engineer", location: ""))
            try writer.save()
        }
        try await writerIsDone()
        let refusing = ModelContext(try SharedContainer.makeReadOnlyModelContainer(at: url))
        refusing.autosaveEnabled = false
        let edited = try #require(try refusing.fetch(FetchDescriptor<JobApplication>()).first)
        edited.overviewMarkdown = "Ask Priya about the team."
        let captures = [try capture(), try capture("https://jobs.example.test/43")]

        #expect(SharedJobIngestor.ingest(from: queue, into: refusing).couldNotStart)
        #expect(edited.overviewMarkdown == "Ask Priya about the team.")
        #expect(refusing.hasChanges)
        #expect(refusing.insertedModelsArray.isEmpty)
        #expect(Set(queue.captures().map(\.id)) == Set(captures.map(\.id)))
        #expect(captures.allSatisfy { queue.receipt(for: $0.id) == nil })

        #expect(try ingest().failed.isEmpty)
        #expect(Set(try applications().map(\.id)) == Set(captures.map(\.id)))
    }

    // MARK: Needs details

    @Test func olderJobsAreNeverMarkedAsNeedingDetails() {
        let old = JobApplication(
            companyName: JobApplication.unknownCompany, role: JobApplication.unknownRole, location: "",
            createdAt: Date(timeIntervalSince1970: 1_790_000_000)
        )
        #expect(!old.needsDetails)
        #expect(!JobApplication(companyName: "Acme", role: "Engineer", location: "").needsDetails)
    }

    // MARK: The store, settings and pages

    @Test func theStoreIsReadWithoutChangingItOrKeepingItOpen() async throws {
        let url = root.appendingPathComponent("Pipeline.store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try autoreleasepool {
            let container = try SharedContainer.makeModelContainer(at: url)
            let writer = ModelContext(container)
            writer.insert(ResumeMasterRevision(rawJSON: resume, isCurrent: true))
            writer.insert(JobApplication(companyName: "Acme Inc.", role: "Backend Engineer", location: "", jobURL: link + "?utm_source=x"))
            try writer.save()
        }
        try await writerIsDone()
        let before = storeBytes(at: url)
        let contents = try #require(SharedStoreReader.read(storeAt: url))
        #expect(contents.resumeJSON == resume)
        #expect(contents.job(withSameLinkAs: link)?.company == "Acme Inc.")
        #expect(contents.job(withSameLinkAs: "https://jobs.example.test/43") == nil)
        #expect(contents.job(company: "acme", role: "Backend engineer") != nil)
        #expect(storeBytes(at: url) == before)
        #expect(openFiles(in: root).isEmpty)
    }

    @Test func aStoreFromAnOlderVersionIsLeftAloneAndNotRead() async throws {
        let url = root.appendingPathComponent("Old.store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try autoreleasepool {
            let schema = Schema([ResumeMasterRevision.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let writer = ModelContext(container)
            writer.insert(ResumeMasterRevision(rawJSON: resume, isCurrent: true))
            try writer.save()
        }
        try await writerIsDone()
        let before = storeBytes(at: url)
        #expect(SharedStoreReader.read(storeAt: url) == nil)
        #expect(storeBytes(at: url) == before)
        #expect(openFiles(in: root).isEmpty)
        #expect(SharedStoreReader.read(storeAt: root.appendingPathComponent("Missing.store")) == nil)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Missing.store").path))
        try Data("not a database".utf8).write(to: root.appendingPathComponent("Broken.store"))
        #expect(SharedStoreReader.read(storeAt: root.appendingPathComponent("Broken.store")) == nil)
    }

    /// The store and its log; nil for a file that isn't there.
    private func storeBytes(at url: URL) -> [Data?] {
        [try? Data(contentsOf: url), try? Data(contentsOf: URL(fileURLWithPath: url.path + "-wal"))]
    }

    /// The test's own writer moves its log into the store as it closes, which can be a moment after it goes away.
    private func writerIsDone() async throws {
        for _ in 0..<500 where !openFiles(in: root).isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try #require(openFiles(in: root).isEmpty)
    }

    private func openFiles(in folder: URL) -> [String] {
        (0..<1024).compactMap { descriptor in
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(Int32(descriptor), F_GETPATH, &path) == 0 else { return nil }
            let name = String(cString: path)
            return name.contains(folder.lastPathComponent) ? name : nil
        }
    }

    @Test func settingsForThePanelRoundTrip() throws {
        let settings = SharePanelSettings(
            routes: [SharedAIRoute(connectionID: UUID(), provider: .custom, model: "m", address: "ai.example.test")],
            preferences: JobMatchPreferences(preferredSalaryMin: 100, preferredLocations: ["Berlin"]),
            isAppLockOn: true, appearanceMode: "dark", lightThemeStyle: "classic", darkThemeStyle: "coolBlue"
        )
        #expect(SharePanelSettings.load(from: queue) == nil)
        try settings.save(to: queue)
        #expect(SharePanelSettings.load(from: queue) == settings)
        let id = settings.routes[0].connectionID
        #expect(settings.routes[0].route { $0 == id ? "k" : nil } == AIRoute(provider: .custom, model: "m", apiKey: "k", address: "ai.example.test"))
        #expect(settings.routes[0].route { _ in nil } == nil)
        #expect(queue.captures().isEmpty)
    }

    @Test func scriptsAreDroppedBeforeAPageBecomesText() {
        let script = "<SCRIPT type=\"a\">if (a < b) { x() }" + String(repeating: "var a = '<p>no</p>';", count: 200_000) + "</SCRIPT >"
        let html = Data("<html><style>p{}</style>\(script)<p>Kept &amp; read</p><span>a < b</span><svg><path/></svg><p>End</p><script>open".utf8)
        let text = SharedPageFetcher.text(fromHTML: html)
        #expect(text.contains("Kept & read"))
        #expect(text.contains("End"))
        #expect(!text.contains("no"))
        #expect(!text.contains("open"))
        #expect(SharedPageFetcher.withoutScripts(Data(repeating: 65, count: 5_000), limit: 1_000).count <= 1_001)
    }

    // MARK: The panel

    private func panel(
        key: String? = CannedAI.key, lock: Bool = false, jobs: [JobApplication] = [], resume: Bool = true,
        settings: Bool = true, store: Bool = true
    ) throws -> SharePanelModel {
        let url = root.appendingPathComponent("Panel.store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if store {
            try autoreleasepool {
                let writer = ModelContext(try SharedContainer.makeModelContainer(at: url))
                if resume { writer.insert(ResumeMasterRevision(rawJSON: self.resume, isCurrent: true)) }
                jobs.forEach(writer.insert)
                try writer.save()
            }
        }
        if settings {
            try SharePanelSettings(
                routes: [SharedAIRoute(connectionID: UUID(), provider: .openAI, model: "gpt-4o")], preferences: JobMatchPreferences(), isAppLockOn: lock,
                appearanceMode: "system", lightThemeStyle: "classic", darkThemeStyle: "coolBlue"
            ).save(to: queue)
        }
        return SharePanelModel(queue: queue, storeURL: url) { _ in key }
    }

    private func run(_ model: SharePanelModel, _ url: String? = nil, text: String? = nil) async -> SharedJobCapture {
        let capture = SharedJobCapture(url: url ?? link, text: text)
        model.start(with: capture)
        #expect(queue.captures().contains(capture), "saved before anything else happens")
        await model.finish()
        return capture
    }

    @Test func thePanelShowsTheScoreAndTheAppUsesIt() async throws {
        let model = try panel()
        let capture = await run(model)
        guard case .scored(let details, let score) = model.phase else { Issue.record("phase is \(model.phase)"); return }
        #expect(details.role == "Senior Backend Engineer")
        #expect(score.missingSkills.count == 2)
        #expect(!queue.isBeingRead(capture.id))
        #expect(try ingest().unread.isEmpty)
        #expect(try applications().first?.matchAssessment?.overallScore == score.overallScore)
    }

    @Test func appLockHidesEverythingAndMakesNoCall() async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let tracked = JobApplication(companyName: "Tailwind Traders", role: "Senior Backend Engineer", location: "", jobURL: link)
        let model = try panel(key: key, lock: true, jobs: [tracked])
        let capture = await run(model)
        #expect(model.phase == .savedOnly(.appLock))
        #expect(model.similarJob == nil)
        #expect(model.canUndo)
        #expect(CannedAI.requestCount(forKey: key) == 0)
        #expect(queue.reading(for: capture.id) == nil)
        #expect(try ingest().unread == [capture])
    }

    @Test func aTrackedJobIsShownAndNotReadAgain() async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let tracked = JobApplication(companyName: "Tailwind Traders", role: "Engineer", location: "", jobURL: link + "?utm_source=mail", status: .applied)
        let model = try panel(key: key, jobs: [tracked])
        _ = await run(model)
        guard case .alreadyTracked(let job) = model.phase else { Issue.record("phase is \(model.phase)"); return }
        #expect(job?.company == "Tailwind Traders")
        #expect(job?.status == .applied)
        #expect(!model.canUndo)
        #expect(CannedAI.requestCount(forKey: key) == 0)
        try ingest()
        #expect(try applications().isEmpty)
    }

    @Test func sharingAgainBeforeTheAppOpensSaysAlreadySaved() async throws {
        _ = await run(try panel())
        let second = SharePanelModel(queue: queue, storeURL: root.appendingPathComponent("Panel.store")) { _ in CannedAI.key }
        _ = await run(second)
        #expect(second.phase == .alreadyTracked(nil))
        try ingest()
        #expect(try applications().count == 1)
    }

    @Test func theSameRoleUnderAnotherLinkIsSavedAndMentioned() async throws {
        let tracked = JobApplication(companyName: "Tailwind Traders", role: "Senior Backend Engineer", location: "", jobURL: "https://jobs.example.test/9")
        let model = try panel(jobs: [tracked])
        _ = await run(model)
        #expect(model.similarJob?.id == tracked.id)
        guard case .scored = model.phase else { Issue.record("phase is \(model.phase)"); return }
    }

    @Test func aRefusedRequestIsReportedPlainly() async throws {
        let model = try panel(key: "canned-key-refused-declined-\(UUID().uuidString)")
        _ = await run(model)
        guard case .savedOnly(.failed(let message)) = model.phase else { Issue.record("phase is \(model.phase)"); return }
        #expect(message.contains("This request was declined."))
        #expect(try ingest().unread.isEmpty)
        #expect(try applications().count == 1)
    }

    @Test func aMissingModelIsNamedInThePanelAndOnTheJob() async throws {
        let key = "canned-key-refused-\(UUID().uuidString)"
        let model = try panel(key: key)
        _ = await run(model)
        let expected = "gpt-4o isn't available from OpenAI. Choose another model in Settings › AI providers."
        #expect(model.phase == .savedOnly(.failed(expected)))
        #expect(CannedAI.requestCount(forKey: key) == 1)
        #expect(try ingest().unread.isEmpty)
        #expect(try applications().first?.matchAssessment?.lastErrorMessage == expected)
    }

    @Test func missingPiecesStillSaveTheJob() async throws {
        let noKey = try panel(key: nil)
        _ = await run(noKey)
        #expect(noKey.phase == .savedOnly(.apiKey))

        let blocked = SharePanelModel(queue: queue, storeURL: root.appendingPathComponent("Panel.store")) { _ in CannedAI.key }
        _ = await run(blocked, "https://jobs.example.test/blocked/1")
        #expect(blocked.phase == .needsDetails)

        let message = SharePanelModel(queue: queue, storeURL: root.appendingPathComponent("Panel.store")) { _ in CannedAI.key }
        _ = await run(message, "https://jobs.example.test/blocked/2", text: "Senior Backend Engineer at Tailwind Traders")
        guard case .read(_, .noDescription) = message.phase else { Issue.record("phase is \(message.phase)"); return }

        let noStore = SharePanelModel(queue: queue, storeURL: root.appendingPathComponent("None.store")) { _ in CannedAI.key }
        _ = await run(noStore, "https://jobs.example.test/3")
        #expect(noStore.phase == .savedOnly(.app))

        let nothing = SharePanelModel(queue: queue, storeURL: root) { _ in nil }
        nothing.start(with: nil)
        #expect(nothing.phase == .notSaved)
        #expect(queue.captures().count == 4)
    }

    @Test func noResumeStillReadsTheJob() async throws {
        let model = try panel(resume: false)
        _ = await run(model)
        guard case .read(let details, .noResume) = model.phase else { Issue.record("phase is \(model.phase)"); return }
        #expect(details.company == "Tailwind Traders")
    }

    @Test func withoutTheAppsSettingsNothingIsShown() async throws {
        let model = try panel(settings: false)
        _ = await run(model)
        #expect(model.phase == .savedOnly(.app))
    }

    @Test func undoInThePanelStopsTheReading() async throws {
        let model = try panel()
        let capture = SharedJobCapture(url: link)
        model.start(with: capture)
        while model.phase == .saving { await Task.yield() }
        model.undo()
        await model.finish()
        #expect(model.phase == .undone)
        #expect(queue.reading(for: capture.id) == nil)
        try ingest()
        #expect(try applications().isEmpty)
    }

    @Test func sharedContentBecomesACapture() {
        let message = SharedJobCapture.make(link: nil, text: "Check out this job at Acme: https://www.linkedin.com/jobs/view/1/")
        #expect(message?.url == "https://www.linkedin.com/jobs/view/1/")
        #expect(message?.text?.hasPrefix("Check out") == true)
        #expect(SharedJobCapture.make(link: nil, text: "https://acme.example.test/1")?.text == nil)
        #expect(SharedJobCapture.make(link: URL(string: "file:///etc/hosts"), text: "  ") == nil)
        let posting = String(repeating: "Work on https://acme.example.test/blog daily. ", count: 20)
        #expect(SharedJobCapture.make(link: nil, text: posting)?.url == nil)
        #expect(SharedJobCapture.make(link: nil, text: nil) == nil)
    }
}
