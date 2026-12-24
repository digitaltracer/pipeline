import CoreText
import Foundation
import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import PipelineKit

/// Screenshots shared with the panel. The pictures are drawn here and read with the real text recognition; AI replies
/// come from `CannedAI`.
@MainActor
final class ScreenshotTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("screenshots-\(UUID().uuidString)")
    let queue: SharedJobQueue
    let context: ModelContext

    init() throws {
        CannedAI.install()
        queue = SharedJobQueue(root: root.appendingPathComponent("SharedJobs"))
        context = ModelContext(try SharedContainer.makeInMemoryModelContainer())
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Pictures

    /// A posting as a phone breaks it into lines; an empty one starts a new paragraph.
    static let posting = [
        "Senior Backend Engineer", "Tailwind Traders · Remote", "",
        "About the role", "",
        "You will own the ledger behind card payments,", "from the first design to the pager at night.", "",
        "• Build services in Go and PostgreSQL that", "settle two million payments a day.", "",
        "• Run them on Kubernetes with the platform", "team, and share the on-call rota.", "",
        "• Lead incident reviews and turn what they", "find into quarterly plans.", "",
        "• Review designs from three product teams.", "",
        "• Mentor engineers who are new to finance.", "",
        "What you bring", "",
        "Five years of backend work, some of it on", "systems where a mistake costs real money.", "",
        "You write clearly and enjoy explaining why a", "design was chosen over its alternatives.", "",
        "What we offer", "",
        "A salary between 90,000 and 110,000 euros,", "shares, and a budget for your home office.", "",
        "We offer 30 days of holiday and a yearly", "learning budget."
    ]

    private static let lineHeight = 78.0

    /// Draws one screen of the posting between a status bar, a header and a tab bar.
    private func picture(of lines: some Sequence<String>, clock: String = "9:41", height: Int = 2_622, width: Int = 1_206, bars: Bool = true) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let scale = Double(width) / 1_206
        func draw(_ text: String, x: Double, top: Double) {
            let font = CTFontCreateWithName("Helvetica" as CFString, 48 * scale, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
            context.textPosition = CGPoint(x: x * scale, y: Double(height) - (top + 48) * scale)
            CTLineDraw(line, context)
        }
        if bars {
            draw(clock, x: 120, top: 60)
            draw("5G 87", x: 960, top: 60)
            draw("Job details", x: 440, top: 190)
            for (index, name) in ["Home", "Network", "Notices", "Jobs"].enumerated() { draw(name, x: 70 + 300 * Double(index), top: 2_500) }
        }
        for (index, line) in lines.enumerated() where !line.isEmpty { draw(line, x: 60, top: 330 + Self.lineHeight * Double(index)) }

        let url = root.appendingPathComponent("\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func threeScreens() throws -> [URL] {
        [try picture(of: Self.posting[..<20]), try picture(of: Self.posting[13..<32], clock: "9:42"), try picture(of: Self.posting[25...], clock: "9:43")]
    }

    private func capture(_ images: [URL], createdAt: Date = Date()) throws -> SharedJobCapture {
        let capture = SharedJobCapture(createdAt: createdAt, screenshotCount: images.count)
        try queue.save(capture)
        try queue.addImages(images, to: capture.id)
        return capture
    }

    // MARK: Text

    /// Files hands pictures over newest first, so the order they arrive in says nothing.
    @Test(arguments: [[0, 1, 2], [2, 1, 0], [1, 2, 0], [1, 0, 2, 1]]) func overlappingScreenshotsBecomeOneText(_ order: [Int]) async throws {
        let screens = try threeScreens()
        let text = try await ScreenshotReader.text(of: order.map { screens[$0] })
        #expect(text.hasPrefix("Job details\nSenior Backend Engineer"))
        #expect(text.contains("You will own the ledger behind card payments, from the first design to the pager at night.\n"))
        for line in Self.posting where !line.isEmpty {
            let words = line.replacingOccurrences(of: "• ", with: "").replacingOccurrences(of: " · Remote", with: "")
            #expect(text.components(separatedBy: words).count == 2, "\(words) should be there once in:\n\(text)")
        }
        #expect(text.components(separatedBy: "Job details").count == 2)
        #expect(!text.contains("Network"))
        #expect(!text.contains("9:4"))
    }

    @Test func aWholePagePictureIsReadInPieces() async throws {
        let lines = (1...75).map { "Item \($0) asks for steady care with ledgers" }
        let text = try await ScreenshotReader.text(of: [try picture(of: lines, height: 6_300, bars: false)])
        let numbers = text.components(separatedBy: "tem ").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
        #expect(numbers == Array(1...75), "\(text)")
    }

    @Test func largePicturesAreScaledDown() throws {
        let image = try #require(ScreenshotReader.scaledImage(at: try picture(of: Self.posting, height: 8_064, width: 6_048)))
        #expect(image.width * image.height <= 4_100_000)
        #expect(image.width * 4 / 3 - image.height <= 2)
        #expect(ScreenshotReader.scaledImage(at: root.appendingPathComponent("none.png")) == nil)
    }

    private func screen(_ texts: [String], takenAt: Date? = nil, fileDate: Date? = nil) -> ScreenshotReader.Screen {
        .init(lines: lines(texts), height: 2.2, takenAt: takenAt, fileDate: fileDate)
    }

    @Test func picturesThatNothingConnectsGoByTheirDates() {
        let (early, late) = (Date(timeIntervalSince1970: 1_000), Date(timeIntervalSince1970: 2_000))
        func order(_ screens: ScreenshotReader.Screen...) -> [[Int]] { ScreenshotReader.order(of: screens) }
        let (one, two) = (["Senior Engineer at Acme", "Berlin or remote"], ["Mentor other engineers", "Write clear documents"])
        #expect(order(screen(one), screen(two)) == [[0], [1]])
        #expect(order(screen(one, takenAt: late), screen(two, takenAt: early)) == [[1], [0]])
        #expect(order(screen(one, fileDate: late), screen(two, fileDate: early)) == [[1], [0]])
        // The time taken counts before the file's date, and a date only one of them has is no help.
        #expect(order(screen(one, takenAt: early, fileDate: late), screen(two, takenAt: late, fileDate: early)) == [[0], [1]])
        #expect(order(screen(one, takenAt: late), screen(two)) == [[0], [1]])
        // Overlaps count before any date.
        let next = ["Berlin or remote", "Senior Engineer at Acme", "Six weeks of holiday", "A budget for learning"]
        #expect(order(screen(next, takenAt: early), screen(["Welcome to our careers page"] + next.prefix(2), takenAt: late)) == [[1, 0]])
        let all = ScreenshotReader.text(of: [screen(one, takenAt: late), screen(two, takenAt: early)])
        for line in one + two { #expect(all.contains(line)) }
    }

    @Test func barsAreRecognisedInPicturesThatAreNotNeighbours() {
        func picture(_ lines: [String]) -> ScreenshotReader.Screen {
            .init(lines: lines.enumerated().map { .init(text: $1, left: 0.05, right: 0.9, top: 0.6 + Double($0) * 0.1, bottom: 0.65 + Double($0) * 0.1) }
                + [.init(text: "in Easy Apply Save", left: 0.15, right: 0.9, top: 2.05, bottom: 2.08)], height: 2.2)
        }
        var first = picture(["Senior Engineer at Acme", "In Easy Apply Save", "About the job"])
        first.lines.removeLast()
        let text = ScreenshotReader.text(of: [picture(["Six weeks of holiday"]), first, picture(["Build payment services"])])
        #expect(!text.contains("Easy Apply"))
        #expect(text.contains("Six weeks of holiday") && text.contains("Build payment services") && text.contains("About the job"))
        #expect(ScreenshotReader.rows(of: [.init(text: "•••", left: 0.8, right: 0.9, top: 1, bottom: 1.1)]).isEmpty)
    }

    @Test func wordsBrokenAtAHyphenCloseUp() {
        func line(_ text: String, _ top: Double) -> ScreenshotReader.Line { .init(text: text, left: 0.05, right: 0.9, top: top, bottom: top + 0.04) }
        #expect(ScreenshotReader.paragraphs(of: [line("Incident management, on-", 1), line("call excellence", 1.05)]) == "Incident management, on-call excellence")
    }

    private func lines(_ texts: [String]) -> [ScreenshotReader.Line] {
        texts.enumerated().map { .init(text: $1, left: 0.05, right: 0.9, top: Double($0) * 0.1, bottom: Double($0) * 0.1 + 0.05) }
    }

    @Test func onlyAClearOverlapIsRemoved() {
        func join(_ first: [String], _ second: [String]) -> [String] { ScreenshotReader.join(lines(first), lines(second)).map(\.text) }
        let first = ["Senior Engineer", "Build payment services", "Run them in production", "Write clear documents"]
        #expect(join(first, ["Run them in production", "Write clear documents", "Mentor others"]) == first + ["Mentor others"])
        // One line read slightly differently, one half hidden at each edge.
        #expect(join(first + ["Mcntr oth"], ["ld paym", "Run thern in production", "Write clear documents", "Mentor others", "Join us"]) == first + ["Mentor others", "Join us"])
        // Nothing shared, or only a short word: everything stays.
        #expect(join(first, ["Mentor others"]) == first + ["Mentor others"])
        #expect(join(first + ["Apply"], ["Apply", "Mentor others"]) == first + ["Apply", "Apply", "Mentor others"])
        // The same heading far from the edges is no overlap.
        let long = ["Requirements for this role and team"] + (1...6).map { "Point \($0) of the first screen" }
        #expect(join(long, ["Requirements for this role and team", "Something else"]).count == long.count + 2)
        #expect(join([], ["a"]) == ["a"])
        #expect(join(first, first) == first)
    }

    @Test func numbersMustAgreeForLinesToBeTheSame() {
        func isSame(_ first: String, _ second: String) -> Bool { ScreenshotReader.isSame(ScreenshotReader.key(first), ScreenshotReader.key(second)) }
        #expect(isSame("Requirement 3: production Go", "requirement 3 - production Go."))
        #expect(!isSame("Requirement 3: production Go", "Requirement 4: production Go"))
        #expect(!isSame("Go", "Do"))
        #expect(!isSame("—", "•"))
    }

    @Test func rupeesReadAsATwoAreNoAmount() async throws {
        #expect(ScreenshotReader.withRupees("218,00,000 - 224,00,000 a year") == "₹18,00,000 - ₹24,00,000 a year")
        for kept in ["28,00,000", "2,18,00,000", "218,000", "1218,00,000", "Go 1.218,00,000"] {
            #expect(ScreenshotReader.withRupees(kept) == kept)
        }
        #expect(ScreenshotReader.namesACurrency("Rs 8,00,000"))
        #expect(ScreenshotReader.namesACurrency("€90,000"))
        #expect(!ScreenshotReader.namesACurrency("28,00,000 for engineers"))

        let text = Self.posting.joined(separator: "\n").replacingOccurrences(of: "euros", with: "")
        for (amount, count, expected) in [("28,00,000", 1, nil), ("INR 28,00,000", 1, 2_800_000), ("28,00,000", nil, 2_800_000)] as [(String, Int?, Int?)] {
            let capture = SharedJobCapture(text: text + "\n\(amount) a year for this role", screenshotCount: count)
            let reader = SharedJobReader(routes: [AIRoute(provider: .openAI, model: "gpt-4o", apiKey: CannedAI.key)], preferences: JobMatchPreferences())
            #expect(await reader.read(capture)?.details?.salaryMin == expected)
        }
    }

    // MARK: The queue

    @Test func picturesAreDeletedOnceTheyAreRead() async throws {
        let shared = try threeScreens()
        let capture = try capture(shared)
        #expect(queue.images(of: capture.id).count == 3)
        #expect(!shared.contains { FileManager.default.fileExists(atPath: $0.path) })
        let read = await queue.readScreenshots(of: capture)
        #expect(read.text?.contains("Tailwind Traders") == true)
        #expect(queue.images(of: capture.id).isEmpty)
        #expect(queue.captures() == [read])
        #expect(await queue.readWaitingScreenshots() == false)
    }

    @Test func picturesWaitForTheAppWhenThePanelCloses() async throws {
        let capture = try capture(try threeScreens())
        let reading = Task { await queue.readScreenshots(of: capture) }
        reading.cancel()
        #expect(await reading.value.text == nil)
        #expect(queue.images(of: capture.id).count == 3)
        #expect(await queue.readWaitingScreenshots())
        #expect(queue.captures().first?.text?.contains("learning budget") == true)
    }

    @Test func undoAndThreeFailedTriesDeleteThePictures() async throws {
        let undone = try capture([try picture(of: ["Text"])])
        try queue.markUndone(undone.id)
        #expect(queue.images(of: undone.id).isEmpty)

        var stopped = try capture([try picture(of: ["Text"])])
        stopped.screenshotTries = 3
        let read = await queue.readScreenshots(of: stopped)
        #expect(read.text == nil)
        #expect(queue.images(of: stopped.id).isEmpty)
    }

    // MARK: The panel and the store

    private func panel(key: String = CannedAI.key, lock: Bool = false, jobs: [JobApplication] = []) throws -> SharePanelModel {
        let url = root.appendingPathComponent("Panel.store")
        try autoreleasepool {
            let writer = ModelContext(try SharedContainer.makeModelContainer(at: url))
            writer.insert(ResumeMasterRevision(rawJSON: "{\"name\": \"Sam Doe\"}", isCurrent: true))
            jobs.forEach(writer.insert)
            try writer.save()
        }
        try SharePanelSettings(
            routes: [SharedAIRoute(connectionID: UUID(), provider: .openAI, model: "gpt-4o")], preferences: JobMatchPreferences(), isAppLockOn: lock,
            appearanceMode: "system", lightThemeStyle: "classic", darkThemeStyle: "coolBlue"
        ).save(to: queue)
        return SharePanelModel(queue: queue, storeURL: url) { _ in key }
    }

    private func share(_ images: [URL], with model: SharePanelModel) async -> SharedJobCapture {
        let capture = SharedJobCapture(screenshotCount: images.count)
        model.start(with: capture, images: images)
        #expect(queue.images(of: capture.id).count == images.count, "saved before anything is read")
        await model.finish()
        return capture
    }

    private func applications() throws -> [JobApplication] { try context.fetch(FetchDescriptor<JobApplication>()) }

    @Test func screenshotsAreReadAndScoredLikeSharedText() async throws {
        let model = try panel()
        _ = await share(try threeScreens(), with: model)
        guard case .scored(let details, _) = model.phase else { Issue.record("phase is \(model.phase)"); return }
        #expect(details.company == "Tailwind Traders")
        #expect(details.description.hasPrefix("About the role"))
        #expect(details.description.contains("quarterly plans"))
        #expect(details.description.hasSuffix("learning budget."))
        #expect(SharedJobIngestor.ingest(from: queue, into: context).unread.isEmpty)
        let job = try #require(try applications().first)
        #expect(job.jobDescription == details.description)
        #expect(job.matchAssessment?.status == .ready)
        #expect(job.jobURL == nil)
    }

    @Test func aPictureWithoutAJobIsSavedAndNothingIsMadeUp() async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let model = try panel(key: key)
        _ = await share([try picture(of: ["Hello"], bars: false)], with: model)
        #expect(model.phase == .needsDetails)
        #expect(CannedAI.requestCount(forKey: key) == 0)
        let other = SharePanelModel(queue: queue, storeURL: root.appendingPathComponent("Panel.store")) { _ in key }
        _ = await share([try picture(of: ["Lentil soup for four people", "Fry the onions until they are soft,", "then add the lentils and the stock."])], with: other)
        #expect(other.phase == .needsDetails)
        SharedJobIngestor.ingest(from: queue, into: context)
        #expect(try applications().map(\.companyName) == [JobApplication.unknownCompany, JobApplication.unknownCompany])
    }

    @Test func appLockOnlyKeepsTheText() async throws {
        let key = "canned-key-\(UUID().uuidString)"
        let model = try panel(key: key, lock: true)
        let capture = await share([try picture(of: Self.posting[..<20])], with: model)
        #expect(model.phase == .savedOnly(.appLock))
        #expect(CannedAI.requestCount(forKey: key) == 0)
        #expect(queue.images(of: capture.id).isEmpty)
        #expect(SharedJobIngestor.ingest(from: queue, into: context).unread.first?.text?.contains("Tailwind") == true)
    }

    // MARK: Completing a job saved without its text

    private func savedJob(
        company: String = "Tailwind Traders", role: String = "Senior Backend Engineer", location: String = "", text: String? = nil,
        status: ApplicationStatus = .saved, age: TimeInterval = 3_600
    ) -> JobApplication {
        JobApplication(
            companyName: company, role: role, location: location, jobURL: "https://jobs.example.test/blocked/3", jobDescription: text,
            status: status, createdAt: Date().addingTimeInterval(-age)
        )
    }

    private func readCapture() throws -> SharedJobCapture {
        let capture = try capture([])
        var pictured = capture
        pictured.screenshotCount = 1
        try queue.save(pictured)
        let details = SharedJobDetails(
            company: "Tailwind Traders", role: "Senior Backend Engineer", location: "Remote", description: "Go services", salaryMin: 90, salaryMax: 110, currency: .eur
        )
        try queue.saveReading(SharedJobReading(outcome: .read, details: details), for: capture.id)
        return pictured
    }

    @Test func aScreenshotCompletesAJobSavedWithoutText() async throws {
        let model = try panel(jobs: [savedJob()])
        _ = await share(try threeScreens(), with: model)
        guard case .scored = model.phase else { Issue.record("phase is \(model.phase)"); return }
        #expect(model.completedJob?.company == "Tailwind Traders")
        #expect(model.similarJob == nil)

        context.insert(savedJob())
        try context.save()
        #expect(SharedJobIngestor.ingest(from: queue, into: context).unread.isEmpty)
        let jobs = try applications()
        #expect(jobs.count == 1)
        #expect(jobs.first?.jobURL == "https://jobs.example.test/blocked/3")
        #expect(jobs.first?.jobDescription?.contains("quarterly plans") == true)
        #expect(jobs.first?.matchAssessment?.status == .ready)
        SharedJobIngestor.ingest(from: queue, into: context)
        #expect(try applications().count == 1)
    }

    @Test func aJobStillInTheQueueIsCompletedToo() async throws {
        let first = SharedJobCapture(url: "https://jobs.example.test/blocked/4", text: "Senior Backend Engineer at Tailwind Traders", createdAt: Date().addingTimeInterval(-60))
        let link = try panel()
        link.start(with: first)
        await link.finish()
        let model = SharePanelModel(queue: queue, storeURL: root.appendingPathComponent("Panel.store")) { _ in CannedAI.key }
        _ = await share(try threeScreens(), with: model)
        #expect(model.completedJob?.id == first.id)
        SharedJobIngestor.ingest(from: queue, into: context)
        let jobs = try applications()
        #expect(jobs.map(\.id) == [first.id])
        #expect(jobs.first?.jobDescription?.contains("quarterly plans") == true)
    }

    @Test(arguments: ["old", "text", "applied", "role", "place", "two"])
    func whenUnsureItIsSavedSeparately(_ reason: String) throws {
        switch reason {
        case "old": context.insert(savedJob(age: 25 * 3_600))
        case "text": context.insert(savedJob(text: "Go services"))
        case "applied": context.insert(savedJob(status: .applied))
        case "role": context.insert(savedJob(role: "Data Engineer"))
        case "place": context.insert(savedJob(location: "Berlin"))
        default: context.insert(savedJob()); context.insert(savedJob(age: 60))
        }
        try context.save()
        let before = try applications().count
        _ = try readCapture()
        SharedJobIngestor.ingest(from: queue, into: context)
        #expect(try applications().count == before + 1)
    }

    /// The app saved the screenshots as a job of their own, and read them later.
    @Test(arguments: [false, true]) func aLaterReadStillCompletesTheEarlierJob(_ touched: Bool) throws {
        let earlier = savedJob()
        context.insert(earlier)
        try context.save()
        let capture = try capture([])
        #expect(SharedJobIngestor.ingest(from: queue, into: context).unread == [capture])
        if touched { try applications().first { $0.id == capture.id }?.overviewMarkdown = "Ask Priya." }
        let details = SharedJobDetails(company: "Tailwind Traders", role: "Senior Backend Engineer", description: "Go services")
        try queue.saveReading(SharedJobReading(outcome: .read, details: details), for: capture.id)
        SharedJobIngestor.ingest(from: queue, into: context)
        #expect(try applications().count == (touched ? 2 : 1))
        #expect(earlier.jobDescription == (touched ? nil : "Go services"))
    }

    @Test(arguments: [false, true]) func undoTakesTheTextOutAgain(_ touched: Bool) throws {
        let job = savedJob()
        context.insert(job)
        try context.save()
        let capture = try readCapture()
        SharedJobIngestor.ingest(from: queue, into: context)
        #expect(job.jobDescription == "Go services")
        #expect(job.location == "Remote")
        #expect(job.salaryMax == 110)
        if touched { job.overviewMarkdown = "Ask Priya." }
        try queue.markUndone(capture.id)
        SharedJobIngestor.ingest(from: queue, into: context)
        #expect(try applications().map(\.id) == [job.id])
        #expect(job.jobDescription == (touched ? "Go services" : nil))
        #expect(job.location == (touched ? "Remote" : ""))
        #expect(job.salaryMax == (touched ? 110 : nil))
        #expect(queue.captures().isEmpty)
    }
}
