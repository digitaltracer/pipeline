import XCTest

/// Walks the iPhone and Mac apps and saves screen or app-window screenshots. Both use a throwaway store with
/// sample data, so nothing real is read or written.
/// Skipped unless `PIPELINE_TOUR` is set (`TEST_RUNNER_PIPELINE_TOUR=1` from xcodebuild).
final class PipelineTourUITests: XCTestCase {
    private var app: XCUIApplication!
    private var shotCount = 0

    override func setUp() {
        continueAfterFailure = true
    }

    #if !os(macOS)
    private func shot(_ name: String) {
        shotCount += 1
        usleep(700_000)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = String(format: "%02d-%@", shotCount, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 8) -> Bool {
        guard element.waitForExistence(timeout: timeout) else {
            XCTFail("no \(what)")
            shot("missing-\(what.replacingOccurrences(of: " ", with: "-"))")
            return false
        }
        element.tap()
        return true
    }

    private func screenPoint(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func tab(_ section: String) {
        tap(app.buttons["tab-\(section)"].firstMatch, "\(section) tab")
    }

    /// Opens an old section name in the new navigation: Insights tabs, Pipeline filters and Toolkit rows.
    private func open(_ section: String) {
        let insights = ["Dashboard": "Overview", "Weekly Digest": "Weekly review"]
        switch section {
        case "Cost Center":
            openToolkitRow("AI providers")
            _ = scrollTo(app.buttons["ai-spend"].firstMatch, limit: 6)
            tap(app.buttons["ai-spend"].firstMatch, "AI spend row", timeout: 4)
        case "Dashboard", "Weekly Digest":
            tab("insights")
            tap(app.buttons["segment-\(insights[section] ?? "")"].firstMatch, "\(section) segment", timeout: 4)
        case "Upcoming", "Today":
            tab("today")
        case "Discover":
            tab("discover")
        case "Integrations", "Contacts", "Resume", "Prep", "Compare Offers":
            openToolkitRow(section == "Compare Offers" ? "Compare offers" : section)
        default:
            tab("pipeline")
            let chip = app.buttons["filter-\(section)"].firstMatch
            // The chips scroll sideways; drag the row until this one is on screen.
            for _ in 0..<3 where chip.waitForExistence(timeout: 4) {
                let frame = chip.frame
                let offRight = frame.maxX > app.frame.maxX - 4
                guard offRight || frame.minX < 4 else { break }
                let y = frame.midY / app.frame.height
                screenPoint(offRight ? 0.8 : 0.2, y).press(forDuration: 0.05, thenDragTo: screenPoint(offRight ? 0.2 : 0.8, y))
            }
            tap(chip, "\(section) filter", timeout: 4)
        }
        sleep(1)
    }

    /// An application row in Pipeline, found by any text it shows.
    private func row(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The Toolkit hub; tapping the current tab again returns it to its first screen.
    private func openToolkitHub() {
        tab("toolkit")
        if !app.staticTexts["What supports the search"].waitForExistence(timeout: 2) { tab("toolkit") }
    }

    private func openToolkitRow(_ title: String) {
        openToolkitHub()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        var swipes = 0
        while !(row.exists && row.isHittable) && swipes < 3 { app.swipeUp(); swipes += 1 }
        tap(row, "\(title) row", timeout: 4)
    }

    /// Opens one settings pane from the Toolkit hub by its identifier, such as "aiProvider".
    @discardableResult
    private func openSettingsPane(_ pane: String) -> Bool {
        openToolkitHub()
        let row = app.buttons["settings-\(pane)"].firstMatch
        var swipes = 0
        while !(row.exists && row.isHittable) && swipes < 4 { app.swipeUp(); swipes += 1 }
        return tap(row, "\(pane) settings")
    }

    private func scrollShots(_ name: String, pages: Int) {
        shot(name)
        for page in 1...pages {
            app.swipeUp()
            shot("\(name)-\(page)")
        }
    }

    #endif

    private func launch(extraArguments: [String] = []) throws {
        guard ProcessInfo.processInfo.environment["PIPELINE_TOUR"] != nil else {
            throw XCTSkip("set TEST_RUNNER_PIPELINE_TOUR=1")
        }
        app = XCUIApplication()
        app.launchArguments = ["-uiTestIsolatedStore"] + extraArguments
        if let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"], !extraArguments.contains("-appearanceMode") {
            app.launchArguments += ["-appearanceMode", theme]
        }
        app.launch()
    }

    #if !os(macOS)
    /// Swipes up until the element can be tapped, then taps it.
    @discardableResult
    private func scrollToAndTap(_ element: XCUIElement, _ what: String, maxSwipes: Int = 8) -> Bool {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        guard element.exists, element.isHittable else {
            XCTFail("no \(what)")
            shot("missing-\(what.replacingOccurrences(of: " ", with: "-"))")
            return false
        }
        element.tap()
        return true
    }

    /// Every section, the Prep screens and the sheets changed for iPhone.
    func testTour() throws {
        try launch()

        // A first run shows the intro; skipping it is what a person would do.
        let skip = app.buttons["Skip Tour"].firstMatch
        if skip.waitForExistence(timeout: 12) { skip.tap() }

        XCTAssertTrue(app.buttons["tab-today"].firstMatch.waitForExistence(timeout: 20))
        shot("home")

        open("Dashboard")
        scrollShots("dashboard", pages: 4)

        for section in ["Weekly Digest", "Upcoming", "Integrations", "Contacts", "Resume"] {
            open(section)
            shot(section.lowercased().replacingOccurrences(of: " ", with: "-"))
        }

        open("Cost Center")
        scrollShots("cost-center", pages: 3)

        // Prep: list, a finished plan, a plan that waits for review, and the new-plan form.
        open("Prep")
        shot("prep-list")

        if tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Senior Backend Engineer'")).firstMatch, "seeded plan") {
            scrollShots("prep-plan", pages: 3)
            let gap = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Production Kubernetes experience'")).element(boundBy: 0)
            if gap.exists, gap.isHittable {
                gap.tap()
                shot("prep-plan-gap-expanded")
            }
            scrollShots("prep-plan-lower", pages: 3)
            for _ in 0..<8 { app.swipeDown() }
            tap(app.buttons["All prep plans"].firstMatch, "back to plans")
        }

        if tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Platform Engineer'")).firstMatch, "review plan") {
            scrollShots("prep-review", pages: 1)
            for _ in 0..<3 { app.swipeDown() }
            tap(app.buttons["All prep plans"].firstMatch, "back to plans")
        }

        if tap(app.buttons["New prep plan"].firstMatch, "New prep plan") {
            shot("new-prep-plan")
            tap(app.buttons["Paste text"].firstMatch, "Paste text source", timeout: 3)
            shot("new-prep-plan-paste")
            app.swipeUp()
            shot("new-prep-plan-lower")
            tap(app.buttons["Cancel"].firstMatch, "Cancel")
        }

        // Applications: list, detail with the prep button, and the three sheets that used to be too wide.
        open("All Applications")
        shot("applications")

        if tap(app.buttons["add-item"].firstMatch, "add application") {
            shot("add-application")
            tap(app.buttons["Cancel"].firstMatch, "Cancel")
            let discard = app.buttons["Discard"].firstMatch
            if discard.waitForExistence(timeout: 1) { discard.tap() }
        }

        if tap(row("Northwind"), "seeded application") {
            shot("application-detail")
            tap(app.buttons["segment-Match"].firstMatch, "Match tab")
            if scrollToAndTap(app.buttons["Open prep plan"].firstMatch, "Open prep plan") {
                shot("application-prep-plan")
                tap(app.buttons["Done"].firstMatch, "Done")
            }
        }
    }

    /// The intro, one screenshot per step. Simulator only: finishing it changes a synced setting.
    func testOnboarding() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("simulator only")
        #else
        try launch(extraArguments: ["-hasCompletedOnboarding", "NO"])

        guard app.buttons["Skip Tour"].firstMatch.waitForExistence(timeout: 20) else {
            XCTFail("intro did not appear")
            return
        }
        for moment in 1...5 { shot("onboarding-opening-\(moment)") }
        let start = app.buttons["Get started"].firstMatch
        sleep(3)
        shot("onboarding-opening")
        start.tap()
        let practice = app.buttons["try-save"].firstMatch
        XCTAssertTrue(practice.waitForExistence(timeout: 5))
        sleep(1)
        shot("onboarding-save")
        practice.tap()
        shot("onboarding-saving")
        sleep(2)
        shot("onboarding-saved")
        app.buttons["first-run-next"].firstMatch.tap()
        let add = app.buttons["first-run-add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertFalse(add.isEnabled, "nothing to add yet")
        sleep(1)
        shot("onboarding-add")
        for (field, value) in [("company", "Tailwind Test"), ("role", "Staff Engineer"), ("location", "Remote")] {
            app.textFields["first-run-\(field)"].firstMatch.tap()
            app.typeText(value)
        }
        shot("onboarding-add-typing")
        app.typeText("\n")
        app.buttons["Applied"].firstMatch.tap()
        add.tap()
        let finish = app.buttons["first-run-finish"].firstMatch
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Tailwind Test is in"].exists)
        sleep(2)
        shot("onboarding-in")
        finish.tap()
        XCTAssertTrue(app.buttons["tab-pipeline"].firstMatch.waitForExistence(timeout: 5))
        shot("onboarding-today")
        app.buttons["tab-pipeline"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tailwind Test'")).firstMatch.waitForExistence(timeout: 5), "the first job was saved")
        shot("onboarding-pipeline")
        #endif
    }

    /// Settings and the Custom provider. Simulator only: picking a provider changes a synced setting.
    func testSettingsAndCustomProvider() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("simulator only")
        #else
        try launch()

        let skip = app.buttons["Skip Tour"].firstMatch
        if skip.waitForExistence(timeout: 15) { skip.tap() }

        XCTAssertTrue(app.buttons["tab-today"].firstMatch.waitForExistence(timeout: 20))
        guard openSettingsPane("aiProvider") else { return }
        shot("ai-provider")

        if tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Custom'")).firstMatch, "Custom provider card") {
            shot("ai-provider-custom")
            let domain = app.textFields.matching(NSPredicate(format: "placeholderValue == 'example.com/llm'")).firstMatch
            if domain.waitForExistence(timeout: 4) {
                domain.tap()
                domain.typeKey("a", modifierFlags: .command)
                domain.typeText("example.com/llm")
                shot("ai-provider-custom-domain")
            } else {
                app.swipeUp()
                shot("ai-provider-custom-lower")
            }
        }
        #endif
    }
    #endif
}

#if os(iOS)
extension PipelineTourUITests {
    private func beginCapture() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES"])
        if app.buttons["Skip Tour"].exists { app.buttons["Skip Tour"].tap() }
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 12))
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func button(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    @discardableResult
    private func choose(_ label: String) -> Bool {
        let candidates = app.buttons.matching(identifier: label)
        let first = candidates.firstMatch
        guard first.exists else { return false }
        guard let item = first.isHittable ? first : candidates.allElementsBoundByIndex.last(where: { $0.isHittable }),
              item.isEnabled else { return false }
        item.tap()
        return true
    }

    private func slug(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    // Compare the content below the status bar at thumbnail size to stop at the last page.
    private func thumbnail(_ shot: XCUIScreenshot) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 96 * 192)
        guard let image = shot.image.cgImage else { return pixels }
        pixels.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(data: bytes.baseAddress, width: 96, height: 192,
                bitsPerComponent: 8, bytesPerRow: 96, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 192))
        }
        return Array(pixels.dropFirst(12 * 96).dropLast(5 * 96))
    }

    @discardableResult
    private func pages(_ name: String, detail: Bool = false, limit: Int = 36) -> Int {
        var previous: [UInt8] = []
        for page in 1...limit {
            usleep(550_000)
            let screen = XCUIScreen.main.screenshot()
            let pixels = thumbnail(screen)
            if !previous.isEmpty {
                let changed = zip(pixels, previous).filter { abs(Int($0) - Int($1)) > 8 }.count
                if changed < 12 { return page - 1 }
            }
            previous = pixels
            shotCount += 1
            let image = XCTAttachment(screenshot: screen)
            image.name = String(format: "%03d-%@-p%02d", shotCount, name, page)
            image.lifetime = .keepAlways
            add(image)
            point(0.075, detail ? 0.76 : 0.80).press(forDuration: 0.02, thenDragTo: point(0.075, detail ? 0.35 : 0.24),
                                    withVelocity: .default, thenHoldForDuration: 0.22)
        }
        return limit
    }

    private func scrollTo(_ item: XCUIElement, down: Bool = false, limit: Int = 14) -> Bool {
        for _ in 0...limit {
            if item.exists, item.isHittable { return true }
            point(0.075, down ? 0.35 : 0.76).press(forDuration: 0.02,
                thenDragTo: point(0.075, down ? 0.76 : 0.35), withVelocity: .default,
                thenHoldForDuration: 0.16)
        }
        return false
    }

    func testCaptureSections() throws {
        try beginCapture()
        for section in ["today", "pipeline", "discover", "insights", "toolkit"] {
            tab(section)
            pages("section-" + section)
        }
        open("Dashboard")
        pages("dashboard")
        // Re-tapping the tab returns to the top, where the period menu is.
        tab("insights")
        if button("insights-period").waitForExistence(timeout: 4), choose("insights-period") {
            shot("dashboard-period-menu")
            if choose("menu-This cycle") { shot("dashboard-this-cycle") }
        }
        for section in ["Weekly Digest", "Cost Center", "Upcoming", "Integrations", "Discover"] {
            open(section)
            pages(slug(section))
        }
        if scrollTo(button("Watchlist"), down: true, limit: 3), choose("Watchlist") {
            pages("discover-watchlist")
            _ = choose("Done")
        }
        for filter in ["Saved", "Applied", "Interviewing", "Offered", "Rejected", "Archived", "All Applications"] {
            open(filter)
            pages("filter-" + slug(filter))
        }
        _ = choose("Search")
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search company'")).firstMatch
        if search.exists, search.isHittable {
            search.tap()
            search.typeText("Northwind")
            shot("search-matching")
            search.typeText("zzz")
            shot("search-empty")
        }
    }

    func testCaptureSettings() throws {
        try beginCapture()
        openToolkitHub()
        pages("settings-root")
        for pane in ["aiProvider", "searchProfile", "integrations", "notifications", "appearance", "privacy"] {
            guard openSettingsPane(pane) else { continue }
            pages("settings-" + pane)
            if pane == "privacy" {
                let policy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Privacy policy'")).firstMatch
                if scrollTo(policy, down: true, limit: 6) || policy.exists, tap(policy, "privacy policy") {
                    pages("privacy-policy")
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                }
            }
        }
    }

    /// Connects a stand-in Google account; nothing reaches Google or the keychain.
    func testCaptureGoogleCalendar() throws {
        for theme in ["Light", "Dark"] {
            try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme])
            XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 12))
            guard openSettingsPane("integrations") else { return }
            let name = "google-calendar-\(theme.lowercased())"
            shot("\(name)-before")
            guard scrollToAndTap(app.buttons["Connect Google Calendar"].firstMatch, "connect button"),
                  app.buttons["Disconnect"].firstMatch.waitForExistence(timeout: 10) else { return XCTFail("didn't connect") }
            app.swipeDown()
            pages("\(name)-connected", limit: 5)
            openToolkitHub()
            XCTAssertTrue(scrollTo(app.buttons["settings-integrations"].firstMatch, limit: 4))
            shot("\(name)-toolkit-row")
            guard openSettingsPane("integrations"),
                  scrollToAndTap(app.buttons["Disconnect"].firstMatch, "disconnect button"),
                  app.buttons["Connect Google Calendar"].firstMatch.waitForExistence(timeout: 10) else { return XCTFail("didn't disconnect") }
            shot("\(name)-disconnected")
        }
    }

    func testCaptureClaudeSettings() throws {
        try beginCapture()
        openToolkitHub()
        if scrollTo(app.buttons["settings-claude"].firstMatch, limit: 4) { shot("toolkit-claude-row") }
        guard openSettingsPane("claude") else { return }
        pages("settings-claude")
        let export = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Export Claude Skill'")).firstMatch
        if scrollTo(export, down: true, limit: 4) || export.exists, tap(export, "export skill") {
            sleep(2)
            shot("settings-claude-export-skill")
            let close = app.buttons["Close"].firstMatch
            if close.waitForExistence(timeout: 2) { close.tap() } else { point(0.5, 0.3).tap() }
            sleep(1)
        }
        let receipt = app.buttons["import-receipt"].firstMatch
        if scrollTo(receipt, limit: 6) || receipt.exists, tap(receipt, "import receipt") {
            sleep(1)
            shot("settings-claude-opened-application")
        }
    }

    func testCaptureContacts() throws {
        try beginCapture()
        open("Contacts")
        pages("contacts-empty")
        guard choose("add-contact") else { return }
        pages("contact-new")
        let name = app.textFields["Full name"]
        guard name.waitForExistence(timeout: 4) else { return }
        name.tap()
        name.typeText("Jamie Rivera")
        let recruiter = app.buttons["Recruiter"].firstMatch
        if recruiter.exists { recruiter.tap() }
        shot("contact-new-filled")
        guard choose("Save contact") else { return }
        shot("contacts-directory")
        guard tap(row("Jamie Rivera"), "Jamie Rivera") else { return }
        pages("contact-detail")
        if choose("contact-more"), tap(app.buttons["Edit contact"].firstMatch, "Edit contact") {
            pages("contact-edit")
        }
    }

    func testCaptureForms() throws {
        try beginCapture()
        open("All Applications")
        guard choose("add-item") else { return }
        pages("new-application")
        if choose("more-fields") {
            pages("new-application-details")
        }
    }

    func testCaptureResume() throws {
        try beginCapture()
        open("Resume")
        pages("resume-preview")
        _ = scrollTo(button("segment-Source"), down: true, limit: 8)
        if choose("segment-Source") { pages("resume-source") }
        let history = button("History")
        if scrollTo(history, limit: 8), choose("History") {
            pages("resume-history")
            _ = choose("Close")
        }
        _ = scrollTo(button("Add Skill"), down: true, limit: 8)
        if choose("Add Skill") { pages("resume-add-skill") }
    }

    private func openSample() throws {
        try beginCapture()
        open("All Applications")
        XCTAssertTrue(tap(row("Northwind"), "Northwind"))
    }

    /// Scrolls the application screen back up to its tabs without overshooting.
    /// Pulling down at the top dismisses a zoom push, so it drags only while no tab is on screen.
    private func backToTabs() {
        for _ in 0...8 {
            if visibleTab("Overview") != nil { return }
            point(0.075, 0.35).press(forDuration: 0.02, thenDragTo: point(0.075, 0.76), withVelocity: .default,
                                     thenHoldForDuration: 0.16)
        }
    }

    /// The tab on screen by frame: the pinned copy can report not hittable while drawn.
    private func visibleTab(_ name: String) -> XCUIElement? {
        let bottom = app.frame.maxY
        return app.buttons.matching(identifier: "segment-\(name)").allElementsBoundByIndex.first {
            $0.exists && !$0.frame.isEmpty && $0.frame.minY >= 0 && $0.frame.maxY <= bottom
        }
    }

    private func applicationTab(_ name: String) {
        backToTabs()
        if let tab = visibleTab(name) { tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        usleep(400_000)
    }

    func testCaptureApplication() throws {
        try openSample()
        for tab in ["Overview", "Activity", "Match", "People", "Docs"] {
            applicationTab(tab)
            pages("application-tab-" + slug(tab), detail: true)
            backToTabs()
        }
        applicationTab("Overview")
        if choose("edit-application") {
            pages("application-edit")
            _ = choose("Cancel")
        }
        if choose("stage-track") {
            shot("detail-status-menu")
            _ = choose("Interviewing")
        }
        if choose("more-actions") {
            shot("detail-more-menu")
            if choose("Priority") {
                shot("detail-priority-menu")
                _ = choose("Medium")
            } else {
                point(0.15, 0.5).tap()
            }
        }
        for kind in ["Note", "Email", "Call", "Text", "Interview"] {
            guard choose("log-activity") else { return }
            if !choose(kind) { _ = choose("Cancel"); continue }
            pages("application-" + slug(kind))
            if kind == "Interview", choose("Save activity") { continue }
            _ = choose("Cancel")
        }
        for item in ["Follow up", "Cover letter", "Interview prep", "Interview learnings", "Debrief latest"] {
            guard choose("AI tools") else { return }
            if item == "Follow up" { shot("application-ai-menu") }
            guard choose(item) else { point(0.15, 0.5).tap(); continue }
            pages("application-" + slug(item))
            if !choose("Cancel") { _ = choose("Close") }
        }
        applicationTab("Overview")
        pages("application-interviewing-header", detail: true)
        applicationTab("Activity")
        pages("application-interview-timeline", detail: true)
        // The application is pushed in the Pipeline tab: the edge swipe goes back and the dock returns.
        if !choose("Close") { _ = choose("Done") }
        XCTAssertTrue(button("segment-Overview").waitForExistence(timeout: 4) || button("Back").exists)
        point(0.01, 0.5).press(forDuration: 0.05, thenDragTo: point(0.9, 0.5))
        XCTAssertTrue(button("sort-filter").waitForExistence(timeout: 4), "Edge swipe did not return to Pipeline")
        XCTAssertTrue(button("tab-pipeline").waitForExistence(timeout: 2), "Dock did not come back")
        shot("application-swipe-back")
        // Opened from Today, it is pushed in Today and the back button returns there.
        tab("today")
        let fromToday = app.buttons.matching(NSPredicate(format: "label == 'Application'")).firstMatch
        if scrollTo(fromToday, limit: 4) {
            fromToday.tap()
            XCTAssertTrue(button("segment-Overview").waitForExistence(timeout: 4), "Today did not open the application")
            shot("application-from-today")
            _ = choose("Back")
            XCTAssertTrue(button("tab-today").waitForExistence(timeout: 4), "Back did not return to Today")
        }
    }

    func testCaptureWorkspaces() throws {
        try beginCapture()
        open("Dashboard")
        if choose("cycles-goals") {
            pages("dashboard-cycles-goals")
            _ = choose("Done")
        }
        open("Weekly Digest")
        if choose("Generate now") {
            sleep(2)
            pages("weekly-digest-generated")
        }
        open("Integrations")
        pages("integrations")
        open("Cost Center")
        pages("cost-center")
        if scrollTo(button("prices-per-million"), limit: 6), choose("prices-per-million") {
            pages("cost-center-prices")
            _ = choose("Done")
        }
        open("Prep")
        if choose("New prep plan") {
            for source in ["Job URL", "Application", "Paste text"] {
                if choose(source) { pages("new-prep-" + slug(source)) }
            }
        }
    }

    func testCaptureMoreDetail() throws {
        try openSample()
        pages("application-detail", detail: true)
        guard choose("more-actions"), choose("Show all sections") else { return }
        for tab in ["Overview", "Activity", "Match", "People", "Docs"] {
            applicationTab(tab)
            pages("application-all-sections-" + slug(tab), detail: true)
            backToTabs()
        }
        applicationTab("Overview")
        let more = button("more-details")
        if scrollTo(more, limit: 4) { more.tap(); shot("application-more-fields") }
        backToTabs()
        applicationTab("Match")
        if scrollTo(button("Open prep plan"), limit: 6), choose("Open prep plan") {
            pages("linked-prep-plan")
            _ = choose("Done")
        }
        for (item, name, close, tab) in [("Manage", "manage-contacts", "Done", "People"),
                                         ("History", "document-history", "Close", "Docs"),
                                         ("Tailor Resume", "tailor-resume", "Close", "Docs")] {
            applicationTab(tab)
            if scrollTo(button(item), limit: 5), choose(item) {
                pages(name)
                _ = choose(close)
            }
        }
        applicationTab("Docs")
        if scrollTo(button("add-link"), limit: 6) {
            shot("document-add-row")
            if choose("add-link") { pages("document-link"); _ = choose("Cancel") }
        }
        if scrollTo(button("add-note"), limit: 6), choose("add-note") { pages("document-note"); _ = choose("Cancel") }
        applicationTab("Overview")
        if scrollTo(button("Add task"), limit: 6), choose("Add task") { pages("application-add-task"); _ = choose("Cancel") }
        applicationTab("People")
        let research = button("Research")
        if scrollTo(research, limit: 8), choose("Research") {
            pages("company-workspace-research")
            for tab in ["Overview", "Salary"] {
                let control = button(tab)
                if scrollTo(control, down: true, limit: 4), choose(tab) { pages("company-workspace-" + slug(tab)) }
            }
        }
    }

    /// Leaving the first run early, from the opening and from the last form.
    func testCaptureOnboardingPages() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "NO"])
        XCTAssertTrue(button("Skip Tour").waitForExistence(timeout: 12))
        XCTAssertTrue(choose("Skip Tour"))
        XCTAssertTrue(button("tab-today").waitForExistence(timeout: 5))
        app.terminate()

        try launch(extraArguments: ["-hasCompletedOnboarding", "NO"])
        XCTAssertTrue(button("Skip Tour").waitForExistence(timeout: 12))
        point(0.5, 0.3).tap()
        sleep(1)
        shot("intro-hurried")
        XCTAssertTrue(choose("Get started"))
        XCTAssertTrue(button("first-run-next").waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(choose("first-run-next"))
        XCTAssertTrue(button("I'll do this later").waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(choose("I'll do this later"))
        XCTAssertTrue(button("tab-today").waitForExistence(timeout: 5))
    }

    func testCapturePrepPages() throws {
        try beginCapture()
        open("Prep")
        let plan = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Senior Backend Engineer'")).firstMatch
        guard tap(plan, "seeded plan") else { return }
        pages("prep-finished")
        let gap = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Production Kubernetes experience'")).firstMatch
        if gap.isHittable { gap.tap(); pages("prep-kubernetes") }
        let covered = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Covered by your resume'")).firstMatch
        if covered.isHittable { covered.tap(); pages("prep-resume-evidence") }
    }

    func testCaptureFormMenus() throws {
        try beginCapture()
        open("All Applications")
        guard choose("add-item"), scrollTo(button("more-fields"), limit: 4), choose("more-fields") else { return }
        for row in ["Seniority", "Search cycle", "Status", "Add custom status", "Priority", "Interview stage",
                    "Add custom interview stage", "Source", "Add custom source", "Platform", "Currency"] {
            let item = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", row, row + ",")).firstMatch
            guard scrollTo(item, limit: 2) else { continue }
            item.tap()
            shot("form-" + slug(row))
            if row.hasPrefix("Add custom") { _ = choose("Cancel") }
            else { point(0.03, 0.15).tap() }
        }
    }

    func testCaptureRelatedStates() throws {
        try openSample()
        if choose("more-actions"), choose("Delete application"), app.alerts.firstMatch.waitForExistence(timeout: 2) {
            shot("application-delete-confirmation")
            _ = choose("Cancel")
        }
        if choose("stage-track"), choose("Rejected") {
            if button("Skip").waitForExistence(timeout: 3) {
                pages("application-rejection-log")
                _ = choose("Skip")
            }
            pages("application-rejected-detail", detail: true)
            applicationTab("Activity")
            pages("application-rejected-activity", detail: true)
        }
        try beginCapture()
        open("Resume")
        if choose("Add Skill") {
            let skill = app.textFields.containing(NSPredicate(format: "placeholderValue CONTAINS 'Kubernetes'")).firstMatch
            let input = skill.exists ? skill : app.textFields.firstMatch
            if input.isHittable {
                input.tap()
                input.typeText("Kubernetes")
                shot("resume-skill-evidence")
                let bullet = app.textFields["New bullet for this job"].firstMatch
                XCTAssertTrue(bullet.waitForExistence(timeout: 3))
                bullet.tap()
                bullet.typeText("Deployed a sample Go service to Kubernetes.")
                shot("resume-skill-ready")
                XCTAssertTrue(button("Add skill").isEnabled)
                XCTAssertTrue(choose("Add skill"))
                XCTAssertTrue(input.waitForNonExistence(timeout: 5), "saved and closed")
            }
        }
        try beginCapture()
        open("All Applications")
        let card = row("Northwind")
        card.press(forDuration: 1)
        if choose("Set priority") { shot("application-card-priorities"); _ = choose("Medium") }
        if card.isHittable {
            card.press(forDuration: 1)
            if choose("Delete"), !card.exists { pages("application-list-empty") }
        }

    }

    func testCaptureOtherSheets() throws {
        try beginCapture()
        guard openSettingsPane("appearance") else { return }
        XCTAssertTrue(app.staticTexts["Appearance"].waitForExistence(timeout: 4))
        pages("settings-theme")
        try beginCapture()
        open("Dashboard")
        if choose("cycles-goals") {
            let importer = button("Import applications")
            if scrollTo(importer, limit: 5), choose("Import applications") {
                pages("dashboard-cycle-import")
                _ = choose("Cancel")
            }
            _ = choose("Done")
        }
        open("Resume")
        if scrollTo(button("History"), limit: 8), choose("History"), choose("Show diff") { pages("resume-history-diff") }
        try beginCapture()
        open("All Applications")
        guard choose("add-item"), choose("more-fields") else { return }
        captureCompensationFields()
        try openSample()
        applicationTab("Match")
        let prep = button("Open prep plan")
        if scrollTo(prep, limit: 3) { shot("application-job-match-expanded") }
        applicationTab("Overview")
        if scrollTo(button("Add task"), limit: 8), choose("Add task") {
            pages("application-add-task")
            _ = choose("Cancel")
        }
        applicationTab("People")
        let research = button("Research")
        if scrollTo(research, limit: 6), choose("Research"), choose("Salary") {
            let add = button("Add snapshot")
            if scrollTo(add, limit: 4), choose("Add snapshot") { pages("company-new-salary-snapshot") }
        }
    }

    /// The date picker: a day and time from an activity, a day from a task and the new application form, a time from settings.
    func testCaptureDatePicker() throws {
        try openSample()
        if choose("log-activity"), choose("Interview") {
            shot("date-field-when")
            if choose("date-field-When") {
                shot("date-sheet-when")
                _ = choose("date-preset-Tomorrow")
                shot("date-sheet-when-tomorrow")
                let set = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Set to'")).firstMatch
                if set.exists { set.tap() }
                shot("date-field-when-set")
            }
            _ = choose("Cancel")
        }
        applicationTab("Overview")
        if scrollTo(button("Add task"), limit: 8), choose("Add task") {
            shot("date-field-due-empty")
            if choose("date-field-Due date") {
                shot("date-sheet-due")
                _ = choose("date-preset-In a week")
                shot("date-field-due-set")
            }
            _ = choose("Cancel")
        }
        try beginCapture()
        open("All Applications")
        if choose("add-item") {
            // The pinned footer covers the row until the form is scrolled.
            for _ in 0..<2 {
                point(0.075, 0.76).press(forDuration: 0.02, thenDragTo: point(0.075, 0.35), withVelocity: .default,
                                         thenHoldForDuration: 0.16)
            }
        }
        if choose("more-fields") {
            if scrollTo(button("date-field-Applied on"), limit: 14) {
                shot("date-fields-new-application")
                if choose("date-field-Applied on") {
                    shot("date-sheet-applied")
                    _ = choose("date-preset-Yesterday")
                    shot("date-fields-new-application-set")
                }
            } else {
                shot("missing-date-fields-new-application")
            }
        }
        // Read-only: the time rows only show while notifications are on, and nothing here changes a setting.
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-notificationsEnabled", "YES"])
        if button("tab-today").waitForExistence(timeout: 12), openSettingsPane("notifications") {
            if scrollTo(button("time-field-Morning reminder"), limit: 6) {
                shot("time-field-settings")
                if choose("time-field-Morning reminder") { shot("time-sheet") }
            } else {
                shot("missing-time-field-settings")
            }
        }
    }

    private func captureCompensationFields() {
        for (toggle, field) in [("Track expected compensation", "Expected base min"),
                                ("Track final offer compensation", "Offer base")] {
            let control = app.switches[toggle].firstMatch
            guard scrollTo(control, limit: 6) else { continue }
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            let firstField = app.textFields[field].firstMatch
            if firstField.waitForExistence(timeout: 2), scrollTo(firstField, limit: 3) {
                shot("form-" + slug(toggle))
            }
        }
        if app.textFields["Offer base"].firstMatch.exists { pages("form-offer-compensation") }
    }

    func testCaptureMoreMenus() throws {
        try beginCapture()
        openToolkitHub()
        app.swipeUp()
        shot("toolkit-lower")
        try beginCapture()
        open("All Applications")
        if choose("add-item"), choose("more-fields") { captureCompensationFields() }
        try beginCapture()
        open("Resume")
        if choose("segment-Source") {
            point(0.50, 0.77).press(forDuration: 0.02, thenDragTo: point(0.50, 0.36),
                                    withVelocity: .default, thenHoldForDuration: 0.18)
            shot("resume-editor-lower")
        }
    }

    func testCaptureQuestionBank() throws {
        try openSample()
        guard choose("log-activity"), choose("Interview") else { return }
        // The editor can initially display Note on its first presentation.
        let interview = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Structured feedback'")).firstMatch
        if interview.isHittable {
            interview.tap()
        } else {
            app.staticTexts["Interview"].firstMatch.tap()
        }
        guard choose("Save activity"), choose("AI tools"), choose("Interview learnings"),
              choose("segment-Question bank") else { XCTFail("Could not open Question bank"); return }
        pages("application-question-bank")
        for label in ["All categories", "All companies", "All stages"] {
            if choose(label) {
                shot("application-question-" + slug(label))
                _ = choose(label)
            }
        }
    }

    func testCaptureOffers() throws {
        try beginCapture()
        open("All Applications")
        let sample = row("Northwind")
        sample.press(forDuration: 1)
        shot("application-card-menu")
        guard choose("Change status") else { return }
        shot("application-status-menu")
        guard choose("Offered") else { return }
        let second = row("Contoso")
        guard second.waitForExistence(timeout: 4) else { return }
        second.press(forDuration: 1)
        guard choose("Change status"), choose("Offered") else { return }
        open("Compare Offers")
        pages("compare-offers")
        let factor = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Add a factor'")).firstMatch
        if scrollTo(factor, down: true, limit: 8), tap(factor, "Add a factor") { shot("offer-custom-factor") }
    }

    /// Today with nothing due, then after "Not now" and "Add to today", then with no applications.
    func testTodayQuietDay() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestQuietDay"])
        guard app.buttons["Not now: Acme"].firstMatch.waitForExistence(timeout: 12) else { XCTFail("no suggestions on a quiet day"); return }
        sleep(1)
        scrollShots("today-quiet", pages: 1)
        app.swipeDown()
        tap(app.buttons["Not now: Acme"].firstMatch, "Not now")
        XCTAssertTrue(app.buttons["Not now: Fabrikam"].firstMatch.waitForExistence(timeout: 3), "the next match did not appear")
        shot("today-quiet-not-now")
        tap(app.buttons["Draft follow-up"].firstMatch, "Draft follow-up")
        shot("today-quiet-draft")
        app.buttons["Cancel"].firstMatch.exists ? app.buttons["Cancel"].firstMatch.tap() : app.swipeDown(velocity: .fast)
        tap(app.buttons["Add to today"].firstMatch, "Add to today")
        XCTAssertTrue(app.staticTexts["Do now"].firstMatch.waitForExistence(timeout: 3), "the job was not added to today")
        shot("today-after-adding")
        // This sample has enough posted pay for the line of dots.
        tab("insights")
        if button("insights-period").waitForExistence(timeout: 4), choose("insights-period") { _ = choose("menu-This cycle") }
        pages("insights-busy")
        app.terminate()
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestNoApplications"])
        XCTAssertTrue(app.buttons["Add a job"].firstMatch.waitForExistence(timeout: 12))
        shot("today-no-applications")
    }

    /// The Pipeline list: best match first, grouping, the menu's other pages, a score filter and search.
    func testPipelineMenus() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestQuietDay"])
        tap(app.buttons["tab-pipeline"].firstMatch, "Pipeline tab")
        XCTAssertTrue(row("Acme").waitForExistence(timeout: 8))
        XCTAssertLessThan(row("Acme").frame.minY, row("Initech").frame.minY, "the best match is not first")
        XCTAssertLessThan(row("Initech").frame.minY, row("Fabrikam").frame.minY)
        shot("pipeline-list")
        func open(_ item: String) {
            tap(button("sort-filter"), "options")
            tap(button("menu-\(item)"), item, timeout: 3)
        }
        tap(button("sort-filter"), "options")
        shot("pipeline-options")
        tap(button("menu-By match"), "By match")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Strong match'")).firstMatch.waitForExistence(timeout: 3))
        shot("pipeline-by-match")
        open("By stage")
        shot("pipeline-by-stage")
        open("Sort")
        shot("pipeline-sort")
        tap(button("menu-Company name"), "Company name")
        open("Stages in All")
        shot("pipeline-stages")
        tap(button("menu-Stages in All"), "back")
        tap(button("menu-Score"), "Score")
        shot("pipeline-score")
        tap(button("menu-80 and above"), "80 and above")
        XCTAssertTrue(row("Acme").waitForExistence(timeout: 3))
        XCTAssertFalse(row("Globex").exists, "the score filter kept an unscored job")
        shot("pipeline-80-and-above")
        open("Score")
        tap(button("menu-Any score"), "Any score")
        tap(button("Search"), "Search")
        app.typeText("Umb")
        sleep(1)
        XCTAssertFalse(row("Acme").exists)
        shot("pipeline-search")
        tap(button("Close search"), "Close search")
        XCTAssertTrue(row("Acme").waitForExistence(timeout: 3))
    }

    /// The import review screen: the waiting list, one import with every kind of row, a picked match, the result and
    /// an import with mistakes; then Paste on Today and an import link. Seeded by `-uiTestPendingImports`.
    func testCaptureImportReview() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-uiTestPendingImports"])
        if button("Skip Tour").exists { _ = choose("Skip Tour") }
        guard button("import-entry-0").waitForExistence(timeout: 12) else {
            XCTFail("the waiting list didn't open by itself")
            shot("missing-import-waiting-list")
            return
        }
        shot("import-waiting-list")
        tap(button("import-entry-0"), "readable import")
        if button("import-apply").waitForExistence(timeout: 6) {
            pages("import-review", detail: true)
            let pick = button("import-pick-5")
            if scrollTo(pick, limit: 10), tap(pick, "match menu") {
                shot("import-match-menu")
                tap(app.buttons["Fabrikam · Backend Engineer"].firstMatch, "Fabrikam", timeout: 3)
                shot("import-review-matched")
            }
            tap(button("import-apply"), "apply")
            if button("import-done").waitForExistence(timeout: 8) {
                pages("import-result", detail: true)
                tap(button("import-done"), "done")
            }
        }
        if tap(button("import-entry-0"), "import with mistakes", timeout: 4) {
            pages("import-problems", detail: true)
            if choose("import-discard") {
                shot("import-discard-confirm")
                let cancel = app.buttons["Cancel"].firstMatch
                if cancel.exists, cancel.isHittable { cancel.tap() } else { point(0.5, 0.12).tap() }
            }
            _ = choose("import-close")
        }
        sleep(1)
        shot("import-waiting-list-after")
        _ = choose("import-list-done")

        UIPasteboard.general.string = """
        Here is the import for Fabrikam:
        ```json
        {"pipelineImport": 1, "source": {"kind": "email", "ref": "tour-paste"}, "items": [
          {"type": "status", "match": {"company": "Fabrikam"}, "status": "interviewing", "evidence": "Can we set up a call?"},
          {"type": "task", "match": {"company": "Fabrikam"}, "title": "Send times for a call"}]}
        ```
        """
        if choose("add-item"), scrollTo(button("paste-import"), limit: 6), tap(button("paste-import"), "paste button") {
            if button("import-apply").waitForExistence(timeout: 6) { shot("import-pasted") }
            _ = choose("Cancel")
        }

        let linked = #"{"pipelineImport": 1, "source": {"kind": "web", "ref": "https://example.com/jobs/payments", "url": "https://example.com/jobs/payments"}, "items": [{"type": "application", "company": "Litware", "role": "Senior Backend Engineer, Payments", "location": "Remote (EU)", "salary": {"min": 120000, "max": 150000, "currency": "EUR"}}]}"#
        let encoded = Data(linked.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        sleep(1)
        app.open(URL(string: "pipeline://import?d=\(encoded)")!)
        if button("import-apply").waitForExistence(timeout: 8) { shot("import-link") }
        _ = choose("Cancel")

        sleep(1)
        if choose("add-item"), scrollTo(button("paste-import"), limit: 6) { shot("add-application-paste-row") }
    }

    /// Drafts start when their sheet opens, and opening one again shows the same text without another call.
    func testDraftsWriteThemselves() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestCannedAI", "-uiTestAIDelay", "7"])
        tab("pipeline")
        guard tap(row("Northwind"), "Northwind"), choose("AI tools"), choose("Follow up") else { return }
        XCTAssertTrue(app.buttons["Stop"].firstMatch.waitForExistence(timeout: 4), "it did not start on its own")
        shot("draft-follow-up-writing")
        XCTAssertTrue(choose("Stop") && app.buttons["Write it"].firstMatch.waitForExistence(timeout: 2), "Stop did not stop it")
        shot("draft-follow-up-stopped")
        XCTAssertTrue(choose("Write it"))
        let body = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'The ledger work you described'")).firstMatch
        XCTAssertTrue(body.waitForExistence(timeout: 14), "no follow-up was written")
        shot("draft-follow-up")
        XCTAssertTrue(choose("Close") && choose("AI tools") && choose("Follow up"))
        XCTAssertTrue(body.waitForExistence(timeout: 1.5), "opening it again asked for a new draft")
        XCTAssertTrue(choose("Close") && choose("AI tools") && choose("Cover letter"))
        XCTAssertTrue(app.buttons["Stop"].firstMatch.waitForExistence(timeout: 4), "the letter did not start on its own")
        shot("draft-letter-writing")
        func letter(_ tone: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'This is the \(tone) letter'")).firstMatch
        }
        XCTAssertTrue(letter("formal").waitForExistence(timeout: 14), "no letter was written")
        shot("draft-letter")
        XCTAssertTrue(choose("segment-Enthusiastic"))
        XCTAssertTrue(letter("enthusiastic").waitForExistence(timeout: 14), "a new tone did not rewrite the letter")
        shot("draft-letter-enthusiastic")
    }

    /// A pasted link keeps the posting's full text, and the saved job is scored without a tap. AI replies are canned.
    func testNewJobIsScoredOnItsOwn() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestCannedAI"])
        if button("Skip Tour").exists { _ = choose("Skip Tour") }
        tab("pipeline")
        guard choose("add-item") else { return }
        let link = app.descendants(matching: .any)["job-link"].firstMatch
        guard tap(link, "link field") else { return }
        link.typeText("https://jobs.example.test/42")
        guard choose("read-link") else { return }
        let company = app.textFields["Company Name *"].firstMatch
        let filled = expectation(for: NSPredicate(format: "value == 'Tailwind Traders'"), evaluatedWith: company)
        XCTAssertEqual(XCTWaiter().wait(for: [filled], timeout: 15), .completed, "the link was not read")
        shot("link-read")
        guard choose("Add to pipeline") else { return }
        let scored = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Senior Backend Engineer' AND label CONTAINS 'Tailwind Traders' AND label CONTAINS 'Match'")).firstMatch
        XCTAssertTrue(scored.waitForExistence(timeout: 20), "the new job was not scored on its own")
        shot("scored-on-its-own")
        // The sample jobs without a description stay unscored and cost nothing.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '2 jobs have no score'")).firstMatch.exists)
        // Coming back to the app asks for another pass, which must find nothing to do.
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        sleep(4)
        guard tap(scored, "scored job") else { return }
        let lastRequirement = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Requirement 30' AND label CONTAINS 'learning budget'")).firstMatch
        shot("scored-job")
        XCTAssertTrue(lastRequirement.waitForExistence(timeout: 5), "the description is not the posting's full text")
        XCTAssertFalse(lastRequirement.label.contains("Cookie settings"))
    }

    /// AI providers with keys saved: a model for each job, one that is no longer offered, picking another, and a key's menu.
    func testAIProviders() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestAIKeys", "-uiTestCannedAI"])
        guard openSettingsPane("aiProvider") else { return }
        sleep(1)
        scrollShots("ai-providers", pages: 1)
        app.swipeDown()
        let gone = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'No longer offered'")).firstMatch
        XCTAssertTrue(gone.exists, "nothing says the chosen model is gone")
        guard tap(button("ai-slot-Writing"), "Writing row") else { return }
        shot("ai-pick-writing")
        guard tap(button("claude-opus-5-6"), "a model") else { return }
        XCTAssertTrue(button("ai-slot-Writing").waitForExistence(timeout: 3))
        XCTAssertTrue(button("ai-slot-Writing").label.contains("claude-opus-5-6"), "the choice was not kept")
        XCTAssertFalse(gone.exists)
        tap(button("ai-slot-Web research"), "Web research row")
        shot("ai-pick-research")
        tap(button("Cancel"), "Cancel")
        tap(button("More for OpenAI"), "key menu")
        shot("ai-key-menu")
        tap(button("Remove"), "Remove")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Web research will need another model'")).firstMatch.waitForExistence(timeout: 3))
        shot("ai-remove")
    }

    /// Nothing is assumed about a model: choosing one gives it a small task, and the row says what happened.
    func testModelsAreChecked() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestGatewayOnly", "-uiTestCannedAI"])
        guard openSettingsPane("aiProvider") else { return }
        func note(_ text: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
        func pick(_ model: String, for slot: String) { tap(button("ai-slot-\(slot)"), slot); tap(button(model), model) }
        // Never tried, so it is checked as the pane opens.
        XCTAssertTrue(note("gpt-6-luna can't search the web through Work gateway. It answered without searching.").waitForExistence(timeout: 8))
        shot("ai-check-no-sources")
        pick("gpt-6.2-sol", for: "Web research")
        XCTAssertTrue(note("Asking gpt-6.2-sol to search the web").waitForExistence(timeout: 3), "choosing a model did not check it")
        shot("ai-check-running")
        let research = app.staticTexts["ai-check-Web research"].firstMatch
        XCTAssertTrue(research.waitForNonExistence(timeout: 8), "a model that can search needs no message")
        shot("ai-check-searches")
        pick("llama-4", for: "Web research")
        XCTAssertTrue(note("llama-4 can't search the web through Chat only").waitForExistence(timeout: 8), "an address without search shows no error")
        shot("ai-check-no-endpoint")
        pick("llama-4", for: "Writing")
        XCTAssertTrue(note("Checking llama-4").waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["ai-check-Writing"].firstMatch.waitForNonExistence(timeout: 8), "a model that answers needs no message")
        pick("llama-4", for: "If one of these fails")
        XCTAssertTrue(note("won't stand in for Web research").waitForExistence(timeout: 8))
        shot("ai-check-all")
    }

    /// The first key: providers to choose from, a refused key, then one that works and does every job.
    func testAddFirstAIKey() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-uiTestCannedAI", "-uiTestNoAIKey"])
        guard openSettingsPane("aiProvider") else { return }
        shot("ai-no-keys")
        guard tap(button("ai-provider-openai"), "OpenAI") else { return }
        shot("ai-add")
        let key = app.descendants(matching: .any)["ai-key"].firstMatch
        guard tap(key, "key field") else { return }
        key.typeText("wrong")
        sleep(3)
        shot("ai-add-refused")
        XCTAssertFalse(button("Add").isEnabled, "a refused key can be added")
        key.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "canned-key")
        XCTAssertTrue(app.staticTexts["The key works. It offers 2 models."].waitForExistence(timeout: 8))
        shot("ai-add-works")
        tap(button("Add"), "Add")
        XCTAssertTrue(button("ai-slot-Writing").waitForExistence(timeout: 4))
        for job in ["Reading and scoring", "Writing", "Web research"] {
            XCTAssertTrue(button("ai-slot-\(job)").label.contains("gpt-6.2-sol"), job)
        }
        shot("ai-first-key-added")
    }

    /// The App Intents' own perform steps, run in the app a few seconds after launch by `-uiTestRunIntent`.
    func testCaptureIntents() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        let base = ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-uiTestRunIntent"]

        try launch(extraArguments: base + ["import"])
        if button("Skip Tour").exists { _ = choose("Skip Tour") }
        if button("import-apply").waitForExistence(timeout: 12) {
            pages("intent-import-review", detail: true)
            tap(button("import-apply"), "apply")
            if button("import-done").waitForExistence(timeout: 8) {
                shot("intent-import-result")
                tap(button("import-done"), "done")
            }
        } else {
            XCTFail("the import intent didn't open the review screen")
            shot("missing-intent-import-review")
        }
        app.terminate()

        try launch(extraArguments: base + ["waiting"])
        if button("Skip Tour").exists { _ = choose("Skip Tour") }
        if button("import-list-done").waitForExistence(timeout: 12) {
            shot("intent-waiting-list")
        } else {
            XCTFail("the waiting-imports intent didn't open the list")
            shot("missing-intent-waiting-list")
        }
        app.terminate()

        try launch(extraArguments: base + ["open"])
        if button("Skip Tour").exists { _ = choose("Skip Tour") }
        let logActivity = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Log activity")).firstMatch
        if !logActivity.waitForExistence(timeout: 12) || !app.staticTexts["Platform Engineer"].exists {
            XCTFail("the open-application intent didn't open Contoso")
        }
        shot("intent-open-application")
    }
}
#endif

#if targetEnvironment(simulator)
/// The share panel, opened from Safari's own share sheet on pages this test serves. AI replies are canned, and the
/// panel uses the tour's queue and store. Simulator only, like the panel's test hooks.
extension PipelineTourUITests {
    private var safari: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.mobilesafari") }
    private static let pages = TestPages()

    private func launchForSharing(_ extraArguments: [String] = [], keepingData: Bool = false) throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: [
            "-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-uiTestShareTour", "-uiTestCannedAI"
        ] + (keepingData ? ["-uiTestKeepShareTour"] : []) + extraArguments)
        if button("Skip Tour").exists { _ = choose("Skip Tour") }
        XCTAssertTrue(app.buttons["tab-pipeline"].firstMatch.waitForExistence(timeout: 10))
    }

    /// Closes the app for good, so the panel has to open a store that nothing else holds.
    private func closeApp() {
        sleep(1)
        app.terminate()
    }

    private func openPage(_ path: String) {
        safari.launch()
        safari.open(URL(string: "http://localhost:\(Self.pages.port)/\(path)")!)
        XCTAssertTrue(safari.staticTexts[path == "links" ? "Job links" : "About the role"].firstMatch.waitForExistence(timeout: 15), "page \(path)")
    }

    private func pickPipeline() -> Bool {
        let target = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Pipeline'")).firstMatch
        // At large text sizes the row of apps scrolls sideways.
        for _ in 0..<4 where !(target.waitForExistence(timeout: 3) && target.isHittable) {
            safari.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.755))
                .press(forDuration: 0.05, thenDragTo: safari.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.755)))
        }
        guard tap(target, "Pipeline in the share sheet") else { return false }
        return safari.staticTexts["share-title"].firstMatch.waitForExistence(timeout: 10)
    }

    /// The entry in the share sheet's list of actions, which is below the row of apps.
    private func pickAction() -> Bool {
        let app = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Pipeline'")).firstMatch
        XCTAssertTrue(app.waitForExistence(timeout: 10), "Pipeline left the row of apps")
        shot("share-sheet")
        let action = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Pipeline'")).firstMatch
        for _ in 0..<4 where !(action.waitForExistence(timeout: 2) && action.isHittable) {
            safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: safari.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        }
        shot("share-sheet-actions")
        guard tap(action, "Save to Pipeline in the list of actions") else { return false }
        return safari.staticTexts["share-title"].firstMatch.waitForExistence(timeout: 10)
    }

    private func sharePage(_ path: String, pick: (() -> Bool)? = nil) -> Bool {
        openPage(path)
        let more = safari.buttons["MoreMenuButton"].firstMatch
        let share = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Share' OR identifier == 'ShareButton'")).firstMatch
        for _ in 0..<3 where !share.exists {
            more.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = share.waitForExistence(timeout: 3)
        }
        return tap(share, "Share in Safari") && (pick ?? pickPipeline)()
    }

    /// Shares a link without its page, as most apps do. The page's button opens the share sheet itself.
    private func shareLink(_ title: String, pick: (() -> Bool)? = nil) -> Bool {
        openPage("links")
        return tap(safari.buttons[title].firstMatch, title) && (pick ?? pickPipeline)()
    }

    @discardableResult
    private func panel(says title: String, timeout: TimeInterval = 15) -> Bool {
        let text = safari.staticTexts.matching(NSPredicate(format: "identifier == 'share-title' AND label == %@", title)).firstMatch
        let found = text.waitForExistence(timeout: timeout)
        XCTAssertTrue(found, "the panel didn't say \(title)")
        return found
    }

    private func panelShows(_ text: String, timeout: TimeInterval = 15) {
        let match = safari.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: timeout), "the panel didn't show \(text)")
    }

    private func closePanel() {
        safari.buttons["share-done"].firstMatch.tap()
        XCTAssertTrue(safari.buttons["share-done"].firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(safari.state, .runningForeground, "closing the panel left Safari")
    }

    private func pipelineRow(_ parts: String...) -> XCUIElement {
        app.buttons.matching(NSCompoundPredicate(andPredicateWithSubpredicates: parts.map { NSPredicate(format: "label CONTAINS %@", $0) })).firstMatch
    }

    /// The action does what the app in the row does, for a page and a link, and both together still save a job once.
    func testSaveToPipelineAction() throws {
        try launchForSharing()
        closeApp()
        guard sharePage("job", pick: pickAction) else { return }
        panelShows("Match")
        shot("action-page-scored")
        closePanel()
        guard shareLink("Open job", pick: pickAction) else { return }
        panelShows("Match")
        shot("action-link-scored")
        closePanel()
        guard shareLink("Open job") else { return }
        panel(says: "Already in Pipeline")
        closePanel()

        try launchForSharing(keepingData: true)
        tab("pipeline")
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tailwind Traders'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        sleep(3)
        XCTAssertEqual(rows.count, 2)
        shot("action-in-pipeline")
        closeApp()
        guard shareLink("Open job", pick: pickAction) else { return }
        panel(says: "Already in Pipeline")
        closePanel()
    }

    /// Pictures go through the action as well.
    func testSaveToPipelineActionWithScreenshots() throws {
        try launchForSharing()
        guard shareLink("Three screenshots", pick: pickAction) else { return }
        panelShows("Match", timeout: 40)
        shot("action-screenshots-scored")
        safari.buttons["share-undo"].firstMatch.tap()
        panel(says: "Not saved")
        shot("action-undone")
        closePanel()
    }

    /// A page is read and scored with the app closed, then shows up scored in Pipeline, and isn't added twice.
    func testShareScoredJob() throws {
        try launchForSharing()
        closeApp()
        guard sharePage("job") else { return }
        shot("share-reading")
        panelShows("Match")
        shot("share-scored")
        panelShows("Kubernetes in production", timeout: 2)
        closePanel()
        shot("share-back-in-safari")

        try launchForSharing(keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Senior Backend Engineer", "Tailwind Traders", "Match").waitForExistence(timeout: 10))
        shot("share-in-pipeline")
        closeApp()

        guard sharePage("job") else { return }
        panel(says: "Already in Pipeline")
        shot("share-already-saved")
        closePanel()
        try launchForSharing(keepingData: true)
        tab("pipeline")
        sleep(3)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tailwind Traders'")).count, 1)
    }

    /// A link whose page is blocked is saved, marked, and finished by pasting its text.
    func testShareNeedsDetails() throws {
        try launchForSharing()
        guard shareLink("Blocked job") else { return }
        panel(says: "Saved, needs details")
        shot("share-needs-details")
        closePanel()

        try launchForSharing(keepingData: true)
        tab("pipeline")
        let row = pipelineRow("Unknown Role", "Needs details")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shot("needs-details-row")
        guard tap(row, "the marked job") else { return }
        sleep(1)
        shot("needs-details-job")
        guard tap(button("add-job-text"), "Add job text") else { return }
        shot("needs-details-sheet")
        let editor = app.textViews["job-text"].firstMatch
        guard tap(editor, "job text field") else { return }
        editor.typeText("Tailwind Traders. About the role: You will own the ledger. We offer holiday and a yearly learning budget.")
        shot("needs-details-pasted")
        guard tap(button("Read and score"), "Read and score") else { return }
        XCTAssertTrue(app.staticTexts["Senior Backend Engineer"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Match 8'")).firstMatch.waitForExistence(timeout: 15))
        shot("needs-details-filled")
    }

    /// A link alone is fetched by the panel. Undo leaves nothing behind.
    func testShareLinkAndUndo() throws {
        try launchForSharing()
        guard shareLink("Open job") else { return }
        panelShows("Match")
        shot("share-link-scored")
        safari.buttons["share-undo"].firstMatch.tap()
        panel(says: "Not saved")
        shot("share-undone")
        closePanel()
        try launchForSharing(keepingData: true)
        tab("pipeline")
        sleep(4)
        XCTAssertFalse(pipelineRow("Tailwind Traders").exists)
    }

    /// The AI service is down when the job is shared and through several openings of the app. The job waits, says why,
    /// and is read and scored once the service is back.
    func testShareDuringAnOutage() throws {
        try launchForSharing(["-uiTestAIDown"])
        guard sharePage("job") else { return }
        panel(says: "Saved, not read yet", timeout: 25)
        panelShows("OpenAI isn't responding (error 502)", timeout: 3)
        shot("share-outage")
        closePanel()

        try launchForSharing(["-uiTestAIDown"], keepingData: true)
        tab("pipeline")
        for _ in 0..<4 {
            sleep(5)
            XCUIDevice.shared.press(.home)
            sleep(1)
            app.activate()
        }
        let row = pipelineRow("Unknown Role", "Not read yet")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shot("outage-row")
        guard tap(row, "the waiting job") else { return }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS \"OpenAI isn't responding (error 502). Pipeline keeps trying\"")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(button("add-job-text").exists)
        shot("outage-card")

        try launchForSharing(keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Senior Backend Engineer", "Tailwind Traders", "Match").waitForExistence(timeout: 25), "the job was not read after the outage")
        shot("outage-over")
    }

    /// Reading works and scoring is down: the details show at once, and the score follows once the service is back.
    func testShareWhileScoringIsDown() throws {
        try launchForSharing(["-uiTestScoringDown"])
        guard sharePage("job") else { return }
        panelShows("OpenAI isn't responding (error 502). There is no score yet.", timeout: 25)
        panelShows("Tailwind Traders", timeout: 2)
        shot("scoring-down-panel")
        closePanel()

        try launchForSharing(["-uiTestScoringDown"], keepingData: true)
        tab("pipeline")
        let row = pipelineRow("Senior Backend Engineer", "Tailwind Traders")
        guard tap(row, "the unscored job") else { return }
        sleep(12)
        applicationTab("Match")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS \"OpenAI isn't responding (error 502). Pipeline keeps trying\"")).firstMatch.waitForExistence(timeout: 8))
        shot("scoring-down-match")

        try launchForSharing(keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Senior Backend Engineer", "Tailwind Traders", "Match").waitForExistence(timeout: 25), "the score never came")
        shot("scoring-down-over")
    }

    /// A site that refuses the plain download, as LinkedIn does, is read in a web view: by the panel, then by the app.
    func testSharePageThatRefusesDownloads() throws {
        try launchForSharing()
        guard shareLink("Walled job") else { return }
        panelShows("Match", timeout: 30)
        panelShows("Tailwind Traders", timeout: 2)
        shot("share-walled")
        closePanel()

        try launchForSharing(["-uiTestShareAppLock"])
        guard shareLink("Walled job") else { return }
        panelShows("App lock is on", timeout: 5)
        closePanel()
        try launchForSharing(["-uiTestShareAppLock"], keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Senior Backend Engineer", "Tailwind Traders", "Match").waitForExistence(timeout: 30))
        shot("walled-read-by-app")
    }

    /// A sign-in page is no posting: the job is saved and nothing is made up.
    func testShareSignInPage() throws {
        try launchForSharing()
        guard shareLink("Sign-in job") else { return }
        panel(says: "Saved, needs details", timeout: 30)
        shot("share-sign-in-page")
        closePanel()
        try launchForSharing(keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Unknown Role", "Needs details").waitForExistence(timeout: 10))
    }

    /// One screenshot, then three that overlap, are read on the device and scored like shared text.
    func testShareScreenshots() throws {
        try launchForSharing()
        guard shareLink("One screenshot") else { return }
        shot("share-screenshot-reading")
        panelShows("Match", timeout: 40)
        shot("share-one-screenshot")
        closePanel()
        guard shareLink("Three screenshots") else { return }
        panelShows("Match", timeout: 40)
        shot("share-three-screenshots")
        closePanel()

        try launchForSharing(keepingData: true)
        tab("pipeline")
        let rows = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tailwind Traders'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 2)
        shot("screenshots-in-pipeline")
        guard tap(rows.firstMatch, "the job from three screenshots") else { return }
        sleep(1)
        applicationTab("Overview")
        app.swipeUp()
        shot("screenshots-job-text")
    }

    /// Closing the panel before it has read the pictures leaves them to the app.
    func testShareScreenshotsClosedEarly() throws {
        try launchForSharing()
        closeApp()
        guard shareLink("Ten screenshots") else { return }
        closePanel()
        try launchForSharing(keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Senior Backend Engineer", "Tailwind Traders", "Match").waitForExistence(timeout: 60))
        shot("closed-early-in-pipeline")
    }

    /// A job saved with its names but no text gets the text from screenshots shared later, and no second job is added.
    func testShareScreenshotsCompleteAJob() throws {
        try launchForSharing()
        guard shareLink("Named job") else { return }
        panel(says: "Saved, but the job text is missing", timeout: 30)
        shot("share-named-job")
        closePanel()
        guard shareLink("Three screenshots") else { return }
        panelShows("Match", timeout: 40)
        panelShows("You saved this job earlier without its text", timeout: 2)
        shot("share-completed-job")
        closePanel()

        try launchForSharing(keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Senior Backend Engineer", "Tailwind Traders", "Match").waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tailwind Traders'")).count, 1)
        shot("completed-in-pipeline")
    }

    /// Photos offers Pipeline for a picture. This one is no job, so it is saved and nothing is made up.
    func testSharePhotoFromPhotos() throws {
        try launchForSharing()
        closeApp()
        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        shot("photos-opened")
        for title in ["Continue", "Not Now", "Don’t Allow"] where photos.buttons[title].firstMatch.waitForExistence(timeout: 2) {
            photos.buttons[title].firstMatch.tap()
        }
        let photo = photos.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        guard photo.waitForExistence(timeout: 10) else { return XCTFail("no photo") }
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        guard tap(photos.buttons["Share"].firstMatch, "Share in Photos") else { return }
        let target = photos.descendants(matching: .any).matching(NSPredicate(format: "label == 'Pipeline'")).firstMatch
        guard tap(target, "Pipeline in the share sheet") else { return }
        let title = photos.staticTexts.matching(NSPredicate(format: "identifier == 'share-title' AND label == 'Saved, needs details'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 40))
        shot("share-photo")
        photos.buttons["share-done"].firstMatch.tap()
    }

    /// Ten full-size screenshots, held open so the extension's memory can be read from outside.
    func testShareTenScreenshots() throws {
        try launchForSharing()
        closeApp()
        guard shareLink("Ten screenshots") else { return }
        panelShows("Match", timeout: 90)
        shot("share-ten-screenshots")
        sleep(4)
        closePanel()
    }

    /// A heavy page in the web view, held open so the extension's memory can be read from outside.
    func testShareHeavyWebPage() throws {
        try launchForSharing()
        closeApp()
        guard shareLink("Heavy job") else { return }
        panelShows("Match", timeout: 30)
        shot("share-heavy-page")
        sleep(6)
        closePanel()
    }

    /// A page of over 3 MB, held open so the extension's memory can be read from outside.
    func testShareLargePage() throws {
        try launchForSharing()
        closeApp()
        guard shareLink("Large job") else { return }
        panelShows("Match", timeout: 30)
        shot("share-large-page")
        sleep(6)
        closePanel()
    }

    /// With app lock on the panel saves and shows nothing else; the app reads the job later.
    func testShareWithAppLock() throws {
        try launchForSharing(["-uiTestShareAppLock"])
        guard sharePage("job") else { return }
        sleep(4)
        panelShows("App lock is on", timeout: 3)
        XCTAssertFalse(safari.staticTexts["Tailwind Traders · Remote"].exists)
        shot("share-app-lock")
        closePanel()
        try launchForSharing(["-uiTestShareAppLock"], keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Senior Backend Engineer", "Tailwind Traders", "Match").waitForExistence(timeout: 20))
        shot("app-lock-in-pipeline")
    }

    /// A provider that refuses the request: the job stays, the panel says so, and nothing is sent again.
    func testShareRefusedByProvider() throws {
        try launchForSharing(["-uiTestRefuseAI"])
        guard sharePage("job") else { return }
        panel(says: "Saved, but reading and scoring failed")
        panelShows("isn't available from OpenAI. Choose another model in Settings", timeout: 3)
        shot("share-refused")
        closePanel()
        try launchForSharing(["-uiTestRefuseAI"], keepingData: true)
        tab("pipeline")
        XCTAssertTrue(pipelineRow("Unknown Role", "Needs details").waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        sleep(4)
        shot("refused-in-pipeline")
    }
}

import Network

/// Two pages on a free local port: a job posting, and links to jobs.
private final class TestPages: @unchecked Sendable {
    let port: UInt16
    private let listener: NWListener

    init() {
        listener = try! NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let body = request.hasPrefix("GET /links") ? Self.links : Self.job
                let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .global())
        ready.wait()
        port = listener.port!.rawValue
    }

    private static let style = "<meta name='viewport' content='width=device-width'><style>body{font:17px -apple-system;margin:20px}button{font:inherit;padding:14px;margin:5px 0}</style>"

    private static let job = """
    <html><head><title>Senior Backend Engineer - Tailwind Traders</title>\(style)</head><body><nav>Home Jobs Sign in</nav>
    <h1>Senior Backend Engineer</h1><p>Tailwind Traders, Remote</p><h2>About the role</h2><p>You will own the ledger behind card payments.</p>
    <ul>\((1...12).map { "<li>Requirement \($0): production Go, PostgreSQL and Kubernetes, with on-call shared by the team.</li>" }.joined())</ul>
    <p>We offer 30 days of holiday and a yearly learning budget.</p><footer>Cookie settings</footer></body></html>
    """

    private static let links = """
    <html><head><title>Job links</title>\(style)</head><body><h1>Job links</h1>
    <button onclick="share('/42')">Open job</button><button onclick="share('/blocked/7')">Blocked job</button>
    <button onclick="share('/large')">Large job</button><button onclick="share('/walled/1')">Walled job</button>
    <button onclick="share('/signin/1')">Sign-in job</button><button onclick="share('/heavy/1')">Heavy job</button>
    <button onclick="share('/blocked/8','Senior Backend Engineer at Tailwind Traders')">Named job</button>
    <button onclick="pictures(one)">One screenshot</button><button onclick="pictures(three)">Three screenshots</button>
    <button onclick="pictures(ten)">Ten screenshots</button>
    <script>function share(path,text){navigator.share({url:location.origin+path,text})}\(screenshots)</script></body></html>
    """

    /// Draws phone screenshots of a posting, each overlapping the one before it.
    private static let screenshots = """
    const lines = ['Senior Backend Engineer','Tailwind Traders · Remote','','About the role','',
      'You will own the ledger behind card payments,','from the first design to the pager at night.','',
      '• Build services in Go and PostgreSQL that','settle two million payments a day.','',
      '• Run them on Kubernetes with the platform','team, and share the on-call rota.','',
      '• Lead incident reviews and turn what they','find into quarterly plans.','',
      '• Review designs from three product teams.','','• Mentor engineers who are new to finance.','',
      'What you bring','','Five years of backend work, some of it on','systems where a mistake costs real money.','',
      'You write clearly and enjoy explaining why a','design was chosen over its alternatives.','',
      'What we offer','','A salary between 90,000 and 110,000 euros,','shares, and a budget for your home office.','',
      'We offer 30 days of holiday and a yearly','learning budget.'];
    function screen(lines, clock) {
      const canvas = document.createElement('canvas'), pen = canvas.getContext('2d');
      canvas.width = 1206; canvas.height = 2622;
      pen.fillStyle = '#fff'; pen.fillRect(0, 0, 1206, 2622); pen.fillStyle = '#111'; pen.font = '48px -apple-system';
      pen.fillText(clock, 120, 108); pen.fillText('5G 87', 960, 108); pen.fillText('Job details', 440, 238);
      ['Home','Network','Notices','Jobs'].forEach((name, index) => pen.fillText(name, 70 + 300 * index, 2548));
      lines.forEach((line, index) => pen.fillText(line, 60, 378 + 78 * index));
      const bytes = atob(canvas.toDataURL('image/png').split(',')[1]);
      return new File([Uint8Array.from(bytes, c => c.charCodeAt(0))], clock.replace(':', '') + '.png', {type: 'image/png'});
    }
    const one = () => [screen(lines.slice(0, 26), '9:41')];
    // Newest first, as Files hands them over.
    const three = () => [screen(lines.slice(25), '9:43'), screen(lines.slice(13, 32), '9:42'), screen(lines.slice(0, 20), '9:41')];
    const ten = () => [...Array(9).keys()].map(page => screen(page ? [...Array(26).keys()].map(row =>
      'Point ' + (page * 22 + row) + ' of this long and detailed list') : lines.slice(0, 26), '9:4' + page)).concat(screen(lines.slice(20), '9:50'));
    function pictures(make) { navigator.share({files: make()}) }
    """
}
#endif

#if os(macOS)
extension PipelineTourUITests {
    private var window: XCUIElement { app.windows.firstMatch }
    private var surface: XCUIElement {
        let sheet = window.sheets.firstMatch
        return sheet.exists ? sheet : window
    }

    private func macPoint(_ target: XCUIElement, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        target.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    @discardableResult
    private func macClick(_ name: String, in target: XCUIElement? = nil, text: Bool = false) -> Bool {
        let root = target ?? surface
        let matches = root.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR title == %@ OR identifier == %@ OR label BEGINSWITH %@ OR title BEGINSWITH %@",
                        name, name, name, name + ",", name + ","))
        for item in matches.allElementsBoundByIndex where item.isEnabled {
            guard [.button, .radioButton, .popUpButton, .menuButton, .checkBox, .menuItem, .disclosureTriangle].contains(item.elementType)
                    || (text && item.elementType == .staticText) else { continue }
            item.click()
            return true
        }
        if text {
            let caption = root.staticTexts.matching(NSPredicate(format: "value == %@ OR value BEGINSWITH %@", name, name + ",")).firstMatch
            if caption.exists {
                caption.click()
                return true
            }
        }
        print("Could not select \(name)")
        return false
    }

    private func macScroll(_ target: XCUIElement, _ amount: CGFloat, x: CGFloat = 0.78) {
        macPoint(target, x, 0.57).scroll(byDeltaX: 0, deltaY: amount)
        usleep(220_000)
    }

    private func macAttach(_ snap: XCUIScreenshot, _ name: String) {
        shotCount += 1
        let attachment = XCTAttachment(screenshot: snap)
        attachment.name = String(format: "%03d-%@", shotCount, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func macShot(_ name: String, target: XCUIElement? = nil) {
        // Without system screen recording, nothing else connects the runner to the window server and screenshots crash.
        _ = NSApplication.shared
        usleep(280_000)
        macAttach((target ?? surface).screenshot(), name)
    }

    private func macPixels(_ snap: XCUIScreenshot) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 160 * 112)
        var rect = CGRect(origin: .zero, size: snap.image.size)
        guard let image = snap.image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return pixels }
        pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 160, height: 112, bitsPerComponent: 8,
                bytesPerRow: 160, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 160, height: 112))
        }
        return pixels
    }

    private func macPages(_ name: String, target: XCUIElement? = nil, x: CGFloat = 0.78) {
        let root = target ?? surface
        if name.hasPrefix("settings-") || name.contains("all-sections") || name.hasPrefix("onboarding-") {
            macScroll(root, 8000, x: x)
        }
        var pageCount = 0
        var previous = [UInt8]()
        for page in 1...24 {
            usleep(260_000)
            let snap = root.screenshot()
            let current = macPixels(snap)
            if !previous.isEmpty, zip(previous, current).filter({ abs(Int($0) - Int($1)) > 10 }).count < 19 { break }
            macAttach(snap, String(format: "%@-p%02d", name, page))
            previous = current
            pageCount = page
            macScroll(root, -max(240, root.frame.height * 0.55), x: x)
        }
        if pageCount > 1 { macScroll(root, 10000, x: x) }
    }

    private func macDismiss() {
        if !macClick("Cancel") && !macClick("Done") && !macClick("Close") {
            app.typeKey(.escape, modifierFlags: [])
        }
        if app.dialogs.buttons["Discard"].firstMatch.exists { app.dialogs.buttons["Discard"].firstMatch.click() }
    }

    private func macSidebarRow(_ name: String) -> Bool {
        let row = window.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", name)).firstMatch
        guard row.exists, row.isEnabled else { return false }
        row.click()
        return true
    }

    /// Opens an old section name in the new sidebar: Insights tabs, Pipeline filters and the Toolkit group.
    private func macSection(_ name: String) -> Bool {
        let insights = ["Dashboard": "Overview", "Weekly Digest": "Weekly review"]
        let filters = ["All Applications", "Saved", "Applied", "Interviewing", "Offered", "Rejected", "Archived"]
        if let segment = insights[name] {
            return macSidebarRow("Insights") && macClick("segment-\(segment)")
        }
        if filters.contains(name) {
            return macSidebarRow("Pipeline") && macClick("filter-\(name)")
        }
        switch name {
        case "Upcoming": return macSidebarRow("Today")
        case "New Contact": return macSidebarRow("Contacts") && macClick("New contact")
        case "Integrations": return false
        default: return macSidebarRow(name)
        }
    }

    /// An application row, which reads as one element.
    private func macRow(_ text: String) -> XCUIElement {
        window.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func macShowAllSections() -> Bool {
        let more = window.descendants(matching: .any).matching(identifier: "more-actions").firstMatch
        guard more.exists else { return false }
        more.click()
        return macMenuItem("Show all sections")
    }

    /// Menu items belong to the app, not the window, and appear a moment after the click.
    private func macMenuItem(_ name: String) -> Bool {
        let item = app.menuItems[name].firstMatch
        guard item.waitForExistence(timeout: 2) else {
            // Some menus open without showing their items to the test, so pick by typing the name.
            app.typeText(name)
            app.typeKey(.return, modifierFlags: [])
            if window.sheets.firstMatch.waitForExistence(timeout: 2) { return true }
            app.typeKey(.escape, modifierFlags: [])
            return false
        }
        item.click()
        return true
    }

    private func macOpenRow(_ text: String) -> Bool {
        let row = macRow(text)
        guard row.exists else { return false }
        row.click()
        return true
    }

    private func macDetail() {
        let row = macRow("Northwind")
        guard row.exists else { return }
        row.click()
        for tab in ["Overview", "Activity", "Match", "People", "Docs"] where macClick("segment-\(tab)") {
            macPages("application-tab-" + tab.lowercased(), x: 0.85)
        }
        _ = macClick("segment-Overview")
        if macShowAllSections() {
            macPages("application-all-sections", x: 0.85)
        }
        if macClick("edit-application") {
            macPages("application-edit")
            macDismiss()
        }
    }

    private func macResize(to width: CGFloat) {
        let corner = macPoint(window, 0, 0).withOffset(CGVector(dx: window.frame.width - 2, dy: window.frame.height - 2))
        corner.click(forDuration: 0.15, thenDragTo: corner.withOffset(CGVector(dx: width - window.frame.width, dy: 0)))
    }

    private func macApplications() {
        guard macSection("All Applications") else { return }
        macShot("applications-two-columns")
        let corner = macPoint(window, 0, 0).withOffset(CGVector(dx: window.frame.width - 2, dy: window.frame.height - 2))
        let delta = max(-270, 880 - window.frame.width)
        corner.click(forDuration: 0.15, thenDragTo: corner.withOffset(CGVector(dx: delta, dy: -140)))
        macShot("applications-narrow")
        let left = macPoint(window, 0, 0.5).withOffset(CGVector(dx: 1, dy: 0))
        left.click(forDuration: 0.12, thenDragTo: left.withOffset(CGVector(dx: -min(350, max(0, window.frame.minX - 6)), dy: 0)))
        let right = macPoint(window, 1, 0.5).withOffset(CGVector(dx: -1, dy: 0))
        let screenRight = NSScreen.main?.frame.maxX ?? window.frame.maxX
        right.click(forDuration: 0.12, thenDragTo: right.withOffset(CGVector(dx: max(0, screenRight - window.frame.maxX - 6), dy: 0)))
        macShot("applications-wide")
        if macClick("segment-Board") {
            macPages("kanban")
            macPoint(window, 0.76, 0.70).scroll(byDeltaX: -1500, deltaY: 0)
            macShot("kanban-right")
            _ = macClick("segment-List")
        }
        let field = window.textFields.matching(NSPredicate(format: "placeholderValue == 'Search'")).firstMatch
        if field.exists {
            field.click()
            field.typeText("Northwind")
            usleep(600_000)
            macShot("search-matching")
            field.typeText("zzz")
            usleep(600_000)
            macShot("search-empty")
            field.typeKey("a", modifierFlags: .command)
            field.typeKey(.delete, modifierFlags: [])
            usleep(500_000)
        }
        if macSection("New Application") {
            macPages("add-application")
            if macClick("more-fields") { macPages("add-application-details") }
            macDismiss()
        }
        macDetail()
    }

    private func macContacts() {
        guard macSection("New Contact") else { return }
        macPages("contact-editor-new")
        let field = surface.textFields.matching(NSPredicate(format: "placeholderValue == 'Their name'")).firstMatch
        guard field.exists else { macDismiss(); return }
        field.click()
        field.typeText("Jamie Rivera")
        guard macClick("Save contact") else { macDismiss(); return }
        macShot("contacts-populated")
        if macClick("Jamie Rivera", text: true) {
            macPages("contact-detail", x: 0.86)
            if macClick("Edit") || macClick("pencil") {
                macPages("contact-editor-edit")
                macDismiss()
            }
        }
    }

    private func macPrep() {
        for (term, name) in [("Senior Backend Engineer", "prep-plan"), ("Platform Engineer", "prep-review")] {
            let plan = surface.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR title CONTAINS[c] %@", term, term)).firstMatch
            if plan.exists {
                plan.click()
                macPages(name)
                _ = macClick("All prep plans")
            }
        }
        if macClick("New prep plan") {
            macPages("new-prep-plan")
            for source in ["Application", "Paste text"] where macClick(source) {
                macPages("new-prep-" + source.lowercased().replacingOccurrences(of: " ", with: "-"))
            }
            macDismiss()
        }
    }

    func testMacTour() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme])
        guard window.waitForExistence(timeout: 12) else { XCTFail("Missing sample app window"); return }
        for name in ["Today", "Dashboard", "Weekly Digest", "Discover", "All Applications", "Saved",
                     "Applied", "Interviewing", "Offered", "Rejected", "Archived", "Contacts", "Resume", "Prep"] {
            guard macSection(name) else { continue }
            macPages(name.lowercased().replacingOccurrences(of: " ", with: "-"))
            switch name {
            case "Discover":
                if macClick("Watchlist") { macPages("discover-watchlist"); macDismiss() }
            case "Dashboard":
                if macClick("cycles-goals") { macPages("dashboard-cycles"); macDismiss() }
            case "Contacts": macContacts()
            case "Resume":
                if macClick("Preview") { macPages("resume-preview") }
                if macClick("resume-more"), macMenuItem("History") { macPages("resume-history"); macDismiss() }
            case "Prep": macPrep()
            default: break
            }
        }
        macApplications()
    }

    /// A third column in a narrow window turns the sidebar into icons; it is never left half-squeezed.
    func testMacSidebarWidth() throws {
        try macLaunchSample()
        let row = surface.buttons.matching(NSPredicate(format: "label == 'Contacts'")).firstMatch
        func check(_ when: String) {
            sleep(1)
            macShot("sidebar-" + when)
            let width = row.frame.width
            XCTAssertTrue(width > 150 || width < 60, "\(when): \(width)pt wide")
        }
        guard macSection("Contacts") else { XCTFail("no Contacts section"); return }
        for size in [1070.0, 1300.0] {
            macResize(to: size)
            check("\(Int(size))-two")
        }
        macResize(to: 1070)
        XCTAssertTrue(macSection("All Applications"))
        XCTAssertTrue(macOpenRow("Northwind"))
        check("1070-three")
        macResize(to: 1300)
        check("1300-three")
        app.terminate()
    }

    /// The Pipeline table: column sorts, both menus, keys and clicks that close them, and narrower windows.
    func testMacPipelineTable() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Dark"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-uiTestQuietDay"])
        guard window.waitForExistence(timeout: 10), macSection("All Applications"), macRow("Acme").waitForExistence(timeout: 5) else {
            XCTFail("no Pipeline list"); return
        }
        func isAbove(_ first: String, _ second: String) -> Bool { macRow(first).frame.minY < macRow(second).frame.minY }
        func item(_ name: String) -> XCUIElement { window.buttons["menu-\(name)"].firstMatch }
        macResize(to: 1190)
        XCTAssertTrue(isAbove("Acme", "Initech") && isAbove("Initech", "Fabrikam") && isAbove("Fabrikam", "Globex"), "not best match first")
        macShot("table")
        XCTAssertTrue(macClick("column-Company"))
        usleep(500_000)
        XCTAssertTrue(isAbove("Fabrikam", "Initech"), "not sorted by company")
        XCTAssertTrue(macClick("column-Company"))
        usleep(500_000)
        XCTAssertTrue(isAbove("Umbrella", "Acme"), "a second click did not turn the order around")
        macShot("table-company-reversed")
        XCTAssertTrue(macClick("column-Match"))

        XCTAssertTrue(macClick("Group") && item("Match").waitForExistence(timeout: 2))
        item("Stage").hover()
        macShot("table-group-menu")
        item("Match").click()
        XCTAssertTrue(macRow("Strong match").waitForExistence(timeout: 2), "no match headings")
        macShot("table-by-match")
        XCTAssertTrue(macClick("Group") && item("Stage").waitForExistence(timeout: 2))
        item("Stage").click()
        XCTAssertTrue(macClick("Score") && item("80 and above").waitForExistence(timeout: 2))
        item("80 and above").hover()
        macShot("table-by-stage-score-menu")
        item("80 and above").click()
        usleep(500_000)
        XCTAssertFalse(macRow("Globex").exists, "the score filter kept an unscored job")
        macShot("table-80-and-above")
        XCTAssertTrue(macClick("Clear score"))
        XCTAssertTrue(macRow("Globex").waitForExistence(timeout: 2))
        XCTAssertTrue(macClick("Stages in All") && item("Archived").waitForExistence(timeout: 2))
        macShot("table-stages-menu")

        // Escape closes the menu before the application; arrows and Return choose; a click elsewhere closes it.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(item("Archived").waitForNonExistence(timeout: 2))
        XCTAssertTrue(macOpenRow("Acme") && window.buttons["segment-Overview"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertLessThan(window.frame.width, 1260, "opening an application widened the window")
        macShot("table-beside-application")
        XCTAssertTrue(macClick("Score") && item("Any score").waitForExistence(timeout: 2))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(item("Any score").waitForNonExistence(timeout: 2))
        XCTAssertTrue(window.buttons["segment-Overview"].firstMatch.exists, "Escape closed the application behind the menu")
        XCTAssertTrue(macClick("Group") && item("None").waitForExistence(timeout: 2))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(item("None").waitForNonExistence(timeout: 2), "Return did not choose")
        XCTAssertEqual(window.buttons["Group"].firstMatch.value as? String, "", "Down and Return did not choose None")
        XCTAssertTrue(macClick("Score") && item("Any score").waitForExistence(timeout: 2))
        window.buttons["segment-Match"].firstMatch.click()
        XCTAssertTrue(item("Any score").waitForNonExistence(timeout: 2), "a click in the application left the menu open")
        macResize(to: 1000)
        sleep(1)
        macShot("table-narrow")
        if macClick("More stages") { macShot("table-more-stages") }
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(macClick("segment-Board"))
        XCTAssertTrue(macClick("Score") && item("Any score").waitForExistence(timeout: 2))
        macShot("board-score-menu")
        app.terminate()
    }

    /// Today with nothing due: "Not now" brings the next job, a search keeps the cursor, adding a job ends the quiet page.
    func testMacTodayQuietDay() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Dark"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-uiTestQuietDay"])
        guard window.waitForExistence(timeout: 10), window.buttons["Not now: Acme"].firstMatch.waitForExistence(timeout: 5) else {
            XCTFail("no suggestions on a quiet day"); return
        }
        sleep(1)
        macShot("today-quiet")
        window.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Acme'")).firstMatch.click()
        XCTAssertTrue(window.buttons["segment-Overview"].firstMatch.waitForExistence(timeout: 4), "a suggestion did not open its application")
        sleep(1)
        macShot("today-quiet-beside-application")
        XCTAssertTrue(macSidebarRow("Discover") && macSidebarRow("Today"))
        window.buttons["Not now: Acme"].firstMatch.click()
        XCTAssertTrue(window.buttons["Not now: Fabrikam"].firstMatch.waitForExistence(timeout: 3), "the next match did not appear")
        XCTAssertFalse(window.buttons["Not now: Acme"].firstMatch.exists)
        macShot("today-quiet-not-now")
        let field = window.textFields.firstMatch
        field.click()
        field.typeText("Northwind")
        XCTAssertEqual(field.value as? String, "Northwind", "typing lost the search field")
        macShot("today-quiet-search")
        field.typeKey("a", modifierFlags: .command)
        field.typeKey(.delete, modifierFlags: [])
        window.buttons["Add to today"].firstMatch.click()
        XCTAssertTrue(window.staticTexts["Do now"].firstMatch.waitForExistence(timeout: 3), "the job was not added to today")
        macShot("today-after-adding")
        app.terminate()
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-uiTestNoApplications"])
        XCTAssertTrue(window.buttons["Add a job"].firstMatch.waitForExistence(timeout: 10))
        macShot("today-no-applications")
        app.terminate()
    }

    /// The Mac first run, adding a job, then the sections with the new icons.
    func testMacFirstRun() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: ["-hasCompletedOnboarding", "NO", "-appearanceMode", theme])
        guard window.waitForExistence(timeout: 10), surface.buttons["Skip Tour"].firstMatch.waitForExistence(timeout: 5) else {
            XCTFail("intro did not appear")
            return
        }
        sleep(5)
        macShot("first-run-opening")
        XCTAssertTrue(macClick("Get started"))
        sleep(2)
        macShot("first-run-browser")
        XCTAssertTrue(macClick("first-run-next"))
        sleep(1)
        for (field, value) in [("company", "Tailwind Test"), ("role", "Staff Engineer"), ("location", "Remote")] {
            let box = surface.textFields["first-run-\(field)"].firstMatch
            box.click()
            box.typeText(value)
        }
        macShot("first-run-add")
        XCTAssertTrue(macClick("first-run-add"))
        sleep(3)
        macShot("first-run-in")
        XCTAssertTrue(macClick("first-run-finish"))
        sleep(1)
        macShot("first-run-today")
        if macClick("Discover") { sleep(1); macShot("first-run-discover") }
        app.terminate()
    }
}
#endif
#if os(macOS)
extension PipelineTourUITests {
    private func macLaunchSample() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme])
        XCTAssertTrue(window.waitForExistence(timeout: 10))
    }

    private func macFill(_ placeholder: String, _ value: String, at x: CGFloat, _ y: CGFloat) -> Bool {
        let field = surface.textFields.matching(NSPredicate(format: "identifier == %@ OR placeholderValue == %@", placeholder, placeholder)).firstMatch
        if field.exists {
            field.click()
            field.typeText(value)
        } else {
            let form = window.sheets.firstMatch
            guard form.exists, form.buttons["Add to pipeline"].exists else { return false }
            macPoint(form, x, y).click()
            app.typeText(value)
        }
        return true
    }

    private func macCardStatus(_ company: String, _ status: String) -> Bool {
        let card = macRow(company)
        guard card.exists else { return false }
        card.rightClick()
        let menu = app.menuItems["Change status"].firstMatch
        guard menu.exists else { app.typeKey(.escape, modifierFlags: []); return false }
        menu.hover()
        let item = app.menuItems[status].firstMatch
        guard item.waitForExistence(timeout: 1) else { app.typeKey(.escape, modifierFlags: []); return false }
        item.click()
        return true
    }

    /// File > New Application (⌘N): off while the tour shows or a sheet is up, on otherwise.
    func testMacNewApplicationCommand() throws {
        try launch(extraArguments: ["-hasCompletedOnboarding", "NO"])
        guard window.waitForExistence(timeout: 10) else { XCTFail("Missing sample app window"); return }
        let item = app.menuBars.menuItems["New Application"]
        XCTAssertTrue(surface.buttons["Skip Tour"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(item.exists, "New Application replaces New Window")
        XCTAssertFalse(app.menuBars.menuItems["New Window"].exists, "New Window is gone")
        XCTAssertFalse(item.isEnabled, "disabled while the tour shows")
        surface.buttons["Skip Tour"].firstMatch.click()
        sleep(1)
        XCTAssertTrue(item.isEnabled, "enabled once the tour is gone")
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(window.sheets.firstMatch.waitForExistence(timeout: 4), "⌘N opens the new-application sheet")
        macShot("new-application-from-command")
        XCTAssertFalse(item.isEnabled, "disabled while the sheet is up")
        app.terminate()
    }

    func testMacOffers() throws {
        try macLaunchSample()
        guard macSection("All Applications"), macCardStatus("Northwind", "Offered"), macCardStatus("Contoso", "Offered") else { return }
        macShot("two-sample-offers")
        if macSection("Compare Offers") {
            macPages("compare-offers")
            if macClick("Add factor") { macShot("offer-custom-factor"); macDismiss() }
        }
        app.terminate()
    }

    func testMacInterviewTimeline() throws {
        try macLaunchSample()
        guard macSection("All Applications"), macCardStatus("Northwind", "Interviewing"), macOpenRow("Northwind") else { return }
        macPages("interviewing-detail", x: 0.87)
        if macShowAllSections() { macPages("interviewing-all-sections", x: 0.87) }
        for kind in ["Note", "Email", "Call", "Text", "Interview"] {
            guard macClick("log-activity") else { break }
            _ = macClick(kind)
            macPages("activity-" + kind.lowercased())
            if kind == "Interview", macClick("Save activity") {
                macShot("interview-logged")
            } else { macDismiss() }
        }
        for item in ["Interview prep", "Interview learnings", "Debrief latest", "Follow up", "Cover letter"] {
            guard macClick("AI tools") else { break }
            guard macMenuItem(item) else { continue }
            macPages("tool-" + item.lowercased().replacingOccurrences(of: " ", with: "-"))
            macDismiss()
        }
        app.terminate()
    }

    func testMacRelatedSheets() throws {
        try macLaunchSample()
        if macSection("Integrations") {
            let linked = window.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'LinkedIn'")).firstMatch
            if linked.exists { linked.click(); macPages("integrations-linkedin") }
        }
        if macSection("Weekly Digest"), macClick("Generate now") { macPages("weekly-digest-generated") }
        if macSection("Resume"), macClick("resume-more"), macMenuItem("Add a skill") { macPages("resume-add-skill"); macDismiss() }
        if macSection("All Applications"), macOpenRow("Northwind") {
            if macShowAllSections() { macPages("application-all-sections", x: 0.87) }
            for (labels, name, tab) in [(["Open prep plan"], "linked-prep", "Match"), (["Manage"], "manage-contacts", "People"),
                                        (["History"], "document-history", "Docs"), (["Tailor Resume"], "tailor-resume", "Docs"),
                                        (["Research"], "company-research", "People"), (["Add notes", "Edit"], "application-notes", "Docs")] {
                _ = macClick("segment-\(tab)")
                guard let label = labels.first(where: { macClick($0) }) else { continue }
                if label == "Tailor Resume" {
                    let tailor = app.windows["Tailor resume"].firstMatch
                    if tailor.waitForExistence(timeout: 2) {
                        macPages(name, target: tailor)
                        tailor.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
                        usleep(250_000)
                    }
                    continue
                }
                if window.sheets.firstMatch.waitForExistence(timeout: 2) {
                    macPages(name)
                    if label == "Research" {
                        for tab in ["Overview", "Salary"] where macClick(tab) { macPages("company-" + tab.lowercased()) }
                    }
                    macDismiss()
                } else if name == "application-notes" {
                    macShot(name)
                }
            }
            _ = macClick("segment-Docs")
            for kind in ["link", "note"] where macClick("add-" + kind) {
                if window.sheets.firstMatch.waitForExistence(timeout: 2) {
                    macPages("document-" + kind)
                    macDismiss()
                }
            }
            _ = macClick("segment-Overview")
            if macClick("Add task") { macPages("new-task"); macDismiss() }
        }
        app.terminate()
    }

    /// The date picker popover: a day and time from an activity, typing, and a day from a task.
    func testMacDatePicker() throws {
        try macLaunchSample()
        guard macSection("All Applications"), macOpenRow("Northwind") else { return }
        let popover = app.popovers.firstMatch
        if macClick("log-activity") {
            _ = macClick("Interview")
            macShot("date-field-when")
            if macClick("date-field-When"), popover.waitForExistence(timeout: 3) {
                macShot("date-popover-when", target: popover)
                macShot("date-popover-when-in-sheet")
                app.typeText("next fri 3pm")
                macShot("date-popover-when-typing", target: popover)
                app.typeKey(.return, modifierFlags: [])
                macShot("date-popover-when-typed", target: popover)
                _ = macClick("Done", in: popover)
            }
            macShot("date-field-when-set")
            macDismiss()
        }
        _ = macClick("segment-Overview")
        if macClick("Add task") {
            macShot("date-field-due-empty")
            if macClick("date-field-Due date"), popover.waitForExistence(timeout: 3) {
                macShot("date-popover-due", target: popover)
                app.typeText("30 dec")
                macShot("date-popover-due-typing", target: popover)
                app.typeKey(.return, modifierFlags: [])
            }
            macShot("date-field-due-set")
            macDismiss()
        }
        if macSection("New Application"), macClick("more-fields") {
            let followUp = surface.buttons["date-field-Next follow-up"].firstMatch
            for _ in 0..<8 where !(followUp.exists && followUp.isHittable) { macScroll(surface, -500, x: 0.5) }
            if followUp.exists, followUp.isHittable {
                macShot("date-field-follow-up-empty")
                followUp.click()
                if popover.waitForExistence(timeout: 3) {
                    macShot("date-popover-follow-up", target: popover)
                    _ = macClick("date-preset-In a week", in: popover)
                }
                macShot("date-field-follow-up-set")
            } else {
                macShot("missing-date-field-follow-up")
            }
            macDismiss()
        }
        app.terminate()

        // Read-only: the time rows only show while notifications are on, and nothing here changes a setting.
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-notificationsEnabled", "YES"])
        guard window.waitForExistence(timeout: 10), macSection("Settings") else { return }
        let settings = app.windows.containing(.button, identifier: "settings-aiProvider").firstMatch
        if settings.waitForExistence(timeout: 5), settings.buttons["settings-notifications"].firstMatch.exists {
            settings.buttons["settings-notifications"].firstMatch.click()
            usleep(400_000)
            macShot("time-field-settings", target: settings)
            if macClick("time-field-Digest time", in: settings) || macClick("time-field-Morning reminder", in: settings),
               popover.waitForExistence(timeout: 3) {
                macShot("time-popover", target: popover)
                app.typeKey(.escape, modifierFlags: [])
            }
        }
        app.terminate()
    }

    func testMacSettingsPanes() throws {
        try macLaunchSample()
        // The sidebar row and Command-comma open the same Settings window.
        guard macSection("Settings") else { XCTFail("Missing Settings row"); return }
        let settings = app.windows.containing(.button, identifier: "settings-aiProvider").firstMatch
        guard settings.waitForExistence(timeout: 5) else { XCTFail("Missing Settings window"); return }
        for pane in ["aiProvider", "searchProfile", "notifications", "integrations", "appearance", "privacy", "about"] {
            let row = settings.buttons["settings-\(pane)"].firstMatch
            guard row.exists else { continue }
            row.click()
            usleep(400_000)
            macPages("settings-" + pane, target: settings)
            if pane == "aiProvider", settings.buttons["ai-spend"].firstMatch.exists {
                settings.buttons["ai-spend"].firstMatch.click()
                usleep(400_000)
                macPages("settings-ai-spend", target: settings)
            }
            if pane == "privacy" {
                let policy = settings.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Privacy policy'")).firstMatch
                if policy.exists {
                    policy.click()
                    let sheet = settings.sheets.firstMatch
                    if sheet.waitForExistence(timeout: 3) { macPages("privacy-policy", target: sheet); _ = macClick("Done", in: sheet) }
                }
            }
        }
        settings.typeKey("w", modifierFlags: .command)
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.windows.containing(.button, identifier: "settings-aiProvider").firstMatch.waitForExistence(timeout: 5))
        app.terminate()
    }
}
#endif

#if os(macOS)
extension PipelineTourUITests {
    func testMacAdditionalStates() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try macLaunchSample()
        guard macSection("All Applications") else { return }
        if theme == "Light", macClick("Column View") {
            macPoint(window, 0.77, 0.69).scroll(byDeltaX: -1500, deltaY: 0)
            macShot("kanban-right")
            _ = macClick("Grid View")
        }
        guard macOpenRow("Northwind") else { return }
        macPoint(window, 0.88, 0.67).scroll(byDeltaX: 0, deltaY: -12000)
        _ = macClick("Show all sections")
        macPoint(window, 0.88, 0.67).scroll(byDeltaX: 0, deltaY: -12000)
        if macClick("Research"), window.sheets.firstMatch.waitForExistence(timeout: 2) {
            macPages("company-research")
            for name in ["Overview", "Salary"] where macClick(name) {
                macPages("company-" + name.lowercased())
            }
            if macClick("Add snapshot") { macPages("company-salary-snapshot"); macDismiss() }
            macDismiss()
        }
        macPoint(window, 0.88, 0.67).scroll(byDeltaX: 0, deltaY: -12000)
        if macClick("Add notes"), window.sheets.firstMatch.waitForExistence(timeout: 2) {
            macPages("application-notes")
            macDismiss()
        }
        if theme == "Light" {
            macPoint(window, 0.88, 0.67).scroll(byDeltaX: 0, deltaY: 12000)
            for _ in 0..<9 {
                if window.buttons["Tailor Resume"].exists { break }
                macPoint(window, 0.88, 0.67).scroll(byDeltaX: 0, deltaY: -420)
            }
            if macClick("Tailor Resume") {
                let tailor = app.windows["Tailor resume"].firstMatch
                if tailor.waitForExistence(timeout: 3) {
                    macPages("tailor-resume", target: tailor)
                    tailor.buttons[XCUIIdentifierCloseWindow].firstMatch.click()
                }
            }
            for kind in ["Link", "Note"] {
                let menu = window.menuButtons["Add"].firstMatch
                guard menu.exists else { break }
                menu.click()
                let choice = app.menuItems[kind].firstMatch
                guard choice.exists else { app.typeKey(.escape, modifierFlags: []); break }
                choice.click()
                if window.sheets.firstMatch.waitForExistence(timeout: 2) {
                    macPages("document-" + kind.lowercased())
                    macDismiss()
                }
            }
        }
        macPoint(window, 0.88, 0.67).scroll(byDeltaX: 0, deltaY: -12000)
        for _ in 0..<8 {
            if macClick("Add task") {
                macPages("new-task")
                macDismiss()
                break
            }
            macPoint(window, 0.88, 0.67).scroll(byDeltaX: 0, deltaY: 300)
        }
        if macSection("Saved"), macCardStatus("Northwind", "Rejected"), window.sheets.firstMatch.waitForExistence(timeout: 2) {
            macPages("rejection-log")
        }
        app.terminate()
    }

    func testMacQuestionBank() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme])
        guard macSection("All Applications"), macOpenRow("Northwind"), macClick("log-activity") else { return }
        _ = macClick("Interview")
        guard macClick("Save activity"), macClick("AI tools"), macMenuItem("Interview learnings") else { return }
        if macClick("segment-Question bank") { macPages("interview-question-bank") }
        app.terminate()
    }
}
#endif

#if os(macOS)
extension PipelineTourUITests {
    func testMacRejectionLog() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme])
        guard macSection("All Applications") else { return }
        guard macCardStatus("Northwind", "Rejected"), window.sheets.firstMatch.waitForExistence(timeout: 4) else { return }
        macPages("rejection-log")
        app.terminate()
    }
}
#endif

#if os(macOS)
extension PipelineTourUITests {
    private func macElement(_ identifier: String) -> XCUIElement {
        window.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The review sheet on Mac: the waiting list, one import, a picked match, the result, mistakes, Paste Import,
    /// and Escape over an open application.
    func testMacImportReview() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-uiTestPendingImports"])
        guard window.waitForExistence(timeout: 12) else { XCTFail("Missing sample app window"); return }
        guard macElement("import-entry-0").waitForExistence(timeout: 12) else {
            macShot("missing-import-waiting-list", target: window)
            XCTFail("the waiting list didn't open by itself")
            return
        }
        macShot("import-waiting-list", target: window)
        macElement("import-entry-0").click()
        if macElement("import-apply").waitForExistence(timeout: 6) {
            macPages("import-review", target: window)
            let pick = macElement("import-pick-5")
            if pick.exists {
                pick.click()
                macShot("import-match-menu", target: window)
                if macMenuItem("Fabrikam · Backend Engineer") { macShot("import-review-matched", target: window) }
            }
            macElement("import-apply").click()
            if macElement("import-done").waitForExistence(timeout: 8) {
                macPages("import-result", target: window)
                macElement("import-done").click()
            }
        }
        if macElement("import-entry-0").waitForExistence(timeout: 4) {
            macElement("import-entry-0").click()
            sleep(1)
            macPages("import-problems", target: window)
            if macElement("import-close").exists { macElement("import-close").click() }
        }
        sleep(1)
        macShot("import-waiting-list-after", target: window)
        if macElement("import-list-done").exists { macElement("import-list-done").click() }

        // Paste Import over an open application, then Escape should close only the review.
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }
        pasteboard.clearContents()
        pasteboard.setString("""
        ```json
        {"pipelineImport": 1, "source": {"kind": "email", "ref": "mac-tour-paste"}, "items": [
          {"type": "task", "match": {"company": "Northwind"}, "title": "Send references"}]}
        ```
        """, forType: .string)
        sleep(1)
        guard macSection("All Applications"), macOpenRow("Northwind") else { return }
        sleep(1)
        macShot("application-before-paste", target: window)
        app.typeKey("v", modifierFlags: [.command, .shift])
        guard macElement("import-apply").waitForExistence(timeout: 6) else {
            macShot("paste-import-missing", target: window)
            XCTFail("Paste Import didn't open the review")
            return
        }
        macShot("import-pasted-over-application", target: window)
        app.typeKey(.escape, modifierFlags: [])
        sleep(1)
        macShot("after-escape", target: window)
        XCTAssertFalse(macElement("import-apply").exists, "Escape closes the review")
        XCTAssertTrue(macElement("segment-Overview").exists, "the application stays open behind it")
        app.terminate()
    }

    /// Settings › Claude with the connector off, then on (set by launch argument, so nothing is saved).
    /// AI providers on the Mac: jobs and keys, a changed job, the add sheet, then the pane without a key.
    func testMacAIProviders() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Dark"
        func openPane(_ arguments: [String]) throws -> XCUIElement? {
            try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme] + arguments)
            guard window.waitForExistence(timeout: 12), macSection("Settings") else { XCTFail("Missing Settings row"); return nil }
            let settings = app.windows.containing(.button, identifier: "settings-aiProvider").firstMatch
            guard settings.waitForExistence(timeout: 5) else { XCTFail("Missing Settings window"); return nil }
            settings.buttons["settings-aiProvider"].firstMatch.click()
            sleep(1)
            return settings
        }
        guard let settings = try openPane(["-uiTestAIKeys", "-uiTestCannedAI"]) else { return }
        macShot("ai-providers", target: settings)
        let writing = settings.descendants(matching: .any)["ai-slot-Writing"].firstMatch
        XCTAssertTrue(writing.waitForExistence(timeout: 3))
        writing.click()
        sleep(1)
        macShot("ai-model-menu", target: settings)
        // Only once: a second Escape is the window's Done.
        app.typeKey(.escape, modifierFlags: [])
        settings.buttons["ai-add-provider"].firstMatch.click()
        XCTAssertTrue(settings.sheets.firstMatch.waitForExistence(timeout: 3))
        settings.sheets.firstMatch.buttons["segment-Custom"].firstMatch.click()
        sleep(1)
        macShot("ai-add-custom", target: settings)
        app.terminate()

        guard let empty = try openPane(["-uiTestCannedAI", "-uiTestNoAIKey"]) else { return }
        macShot("ai-no-keys", target: empty)
        empty.buttons["ai-provider-openai"].firstMatch.click()
        let sheet = empty.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 3))
        let key = sheet.descendants(matching: .any)["ai-key"].firstMatch
        key.click()
        key.typeText("canned-key")
        XCTAssertTrue(sheet.staticTexts.matching(NSPredicate(format: "value CONTAINS 'It offers 2 models' OR label CONTAINS 'It offers 2 models'")).firstMatch.waitForExistence(timeout: 8))
        macShot("ai-add-works", target: empty)
        sheet.buttons["Add"].firstMatch.click()
        XCTAssertTrue(empty.buttons["ai-add-provider"].firstMatch.waitForExistence(timeout: 4), "the key was not added")
        macShot("ai-first-key-added", target: empty)
        app.terminate()
    }

    func testMacClaudeSettings() throws {
        let theme = ProcessInfo.processInfo.environment["PIPELINE_TOUR_THEME"] ?? "Light"
        for enabled in ["NO", "YES"] {
            try launch(extraArguments: ["-hasCompletedOnboarding", "YES", "-appearanceMode", theme, "-claudeConnectorEnabled", enabled])
            guard window.waitForExistence(timeout: 12), macSection("Settings") else { XCTFail("Missing Settings row"); return }
            let settings = app.windows.containing(.button, identifier: "settings-claude").firstMatch
            guard settings.waitForExistence(timeout: 5) else { XCTFail("Missing Settings window"); return }
            settings.buttons["settings-claude"].firstMatch.click()
            sleep(enabled == "YES" ? 2 : 1)
            macPages("settings-claude-connector-" + (enabled == "YES" ? "on" : "off"), target: settings)
            app.terminate()
        }
    }
}
#endif
