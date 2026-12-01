# Redesign build: handover for the rest of Phase 6

Read with `plans/redesign.md` (the brief and Status), `plans/redesign/phase6-report.md` (Phase 6 so far) and the earlier phase reports. Phases 1 to 5 are accepted. Phase 6 is partly built (see below). Nothing is committed. The tree also holds a lot of the owner's own uncommitted work, so change only what the redesign needs.

Report to the overseer with `hc send t9x "<one line or a file path>"` when Phase 6 is done, or when you are blocked or need a decision. Then wait for its reply. Don't commit, branch or push, don't start other agents, and avoid `rm` inside compound shell commands.

## State at handover

- Build 6 (tab "redesign build 6") stopped at about 60 percent of its context. Its work is in `phase6-report.md` under "Second session (build 6)".
- macOS, the iOS simulator and the iPhone 11 build (`build-for-testing`). `swift test` passes all 333 tests (two Google Calendar tests fail about one run in six; known, leave them).
- Done in Phase 6: everything in the report, plus the audit of the scripted pass with its fixes, the tour fix for pinned tabs, the lock screen on the simulator and three watched hang runs (no hang).
- Previous scratch (build 6): `/private/tmp/claude-501/-Users-adarsh-personal-pipeline/1cf70cba-0193-4701-8e15-2cac0ed32aab/scratchpad`. It holds `dd-ios`, `dd-dev` (both built with the current tree), `dd-mac` (stale: rebuild), the light run's shots in `light-out/` (taken before the fixes), `app1-out/` (the full application test after the tour fix) and `lock/`.

## Phase 6: what is left

1. **Batch re-run of the fixed tests.** Build 6 started `testCaptureQuestionBank`, `testCaptureFormMenus`, `testCaptureMoreDetail`, `testCaptureOtherSheets`, `testCaptureResume`, `testCaptureRelatedStates` and `testCaptureMoreMenus` (light) into `<build-6 scratch>/batch.xcresult` with the log `batch.log`. If it finished, export it; otherwise run those tests again. Look at: the question bank and its filters ("All categories", "All companies", "All stages"); the form menus (custom status, interview stage and source rows); the more-detail screens that were never captured before (more fields, linked prep plan, Manage contacts, document history, Tailor resume, add link and note, manual tasks, company research with Overview and Salary); Resume history's diff toggle (now a small quiet button); the cover letter's tone cards (one line); the follow-up and interview prep empty states (40pt icons again); the interview learnings toolbar (Refresh should draw).
2. **Dark iPhone run** (`xcrun simctl ui $SIM appearance dark`; `testOnboarding`, `testCaptureOnboardingPages`, `testCaptureApplication`, `testCaptureSections`, `testCaptureSettings`), look at the shots, then set light again.
3. **Physical iPhone 11** (`00008030-001D24542178802E`, connected; `dd-dev` is built with the current tree): `testCaptureApplication`, `testCaptureSections`, `testCaptureSettings`. Isolated store only, never uninstall. The first attempt in build 6 waited on "Unlock iPhone to Continue"; the overseer asked the owner to unlock it.
4. **Mac tour once** (rebuild `dd-mac` first): check the guided tour panel if reachable, the Pipeline rows' state line at a narrow window, the AI provider cards, the application panel's pinned tabs, and that "Show all sections", "Add notes", "Tailor resume" and "Question bank" steps now run.
5. **Finish `phase6-report.md`**: replace the last *(to finish)* lines (in "Second session (build 6)" and the heading of "Not done across the whole redesign"), add what you looked at, keep the list as the one not-done list for the whole redesign. Update Status in `plans/redesign.md`. Then `hc send t9x plans/redesign/phase6-report.md` and wait.

## Open notes

- **Launch-time SwiftData crash in reminder sync** (`ContentView.refreshAppState` → `NotificationService.syncReminderState` → a relationship read). Leave it alone; re-run a test that dies at launch.
- **Integrations rows** that the board folds into their own screens are still stacked cards (Phase 5 note).
- **iCloud key-value settings sync still starts under the tour**, by decision.
- **Skip on PhonePrep** isn't built: the plan model has no such action.
- **Docs** (CLAUDE.md, AGENTS.md, WORKFLOW.md, README.md) are not to be edited; the report lists statements the redesign made wrong.
- **Custom views in system chrome.** Menus and toolbars draw only `Image` and `Text`, so `AppLabel` and `Icon` inside a `Menu`'s items or a `ToolbarItem` come out blank. Use `Label(_, systemImage:)` there. A `Menu`'s own label may use `AppLabel`.
- **Icon sizing.** `Icon(.x, size:)` ignores `.font`; set the size on the icon.
- **Zoom push dismissal.** On iOS 18+ a pull-down at the top of the application screen closes it. Tour helpers must not drag down while the tabs are already on screen (`visibleTab` in the tour).

## Where things live

- **Design system:** `Pipeline/DesignSystem/`.
  - `DesignSystem.swift` holds the tokens and type scale.
  - `DesignComponents.swift` holds the buttons, `Chip`, `ChipButtonStyle`, `SegmentedControl`, `InsetField`, `CheckCircle`, `Avatar`, `MatchRing`, `ProgressBar`, `IconButton` and `.inverseSurface()`.
  - `StageViews.swift` holds the rail, track and flow bar; `AppIcon.swift` holds the icons.
- **Shell:** `Pipeline/Views/Shell/`.
  - Today, the dock, the Toolkit hub, the Pipeline pieces (`PipelineRow`, `PipelineSortFilter`, `PipelineFilterBar` with `WrappingHStack`).
  - **Insights:**
    - `InsightsView.swift` is one `ScrollView` holding the header, the tab control, the window chips (Search only) and the tab's content. It owns the window scope and the Cycles and goals sheet.
    - Tab views are plain stacks, not scroll views. Each gets an `InsightsPageContext` with the scope, `openCycles` and `openTab`.
    - On Mac, This week and AI spend are capped at 760pt wide.
  - `InsightsParts.swift` holds `DeferredSection`, which builds its content in its own body call so a long page doesn't overflow a device stack. It also holds `InsightsHeading`, `InsightsSection`, `.insightsCard()` (a card on Mac, plain on iPhone), `RollingFigure`, `FigureStrip`, `InsightsBarRow`, `InsightsProgressRow`, `InsightsStackedRow`, `InsightsLinkRow` and `InsightsNote`. Reuse them for figure and row layouts in Toolkit and Settings.
  - `InsightsSearchView.swift` is Search, one small struct per section. `SearchFormat` holds the percent, rate and delta wording.
  - `DiscoverParts.swift` holds the Discover card, Mac row and panel, `AdzunaBadge` (Adzuna's terms: at least 116 by 23pt, linked), the via-source link and `DiscoverEmptyState`.
- **Main (old screens, now restyled):**
  - `Views/Main/DiscoverView.swift`, `WeeklyDigestView.swift` (This week, with `DigestFormat`) and `CostCenterView.swift` (AI spend, with `PriceTableSheet`, `SpendFormat` and `SpendWindow`).
  - `CyclesAndGoalsSheet.swift` was the old `DashboardView.swift`; it now holds only `SearchCycleSheet` and the import picker.
  - Also here: `DiscoveryWatchlistView.swift` and `DiscoverySuggestionsSection.swift`.
- **Application screen:**
  - `Views/Detail/JobDetailView.swift` (large; many private section structs) and `ApplicationScreenParts.swift`.
  - `ApplicationTabParts.swift` holds:
    - `ApplicationSubheading`, `ValueChip`, `ChipLook`, `ApplicationChipGroup`;
    - `ApplicationDefinitionRow` / `ApplicationDefinitionList`;
    - `ApplicationFindingRow`, `ApplicationStateLine` (amber warning, red failure);
    - `ChipMenu`.
- **New application:** `Views/Forms/NewApplicationParts.swift` and `AddApplicationView.swift`. **Log activity:** `ActivityEditorView.swift`.
- **Navigation model:** `Pipeline/Models/MainDestination.swift`.
- **Settings** (`Views/Settings/`):
  - `SettingsParts.swift` holds `SettingsPane` (phone and Mac order), `SettingsRouter.shared.pane` (which pane the Mac window shows) and the pane pieces: `SettingsPage`, `SettingsSection`, `SettingsRow`, `SettingsLabel`, `SettingsToggleRow`, `SettingsValueRow`, `SettingsActionRow`, `SettingsFieldBlock`, `SettingsStatusLine`, `SettingsTokenField`, `SettingsStepper`.
  - `SettingsView.swift` holds `SettingsEntryPoint` (root, aiProvider, searchProfile, notifications, integrations, about), `SettingsPaneView`, `SettingsPaneSheet` (iPhone) and `SettingsWindowView` (Mac).
  - One file per pane: `AIProviderSettingsView`, `SearchProfileSettingsView`, `NotificationSettingsView` (also `SettingsTime`, `SettingsTimePicker`), `AppearanceSettingsView`, `PrivacySettingsView` (also `AboutRows`, `AboutSettingsView`, `PrivacyPolicyView`), `IntegrationsHubView` (moved from PipelineKit).
  - The Toolkit hub lists the panes in `ToolkitHubView.swift`.
- **Toolkit sections:**
  - `Views/Main/ResumeWorkspaceView.swift` (main screen at the top; history, tailoring and the editor below, kept structure).
  - `PrepWorkspaceView.swift` (list) and `PrepPlanDetailView.swift` (`PrepFormat`), plus `NewPrepPlanView.swift`.
  - `OfferComparisonWorkspaceView.swift` and `OfferComparisonParts.swift`.
  - `Views/Contacts/` (`ContactsFormat`, `ContactInitials`), and the editor in `Forms/ContactEditorView.swift`.
- **Scores:** `Views/Components/ScoreSegments.swift` (`ScoreSegments`, `ScoreSegmentsDisplay`) replaced `StarRating` everywhere.

## Conventions

- **Style in views:**
  - Each new file starts with `private typealias DS = DesignSystem`.
  - Use `DS.dense(phone, mac:)` for the Mac density step. `.typography(.body)` sets the font only, so set colour separately with `DS.Colors.*`. `DS.Stage(status)` is nil for Archived and custom statuses.
  - Icons: `Icon(.name, size:)`; SF Symbols remain only in screens not yet redone.
  - Buttons: `.buttonStyle(.ink / .quiet / .ghost)` with `.controlSize(.small)` for the boards' `btn sm`, plus `ChipButtonStyle(isOn:)` and `IconButton`.
- **Colour:** ink everywhere; colour only for stage, amber (`DS.Colors.warning`) for a warning line, red (`DS.Colors.destructive`) for destructive actions or a failure.
- **Language:** sentence-case headings and buttons, no uppercase eyebrow labels, no gradient cards, at most one large figure per screen.
- **Background:** iPhone screens sit on ground. Mac content columns sit on surface, as on the Mac boards.
- **Sections without a board:** keep their structure and give them the new components; don't invent layouts. List them in the report.
- **Formatting rules from Phase 4:**
  - Dates and ranges use the locale (`Date.FormatStyle`, `.interval`). Don't build "23 to 29 November" by hand; it came out as "22 to November 28" in US English.
  - Pay uses `Currency.format`, in the base currency from Settings.
  - Small dollar amounts show four decimals under one cent (`SpendFormat.usd`). Token counts shorten to k and M.
  - Pay histogram bars are capped at 56pt wide on iPhone and 96pt on Mac. One band is one modest bar, and each label sits under its own bar.
  - Bars for a zero value draw nothing; a stub reads as a value.
  - Agree singular and plural in generated sentences ("1 call that is", "2 calls that are").
- **Strings that look like links:** a `TextField` title or `Text` built from a URL-like string literal is parsed as markdown and drawn blue. Use `Text(verbatim:)` for the prompt.
- **New Swift files** go into `project.pbxproj` by hand. Run `python3 plans/redesign/tools/addfiles.py <group-id> <20-char prefix> File.swift` from the repo root.
  - Group ids: Shell `D60000000000000000000001`, Detail `300000000000000000000013`, Forms `300000000000000000000014`, Main `300000000000000000000011`, Settings `300000000000000000000015`, DesignSystem `D50000000000000000000001`. For another group, find its id in `project.pbxproj`.
  - Prefixes used so far: D5…, D6…, D61…, D62…, D63…, D64…, D65…, D66…. Pick a new one, such as `D6700000000000000000`.
  - To rename a file, move it and replace its name in `project.pbxproj`; the file reference id stays.
- **CHANGELOG:** refine the one "Redesign" bullet under `## [Unreleased]`; don't append new bullets.
- **Comments:** one line, never narrating the next line.

## Navigation

- **iPhone:** an application is pushed inside the tab that opened it.
  - `ContentView` keeps one `selectedApplication`, plus `applicationSection`, the tab that owns it.
  - Each tab's `NavigationStack` has `.navigationDestination(item: applicationBinding(for: section))`.
  - Today, Pipeline, Discover and Insights push in the current tab. Notifications and deep links switch to Pipeline first.
  - A contact is pushed, not a sheet: from the Contacts list inside the Toolkit stack, and from an application's People tab on top of the application, through `ApplicationScreenHost` at the bottom of `ContentView.swift`.
  - Settings: `openSettings(.pane)` opens that pane in a sheet (`SettingsPaneSheet`), and `.root` switches to the Toolkit tab.
  - The dock hides while an application is showing in the current tab. Tapping the current tab again pops it and resets that tab, which also scrolls it to the top.
  - Screens that hide the system bar still get the edge swipe back, from a small `UINavigationController` delegate extension at the bottom of `ContentView.swift`.
  - Today, Pipeline, Discover and Insights hide the system bar and draw their own large title. So does every screen in the Toolkit tab (hub, panes, Resume, Prep, Contacts, Compare offers), each with a round back button.
- **Mac:** the application is the third column of `MainView`. The AGENTS.md "Panel Layout Guardrails" still apply: explicit two- and three-column switching, no forced `doubleColumn`, no `withAnimation` around selection changes.
  - Discover's selected-posting panel is inside the content column, not a third column.
  - The window has no toolbar items. New application is in the sidebar and on ⌘N, appearance is in Settings, and New contact is in the Contacts list header.
  - Settings is the `Settings` scene (`SettingsWindowView`). The sidebar row, ⌘, and every in-app link set `SettingsRouter.shared.pane` and call `openSettings` (MainView turns `showingSettings` into that). The window applies the app's appearance and theme styles.
- **Command-N** (Mac) opens New application. `PipelineApp.swift` defines `NewApplicationCommand` and the `newApplicationAction` focused value. `ContentView` publishes it as nil while locked, during the tour, or while the add-application, add-contact or a settings sheet is up. Known gap: sheets opened from inside `JobDetailView` don't disable it.

## Phase 6 additions to the design system

- `DesignComponents.swift` (end of file): `ShimmerBar` (loading bar, fades under Reduce Motion), `.drawnStrike(isOn)` (animated strike line), `.landing(isShown, delay:)`, `ZoomScope` with `.zoomSource(id:)` and `.zoomDestination(id:)` (iOS 18 zoom push, plain push otherwise; each phone tab's stack gets its own namespace in `ContentView`), and `AppLabel(title, icon:)` (a `Label` with a Phosphor icon).
- `Views/Onboarding/OnboardingFlowView.swift`: the tour (`OnboardingFlowView`), `AppMark` (the kanban glyph on an ink tile, also used by the lock screen) and `OnboardingSetupRow` (check, struck title, one line, caret; also used by `OnboardingChecklistCard`).
- `OnboardingFeatureCalloutCard` and `OnboardingCardAction` take `AppIcon` now, not SF Symbol names.
- The application screen pins its tab control with `onGeometryChange` on the in-scroll control (`tabsPinned` in `JobDetailView`), drawing a copy over the scroll view; the original is hidden from accessibility while pinned so the tour never sees two.

## Traps

- **Preferences don't leave a ScrollView reliably.** A `GeometryReader` preference inside the application screen's scroll view never reached `onPreferenceChange`; `onGeometryChange` works.
- **LazyVStack layout hang.** On the application screen, a `LazyVStack` with the match ring/bars block in it went into a continuous layout loop after scrolling, freezing the main thread for 30s+. It showed in the tour as "main thread busy" or "Timed out while evaluating UI query".
  - The fix was a plain `VStack`. Insights uses plain stacks too.
  - Lazy stacks are fine for long lists of same-height rows (the Discover Mac list, the full AI call log).
  - Sample a stuck process with `sample <pid> 4 -file out.txt`. Find the pid with `pgrep -fl "Pipeline.app/Pipeline"`; the first match is often your own shell.
- **Small device stack.** A real iPhone has a smaller main-thread stack than the simulator, so a crash only on device usually means one view body builds too much inline. Keep bodies shallow, split big screens into small structs, and wrap long pages' sections in `DeferredSection`.
- **ViewThatFits and flexible frames.** A `ViewThatFits` row of cards measures ideal widths. Give each card `frame(minWidth:idealWidth:maxWidth:)`, or long text makes the row never fit (see `MacCardRow` in `InsightsSearchView.swift`).
- **ImageRenderer drops one `Text` per render.** To check a component by eye, render it through an `NSHostingView` in an offscreen window instead.
- **Toggle styles don't reach sheets.** Every plain `Toggle` carries `.inkSwitchOnPhone()`.
- **Container accessibility modifiers override children.** Never put `.accessibilityIdentifier` or `.accessibilityLabel` on `SegmentedControl`, `FlowBar` or any stack of controls.
- **The status-bar strip is drawn by the shell.** On screens without a navigation bar, `ContentView` draws a ground strip behind the status bar (an overlay on the `TabView`). Add new bar-less roots to its condition; today that's Today, the Pipeline root, Discover, Insights and the whole Toolkit tab.
- **Tall content must scroll.** Anything that can be taller than the screen sits in a `ScrollView`; otherwise SwiftUI centres it and it spills over the title.
- **Don't set state during a view update.** Never set `@Observable` or `@State` values in computed properties used by `body`; use `onChange` or `.task`.
- **Memberwise init order.** Adding an optional closure to a view changes its memberwise init. Declare it where call sites expect it, or every call site breaks.
- **Menus.** On iPhone, a `Menu` label isn't styled by `.buttonStyle`, so draw the chip look in the label (`ChipMenu` does this). On Mac, use `.menuStyle(.button)` with a plain button style and `.menuIndicator(.hidden)` and `.fixedSize()`. The borderless menu style drew "…" as huge dots in 3b.
- **Toolbar buttons on iOS 26** (Cancel, Reset, Done) get a system glass capsule; the boards draw plain text. It's accepted as a system difference.
- **Don't rebuild under a running test.** Build into a separate `-derivedDataPath` while a test is running.
- **`rm` in compound shell commands** raises a permission prompt for the owner; avoid it. To take a file out of the tree, `mv` it to the scratchpad.
- **Crash logs** carry machine details; keep them out of the repo.
- **Pre-existing SwiftData crash:** reminder sync at launch can crash on a relationship read (see "Open notes"); interview brief notifications crash when an interview is within 48 hours. The owner knows; leave that service alone, and keep the seeded interview four days out.
- **Timeline title:** `ApplicationTimelineView` takes `title:` (default "Timeline"); the contact screen passes "Activity with …".
- **Another session may edit files.** Before editing `UITestSupport.swift` or files the overseer names, re-read them from disk; prefer read-modify-write edits.

## Tour (`Pipeline/PipelineUITests/PipelineTourUITests.swift`)

- **Isolation:** the tour launches with `-uiTestIsolatedStore`, DEBUG only.
  - The main store is in memory, seeded by `UITestSupport.seedSampleData`.
  - The Discover store is in memory too, seeded by `UITestSupport.seedDiscovery`. `DiscoveryCoordinator.openContainerIfNeeded` opens it under the tour, so the tour never reads the device's own Discover postings.
  - `SettingsViewModel.usesKeychain` is false, so the app behaves as if no AI key or Adzuna credentials are saved. It ignores key writes, and the AI provider screen shows an empty key, on Mac and iPhone alike. So the tour makes no live provider calls.
  - `NotificationService.isSuppressed` is set in `PipelineApp.init` (DEBUG only, a seam in PipelineKit agreed in Phase 5), so no system notifications are scheduled, replaced or cleared.
  - Compare offers on both platforms and the Mac sidebar's Compare offers row treat AI as ready (DEBUG only), so the worksheet can be seen without a key.
  - **It still reads real UserDefaults:**
    - the selected provider and theme;
    - the analytics base currency (the Mac run shows pay in INR);
    - Discover's search sources and search profile;
    - digest schedule and alerts;
    - notification settings.
  - Real Discover feeds can run at launch if they are turned on in UserDefaults; their results land in the in-memory store.
  - iCloud key-value settings sync starts as on any launch (see "Open notes").
- **Seed:**
  - A master resume and two prep plans.
  - Northwind / Senior Backend Engineer (Saved) has:
    - a task due today and an interview four days out;
    - a fresh match score and screening scan, stamped with the current hashes so nothing rescores them;
    - overview notes, a link and a note.
  - Contoso / Platform Engineer, Interviewing, applied 20 days ago, with posted and expected pay.
  - Fabrikam / Backend Engineer, Applied today, with posted pay.
  - So This week and This cycle differ on Insights (0% and 50%).
  - Five AI calls across Anthropic and OpenAI. One is on `tour-unpriced-model`, which has no price, so AI spend shows the missing-price line.
  - Three Discover postings: a Remotive feed posting (Eligible, 91), an Adzuna posting (Check eligibility, 84, so the Jobs by Adzuna mark shows) and a job alert (Not eligible, 66).
  - An "Imported Search" cycle is created at launch and holds the seeded applications.
- **Helpers** (iPhone):
  - `open(_:)` routes old section names: Insights segments, Pipeline filter chips (it drags the chip row until the chip shows), Discover and Toolkit rows.
  - `tab(_:)` taps `tab-<section>`; tapping the current tab again resets it to the top.
  - `openToolkitHub()`, `openToolkitRow(_:)`, `openSettingsPane(_:)` (taps `settings-<pane>` in the hub: aiProvider, searchProfile, integrations, notifications, appearance, privacy).
  - `row(_:)` finds an application row by label; rows are single elements.
  - `applicationTab(_:)` taps `segment-<Tab>`, scrolling back to the tabs first if needed.
  - `backToTabs()` scrolls up until the tabs show. Use it, not loops of `swipeDown`: those overshoot and used to dismiss things.
  - `scrollTo(_:down:limit:)` drags at the left edge (x ≈ 0.075) until an element is hittable. `pages(name, detail:)` takes a shot per page until the screen stops changing, so afterwards the screen is at the bottom.
  - `choose(_:)` taps by identifier or label if hittable and returns false otherwise; it doesn't scroll. Scroll first, or re-tap the tab, for anything above or below the fold.
- **A known quirk:** `pages()` drags start at the left edge and can land on a row button; once one opened the Interview learnings sheet. The application test closes any sheet before its edge-swipe check.
- **Platforms:** the capture tests compile under `#if os(iOS)`, so they run on the simulator and on a physical iPhone. `testOnboarding` and `testSettingsAndCustomProvider` are simulator-only by design. `testCaptureOffers` marks Northwind and Contoso as Offered before opening Compare offers.
- **Checks in `testCaptureApplication`:** after the tabs, the edge swipe must return to Pipeline with the dock back. Opening from Today's "Application" button must push in Today, and Back must return there.
- **Mac helpers:**
  - `macSection` routes the old names to the sidebar. "New Contact" clicks the Contacts header's "New contact".
  - Also `macRow`, `macDetail` tabs, `macFill` by identifier, and `testMacNewApplicationCommand`.
  - `testMacOffers` marks Northwind and Contoso as Offered, then opens Compare offers.
  - `testMacSettingsPanes` opens the Settings window from the sidebar, clicks each rail row (`settings-<pane>`), opens the privacy policy, then checks ⌘, reopens the window.
- **Identifiers in use:**
  - Navigation: `tab-<section>`, `add-item` (dock +), `add-contact`, `settings-<pane>` (hub rows and the Mac rail), `contact-more`.
  - Pipeline: `filter-<status raw value>` / `filter-All Applications`, `segment-<title>`, `sort-filter`.
  - Application: `stage-track`, `more-actions`, `edit-application`, `log-activity`, `AI tools`, `more-details`.
  - New application: `more-fields`, `add-to-pipeline`, `job-link`, `read-link`.
  - Docs: `add-file` / `add-link` / `add-note`, `History`, `Tailor Resume`.
  - Insights: `cycles-goals`, `window-This week` / `window-This month` / `window-This cycle`, `Generate now`, `prices-per-million`.
  - Discover: `Watchlist`.
  - Resume: `segment-Preview` / `segment-Source`, `Add Skill`, `History`.
  - Other: `Save Activity`, `Add Task`.

## Commands

Simulator: iPhone 17 Pro, id `02647810-F98D-4C28-A99E-75888AB8EA8D`. Put results in the session scratchpad.

```bash
# Build (use a separate -derivedDataPath per platform if tests may run)
xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=macOS' -derivedDataPath <scratch>/dd-mac build-for-testing
xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=iOS Simulator,id=02647810-F98D-4C28-A99E-75888AB8EA8D' -derivedDataPath <scratch>/dd-ios build-for-testing
cd PipelineKit && swift test

# iPhone tour (full light run ~45 min; dark: set appearance dark, then back to light).
# After build-for-testing, test-without-building skips a rebuild.
SIM=02647810-F98D-4C28-A99E-75888AB8EA8D
xcrun simctl ui $SIM appearance light
TEST_RUNNER_PIPELINE_TOUR=1 xcodebuild test-without-building -project Pipeline/Pipeline.xcodeproj -scheme Pipeline \
  -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath <scratch>/dd-ios -only-testing:PipelineUITests \
  -skip-testing:PipelineUITests/PipelineTourUITests/testMacTour -skip-testing:PipelineUITests/PipelineTourUITests/testMacOffers \
  -skip-testing:PipelineUITests/PipelineTourUITests/testMacNewApplicationCommand \
  -resultBundlePath <scratch>/tour.xcresult > <scratch>/tour.log 2>&1
grep -E "Test Case .*(passed|failed)" <scratch>/tour.log
# One test: -only-testing:PipelineUITests/PipelineTourUITests/<test>

# Export, name and contact-sheet the shots (Mac shots: add "3 600")
plans/redesign/tools/export-shots.sh <scratch>/tour.xcresult <scratch>/tour-out
# Ad hoc sheet of chosen shots
plans/redesign/tools/sheet <out.png> <columns> <cell width> <png>...

# Mac screen locked? (the Mac UI test runner fails with "System authentication is running" when locked)
ioreg -n Root -d1 -a | grep -q CGSSessionScreenIsLocked && echo locked || echo unlocked

# Mac tour (takes over the screen, ~4 min; once per phase at most)
TEST_RUNNER_PIPELINE_TOUR=1 xcodebuild test-without-building -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=macOS' \
  -derivedDataPath <scratch>/dd-mac \
  -only-testing:PipelineUITests/PipelineTourUITests/testMacTour \
  -only-testing:PipelineUITests/PipelineTourUITests/testMacNewApplicationCommand \
  -only-testing:PipelineUITests/PipelineTourUITests/testMacSettingsPanes \
  -only-testing:PipelineUITests/PipelineTourUITests/testMacOffers \
  -resultBundlePath <scratch>/mac.xcresult > <scratch>/mac.log 2>&1

# Physical iPhone (owner's iPhone 11). Launches only with -uiTestIsolatedStore, as the tour does.
# xcodebuild reports "No Accounts" for device builds; first have the Xcode app build once for the phone:
#   osascript: tell application "Xcode" → open Pipeline/Pipeline.xcodeproj, set active run destination of
#   workspace document 1 to (first run destination whose name is "iPhone"), build, wait for completed.
# If install fails on signing or bundle mismatch, stop and tell the overseer; never uninstall the app on the phone.
DEV=00008030-001D24542178802E   # from: xcrun devicectl list devices
xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination "platform=iOS,id=$DEV" \
  -derivedDataPath <scratch>/dd-dev -allowProvisioningUpdates build-for-testing
TEST_RUNNER_PIPELINE_TOUR=1 xcodebuild test-without-building -project Pipeline/Pipeline.xcodeproj -scheme Pipeline \
  -destination "platform=iOS,id=$DEV" -derivedDataPath <scratch>/dd-dev \
  -only-testing:PipelineUITests/PipelineTourUITests/<test> -resultBundlePath <scratch>/dev.xcresult > <scratch>/dev.log 2>&1
# Keep the phone unlocked; a first "device is locked" attempt retries on its own.
```

- **Tools in `plans/redesign/tools/`:**
  - `sheet.swift` is the contact-sheet maker; `export-shots.sh` compiles it on first use.
  - `make_icons.py` regenerates the Phosphor image sets from `icons.md`.
  - `addfiles.py` registers files in `project.pbxproj`.
- **Boards:** `plans/redesign/boards/*.dc.html` with `pipeline.css` as the source of truth for sizes and colours. Renders are not kept in the repo: see each board on the canvas (link in `plans/redesign.md`) or open its `.dc.html` in a browser, and read the markup for exact sizes. Boards with template loops show `{{ placeholders }}` when opened locally (Main, PhonePipeline, PhoneDiscover, PhoneInsights, Motion, MacPipeline, MacBoard, MacInsights); read the markup and data arrays for those.
