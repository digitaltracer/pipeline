# Phase 3 report: Pipeline and the application

This phase ran over two sessions, with a handover between them (`handover.md`). The report covers the whole phase.

## What changed

- **Pipeline lists** (both platforms):
  - Every application is a row with its stage rail, one state line and a match ring, or a "Score" chip / dash ring when unscored (`Views/Shell/PipelineRow.swift`).
  - Above the rows sit the flow bar (tap a stage to filter, tap again to clear) and the chips, with Archived and custom statuses as extra chips (`PipelineFilterBar.swift`). `PipelineFilter` replaces `SidebarFilter`.
  - iPhone: count line, large title, sort-and-filter button, flow bar, chips and an inset search field, all scrolling with the list. Empty states and setup guidance scroll too, which ends the old title overlap.
  - Mac: title, count, List/Board control, search and the Sort, Score and "Shown under All" menus as chips.
- **Sort and filter sheet** (iPhone, `PipelineSortFilter.swift`): sort, score chips, refreshing out-of-date scores, "Shown under All" (moved from Settings; at least one stays on; custom statuses; Show all), and "Show N applications". The All Applications settings pane is gone on both platforms.
- **Board** (Mac): columns and cards restyled per MacBoard; drag unchanged.
- **Application screen** (`JobDetailView.swift`, `ApplicationScreenParts.swift`):
  - The header holds the title block, the stage track, interview rounds under it, and the ink "Next" panel. Tapping the track lists every status, custom ones and Archived included.
  - Five tabs follow: Overview, Activity, Match, People and Docs. Every section keeps its existing show/hide rule per status, and "Show all sections" is in the more menu.
  - At the bottom, iPhone has the floating bar with Log activity, AI tools, edit and archive. Mac has a Log activity and AI tools bar.
- **Match, People and Docs, rebuilt to their boards in this session** (shared pieces in the new `Views/Detail/ApplicationTabParts.swift`):
  - **Job match.** Ring and four bars side by side, the summary, Matched chips, Gaps chips with a + that opens "add evidence", and "Open prep plan" (or "Build prep plan").
  - **Resume screening.** "N of 100" with a bar; a caption with scan date, resume source and scorer; the four scores in a two-column grid; one Findings list (critical, warnings, passes, with repeats removed); the three keyword chip groups; Generate fixes / Add keywords to skills; and a Recent scans row that expands the scan history.
  - **Market pay.** A seniority chip menu; the 25th, median and 75th percentile; a band showing the posted range and your target when both are in the benchmark's currency; label-value rows (comparison, basis, matched on, confidence, sources, your asks, ask vs offer); and notes. On offered applications it adds the suggested counter, citations as link rows, and write/rewrite script.
  - **Referrals.** A suggestion card (avatar, name, reason, email or an amber "No email on file", Ask for a referral / Link / Dismiss), then tracking cards with a Pending / Received / Declined segmented control.
  - **Company.** Avatar tile, name, rating dashes with "rated N of 5 · N applications", summary, a facts line (industry, size, headquarters, site, last researched), and Research / Edit / Open sources.
  - **Resume and files.** One card with a row per file, link, note and tailored resume, a black "Submitted" badge, and a "…" menu per row (Preview, Open, Mark as Submitted Resume, Edit, Delete; tailored resumes open History). Then the Add chips, then Tailor resume / History.
  - **Cover letter** caption, **Notes** with an Edit button and inline editor, **Job description** with Show more and the Denoise row, and **Open the original posting** as a link row. Hairlines separate the Docs and Match sections, as on the boards.
- **Also brought to the boards after looking at the tour.**
  - **Overview.** Task rows are check rows ("Due today · High priority", "…" menu for Open / Edit / Dismiss or Delete, confirmation kept), with a "Completed N" toggle and a quieter "Suggested tasks" block. The gap chips wrap as on the board, and interview rounds use 12pt.
  - **Activity.** Interview learnings is the board's three-row list (View learnings, Debrief the latest interview, Question bank), with the rejection caption under it.
  - **Log activity.** Stage is a chip menu and Contact a plain value with a caret.
  - **New application.** Field labels are 12pt captions in an 84pt column.
- **New application** (`AddApplicationView`, `AIParseFormView`, `NewApplicationParts.swift`): one form on both platforms. Paste one or more links and Read; read fields get a sparkle and placeholder bars show while reading; "Source, pay, dates and more" opens the full form. On Mac, Cancel now sits beside Add to pipeline (it was a second bar under the footer); Escape still cancels.
- **Log activity** (`ActivityEditorView`): kind tiles, When / Contact, the interview card (stage, duration stepper, five-step rating), an email card for Email, notes, and Save. Save logic is unchanged.
- **Command-N** on Mac opens New application; New Window is gone (your decision). It is disabled while the app is locked, during the tour, and while the add-application, add-contact or settings sheet is up.
- CHANGELOG redesign bullet extended (Match, People, Docs, Command-N); `plans/redesign.md` Status updated.

## A hang found and fixed

- **What it looked like.** With the seeded match score, two tour steps froze the app for over 30 seconds after the first scroll: the Match tab with all sections shown, and a rejected application's Overview. The main thread was in a continuous layout pass of the detail screen's `LazyVStack` and the bottom-bar inset; app code wasn't on the stack.
- **How I narrowed it down.** The hang went away without the seeded score. It stayed when I turned off the ring's draw-in animation, and it stayed with the gap chips wrapping instead of scrolling. It went away when the detail screen used a plain `VStack`.
- **Fix.** The detail screen now uses a plain `VStack`. Each tab holds only a handful of sections, so building them up front is cheap. The old screen used a lazy stack because it held every section at once.
- **Check owed.** Run the application screen on the physical iPhone once, because of its smaller main-thread stack.

## How I checked

- **Builds.** MacOS and the iOS simulator both build (`build-for-testing`), with no warnings from the changed files.
- **Tests.** `cd PipelineKit && swift test` passes all 331 tests.
- **Test seed.** The sample application now has a fresh match score, a screening scan, notes, a link and a note. Without them the Match and Docs tabs only showed empty states. Both scores carry the current hashes, so nothing rescores them. As a side effect the iPhone Pipeline row shows a ring, not the "Score" chip. The seed is debug-only and lives in the in-memory test store (`UITestSupport`).
- **iPhone tour, light, full run.** 18 of 20 passed; the two failures were the hang above. I looked at Pipeline, the sort-and-filter sheet, all five tabs, All sections, New application and Log activity next to PhonePipeline, PhoneFilter, PhoneDetail\*, PhoneAdd and PhoneLogActivity.
- **iPhone tour, dark, full run (after the hang fix).** 20 of 20 passed. I looked at the same screens; the ink, surfaces and stage colours read correctly.
- **Phase 3 tests again in light and dark after the last fixes** (application, all sections, related states, forms, form menus): 10 of 10 passed. A final light run of the two application tests passed with every step captured, including the linked prep plan, document history, company research and the interviewing timeline.
- **Mac tour and the Command-N test.** I ran them once this session, while the screen was unlocked. Both passed in about 3.5 minutes, and the run took over the screen.
  - It showed Today, Pipeline List and Board, the application panel on all five tabs, New application from ⌘N, and the edit sheet, all matching MacToday and MacPipeline.
  - The run came before this session's section rebuild, so the Mac panel then still had the old Match, People and Docs sections. The Mac build with the rebuilt sections compiles but hasn't been seen on screen. Say if you want a second Mac run for that.
  - On the Mac the tour scores the sample through the real AI provider, because the Mac app reads the real keychain. Each Mac run makes one live scoring call.
- **Tour fixes.**
  - `testCaptureFormMenus` now scrolls to "Source, pay, dates and more" before tapping it. It used to stop in 12 seconds; it now captures the menus.
  - `applicationTab` scrolls back to the tabs when they are off screen. Without that, two steps captured Overview while labelled Activity.
  - The application tests used eight downward swipes to get back to the top. Once the screen was at the top, they sometimes dismissed the application sheet, and the rest of the test silently did nothing (2 of 4 runs). They now scroll up only until the tabs are visible (`backToTabs()`).

## Differences from the boards, and why

- **Referral "Save as contact" / "Refresh contact"** is in a "…" menu on the suggestion card. The board shows three buttons; a fourth wouldn't fit at 390pt.
- **Resume screening** keeps lines the board doesn't show (the summary paragraph, the scorer version, the pass findings the scorer writes) so no information is lost.
- **Market pay** draws the band only when the posted pay and your target are in the benchmark's currency. Otherwise it shows the three percentiles alone.
- **Resume and files.** Tailored resumes show "Tailored for Company · date · N accepted, N rejected", and their menu opens History, where comparing and exporting already live. Tags show as a small line under a file.
- **Interview learnings rows** show the company count, pending debriefs and question count, because the app has no "latest interview name" to put there without a new query.
- **Reset and Cancel** in sheets get the system's iOS 26 glass capsule as toolbar buttons; the boards draw plain text. On iOS 17 and 18 they are plain.
- **"More details"** has no count ("6 more details" on the board).
- **The Smart / Manual task switch** stays as the system segmented picker in the Tasks header. The board has one list with "2 open", but the app keeps smart checklist items and your own tasks apart.
- From earlier in the phase, `StatsBarView` is no longer on the Mac list (counts are in the chips, response rate in Insights). The parsed-preview step of New application is gone, since reading now fills the form directly.

## Not done (as agreed)

- Tabs pinned while scrolling and the header collapsing on scroll (Phase 6).
- Sections without a board keep their structure with the new type and colour: rejection analysis and the rejection log, the follow-up drafter, cover letter editor, interview prep, company workspace, resume tailoring and history, the full edit form, and the Mac versions of the tabs (they share the iPhone sections at Mac density).

## For you to decide

- **The application opens as a sheet on iPhone**, as it always has. It sits on a card with grey behind the status bar, and a downward swipe at the top dismisses it. The board draws a full screen with a back button. The choices are:
  - Keep the sheet.
  - Make it a full-screen cover. That matches the board, with no swipe to dismiss.
  - Push it inside each tab's navigation stack. That matches the board and gets the edge swipe back, which is what I'd pick. This touches every place that opens an application (Today, Pipeline, contacts, notifications), so I'd do it as its own step. The presentation is in `ContentView` (`.sheet(item: $selectedApplication)`).
- A rejected application still shows the ink "Next" panel when it has a future interview logged. That's existing logic, and the board has no rejected state. Hide Next for rejected and archived applications?
- Should I run the Mac tour once more, to see the rebuilt Match, People and Docs sections and the new Cancel placement on Mac?

## Files

- New: `Pipeline/Views/Detail/ApplicationTabParts.swift` (registered in `project.pbxproj`, prefix `D640…`), this report.
- Changed this session:
  - Detail views: `JobMatchSection.swift`, `ATSCompatibilitySection.swift`, `JobDescriptionView.swift`, `JobDetailView.swift` (market pay, referrals, company, notes, posting, tasks, interview learnings, plain stack), `ApplicationScreenParts.swift` (wrapping gaps, round label size, optional link-row icon).
  - Other views: `ResumeWorkspaceView.swift` (`JobResumePanel` list), `PipelineFilterBar.swift` (`WrappingHStack` on both platforms), `NewApplicationParts.swift`, `AddApplicationView.swift`, `ActivityEditorView.swift`.
  - Tests and docs: `UITestSupport.swift` (seed), `PipelineTourUITests.swift`, `CHANGELOG.md`, `plans/redesign.md`.
- Earlier in the phase: see `handover.md` for the full list (lists, sheet, board, application screen, New application, Log activity, Command-N).

## Phase 3b (after review)

- **The application is pushed on iPhone, not shown as a sheet.**
  - It opens inside the tab you were in, with the round back button and the edge swipe back. The dock hides while it is open and returns when you go back. Tapping the current tab again also goes back.
  - Entry points:
    - Today, Pipeline, Discover and This week push in their own tab; Discover and This week no longer jump to Pipeline first.
    - Notifications and deep links switch to Pipeline, then push.
    - The contact sheet gained a way to open an application. It closes and pushes the application in the current tab; before, it had no way to open one on iPhone.
  - Hiding the system bar used to switch off the edge swipe, so a small `UINavigationController` delegate extension keeps it on whenever there is a screen to go back to.
  - Mac is unchanged.
  - Code: `ContentView` (`applicationSection`, `applicationBinding(for:)`, one `navigationDestination(item:)` per tab).
- **The Next panel is hidden for rejected and archived applications** (`ApplicationNext`).
- **The tour no longer touches real keys.**
  - With `-uiTestIsolatedStore`, the app behaves as if no AI key and no Adzuna credentials are saved. It ignores key writes, and the AI provider screen shows an empty key. This works the same on Mac and iPhone, so the tour makes no live provider calls.
  - The change is DEBUG-only and app-target-only: one switch in `SettingsViewModel` (`usesKeychain`) guards its key methods and the Adzuna loads, plus the one direct read in `AIProviderSettingsView`. PipelineKit didn't need to change, because every key read goes through those two places.
  - The tour still reads real UserDefaults, such as the selected provider and theme.
- **Tour:**
  - `testCaptureApplication` now checks that the edge swipe returns to Pipeline with the dock back.
  - It also checks that opening from Today's "Application" button pushes in Today and that Back returns there.
- **How I checked:**
  - Both platforms build, and `swift test` passes all 331 tests.
  - Full iPhone tour, light: 20 of 20 passed, 307 shots. I looked at the swipe-back, the Today push (full screen, no dock) and the rejected application without Next.
  - **Mac tour and the Command-N test, after you approved the automation prompt:** both passed, twice.
    - The first run showed the rebuilt Match, People and Docs sections and the Cancel beside "Add to pipeline". ⌘N opened New application. The sheet showed the "Reading links needs an AI provider" card; this morning it read with the real Gemini model, so the key guard holds on Mac.
    - The same run showed a Mac-only bug: the "…" menus on Docs rows (also used on task rows, referral cards and the Log activity contact menu) drew as three huge dots and made each row very tall. The borderless menu style was the cause. They now use the button menu style with a plain button, like the interview-round menu; the second run shows normal rows.
    - The Mac sample showed a match of 86 with no salary score, not the seeded 78. The summary text is the seeded one word for word, so nothing rescored it. Someone else was editing the seed at the same time (it now also adds Contoso, Fabrikam, Discover postings and AI usage records), and that version was on disk when the Mac app was built.
