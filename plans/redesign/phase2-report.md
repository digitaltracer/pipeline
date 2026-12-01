# Phase 2 report: Shell

## What changed

- **Navigation model** (`Pipeline/Models/MainDestination.swift`): five sections (`AppSection`: Today, Pipeline, Discover, Insights, Toolkit) and `MainDestination` = today / applications(filter) / discover / insights(tab) / toolkit / resume / prep / contacts / offerComparison. The old Dashboard, Weekly Digest, Upcoming, Integrations and Cost Center destinations are gone; launch is Today on both platforms.
- **iPhone shell** (`ContentView`, `Views/Shell/PhoneDock.swift`):
  - A `TabView` with the system bar hidden and the dock floating over it, following `.tabbar` / `.tab` / `.fab`: 20pt margins, 62pt tall, 22pt from the bottom edge, current tab 112pt wide with its filled icon and name, the others icon-only with accessibility labels, and the ink add button inside the trailing end.
  - Each tab has its own navigation stack and keeps its place. Tapping the current tab again returns it to its first screen.
  - The Today icon draws the real day of the month (it refreshes each minute, so it turns over at midnight).
  - Scroll content gets room below so the last row clears the dock; the dock stays put under the keyboard.
  - Dynamic Type is capped at xxLarge inside the dock, and the current tab's name scales down instead of clipping.
- **Today** (`Views/Shell/Today*.swift`) replaces Upcoming on both platforms:
  - Header: date, title and the one-line summary built from the data ("One thing needs you today, and one interview is coming on Thursday.").
  - Do now: today's apply queue plus tasks and follow-ups due today, with the queue summary and Prepare all.
  - This week: the next interview with date tile, rail, Open prep (interview prep sheet) and Application; later interviews as rows.
  - Later: Overdue, Soon (including the queued backlog) and After next week, then "N queued roles expired" which expands the expired roles.
  - Mac adds "This week's read" from the latest weekly digest, opening Insights > This week.
  - Search: a field on Mac, the search button on iPhone.
- **Every Upcoming action is kept.** Each row has a tick, one button and a "…" menu:
  - Queue roles: open, review resume changes, prepare now, mark applied (the tick), remove from queue.
  - Tasks: open, complete (the tick), edit, delete with confirmation.
  - Follow-ups: open, draft, snooze N days, mark done (the tick), clear follow-up, and archive application or dismiss for archive suggestions.
  - Errors still show the Action Failed alert, and the apply-queue notification still highlights the Do now card.
- **Insights** (`Views/Shell/InsightsView.swift`): a segmented control (Search, This week, AI spend) over the existing Dashboard, Weekly Digest and Cost Center screens. Phase 4 rebuilds them.
- **Toolkit hub (iPhone)** (`Views/Shell/ToolkitHubView.swift`):
  - Matches PhoneToolkit: Resume, Prep, Contacts and Compare offers (dimmed with "Needs two offers…" until there are two) open in place.
  - The Settings card opens the existing panes in place: AI provider, Search profile (the Analytics pane), Integrations, Notifications, Appearance, and Privacy and sync (a two-row list of Security and iCloud Sync until Phase 5 merges them).
  - An extra "All settings" row opens the full settings list, which still has All Applications, Getting started, Report an Issue and the version. `SettingsView` gained `isEmbedded` so that list can sit inside the Toolkit's navigation stack.
  - Contacts has an add button in its navigation bar (this used to be the iPhone "+" when on Contacts).
- **Mac sidebar** (`Views/Main/SidebarView.swift`), per MacToday:
  - Logo tile, an ink "New application" button, and Today / Pipeline / Discover / Insights with counts.
  - A Toolkit group: Resume, Prep (plan count), Contacts (count), and Compare offers (dimmed with a tooltip giving the reason).
  - Settings at the bottom with the ⌘, hint.
  - Rows are 34pt, filled icon and inset background when current, inset on hover.
  - Integrations is in Settings. Cost Center, Dashboard and Weekly Digest are under Insights.
- **Pipeline filters**: the status filters that left the sidebar (and the iPhone menu) are a chip row above the list on both platforms (`PipelineFilterBar`). This is a stand-in until Phase 3's flow bar; the Pipeline title replaces "All Applications".
- **iPhone Discover badge**: the old menu showed "Discover (3)". The dock has no text for it, so Discover's icon gets a small ink dot and the count as its VoiceOver value. Not on the board; see "Differences".
- **Tour**:
  - `open(_:)` now routes the old section names through the new navigation (Insights segments, filter chips, Toolkit rows), and Settings is reached through Toolkit > All settings.
  - `main-menu` waits became `tab-today`; `add-item` stays on the dock's add button; Contacts uses `add-contact`.
  - New shots: one per section, plus the lower half of the Toolkit hub. Gone: the sections-menu shots.
  - Mac tour: `macSection` routes the old names to the new sidebar.
  - The test seed (`UITestSupport`, DEBUG only) gained a task due today and an interview in two days, so Today has rows.
- CHANGELOG redesign bullet extended; `plans/redesign.md` Status updated.

## Match ring (your note 1)

The missing number and the stray "86" came from ImageRenderer, which drops one Text per render (a plain `Text("x")` disappears the same way). I re-rendered the rings through a real `NSHostingView` in an offscreen window. At 50 ms the number is already visible at all three sizes while only the arc is drawing; settled, every ring shows its number. `MatchRing` draws the number independently of the arc, so the draw-in never hides it. Render: scratchpad `gallery/ringhost/ring-start.png` and `ring-settled.png`.

## How I checked

- Both platforms build with no warnings from the changed files.
- `cd PipelineKit && swift test`: 331 tests pass.
- First full iPhone tour (light): 19 of 20. I looked at all 305 screenshots and compared Today with Main.png and the Toolkit hub with PhoneToolkit.png. That pass led to the fixes below.
- Final full iPhone tour (light), after the fixes: 20 of 20 pass, 325 screenshots, none missing.
- Dark pass (sections, settings, Toolkit lower): 3 of 3 pass, 90 screenshots. I re-checked the changed screens in both modes.
- Mac tour: **not run; blocked.** Both attempts stopped before the first step: "The test runner failed to initialize for UI testing … System authentication is running". The Mac's screen is locked (`CGSSessionScreenIsLocked = true`), and I can't unlock it. The Mac app builds and its sidebar and Today code are in place, but I haven't seen them on screen. I'll run the Mac tour as soon as the screen is unlocked, and won't count the Mac side as checked until then.

## Crash found (not caused by this phase, not fixed)

- What: the app crashed once (`EXC_BAD_ACCESS`, SIGSEGV) in SwiftData while reading `InterviewBriefSnapshot.interviewerHighlights`. The stack goes `refreshAppState()` → `syncInterviewPrepBriefNotifications()` → `NotificationService.scheduleInterviewPrepBriefReminder` → `notificationSummary`.
- Code: that path is unchanged by this work. It runs only when an application has an interview in the next 48 hours, which the tour never had until I seeded one two days out. It hit once in four launches of one test (dark run); the same test passed in light.
- Likely cause, not verified: `refreshAppState()` starts both from `.task` and from the scene becoming active at launch, so two runs can create and read interview brief snapshots at the same time.
- Why I didn't fix it: it is service code, outside this view-layer brief, so it needs your call. Real users with an interview in the next 48 hours go through this path. The Mac crash seen during design capture (`AIUsageLedgerService.seedDefaultRatesIfNeeded`) looks like the same family.
- Tour: the seeded interview is now four days out, so Today still shows it and the tour stays stable.
- Crash log: scratchpad `crash-interview-brief-2026-12-01.ips` (full path in the send).

## Fixes made after looking at the screenshots

- Screens without a navigation bar (Today, the Toolkit hub) let scrolled content run under the status bar; they now keep a ground strip behind it.
- Row titles wrapped with an odd hyphenation ("take-/home"); titles and subtitles are now one line, as on the board.
- Pipeline lost its ground background when it moved into its own tab; restored.
- On empty filters the existing setup guidance ("Build Your Pipeline") is taller than the screen and was not in a scroll view. SwiftUI centred it, so it spilled up over the title (the overlap you deferred) and pushed the new filter chips under the status bar. I wrapped that guidance in a `ScrollView` (`ApplicationListView`, two lines), which also ends the title overlap on iPhone. I made this one fix now because it broke this phase's filters; the guidance card's look waits for Phase 3.

## Differences from the boards, and why

- **Today rows on iPhone have a "…" menu.** The board shows only the tick and one button, but Upcoming offered up to eight actions per item, and hiding them behind a long press would make them hard to find.
- **Today rows on iPhone show no match ring.** It would not fit beside the button and menu at 390pt; the Mac rows show it, as on MacToday.
- **The Do now header on iPhone has Prepare all and the queue summary.** The board shows neither on iPhone, but both are Upcoming features.
- **Later on iPhone.** The board stops at This week; I added the Mac board's Later groups as cards so overdue and upcoming items stay reachable.
- **New application has no ⌘N.** ⌘N is New Window in the app today, and taking it would remove a feature. Say if you want New application to own ⌘N; it needs a command that replaces New Window.
- **The Settings row opens the existing settings sheet**, as before, while ⌘, opens the Settings window. Phase 5 rebuilds Settings on Mac.
- **The Discover dot in the dock** is not on the board; it keeps the new-postings count the menu used to show.
- **Insights hosts the old screens** with their own headers (the big Dashboard card and so on) until Phase 4.
- The two layout faults you deferred (setup card over the large title, Discover header wrapping) are still there, as agreed.

## Screens with no board in this phase

None new. Today's Later section and expired list on iPhone follow the Mac board's structure.

## Files

- New: `Pipeline/Views/Shell/{TodayAgenda,TodayActions,TodayRows,TodayView,PhoneDock,InsightsView,PipelineFilterBar,ToolkitHubView}.swift`, this report.
- Changed:
  - `Pipeline/Models/MainDestination.swift` (rewritten), `Pipeline/ContentView.swift` (iPhone shell, routing), `Pipeline/Views/Main/MainView.swift` (content switch, Today, Pipeline header, Upcoming views removed), `Pipeline/Views/Main/SidebarView.swift` (rewritten).
  - `SettingsView.swift` (`isEmbedded`), `DesignComponents.swift` (segment identifiers), `UITestSupport.swift` (seed), `PipelineTourUITests.swift`, `project.pbxproj` (Shell group), CHANGELOG, `plans/redesign.md`.
