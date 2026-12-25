# Phase 6 report: first run, lock and motion

Part 1 was built by the session in tab "redesign build 5", which stopped at about 60 percent of its context. Build 6 ran the checks and the audit of the scripted pass; build 7 finished the checks ("Third session (build 7)" below).

## What changed

- **Guided tour** (PhoneOnboardingWelcome, PhoneOnboardingSteps, PhoneOnboardingSetup):
  - iPhone: seven full screens with one idea each, on the ground colour. Welcome has the app mark, the headline, one application card with its stage track and next step, and the whole search as a flow bar with counts. Steps 2 to 6 have "Step N", a large title, one sentence, then a real piece of the app with sample data between hairlines: rows with stage rails, the flow bar with three figures, a job link with read fields (sparkles) and a shimmering pay field, a calendar event matched to its application, and a LinkedIn connection with "Ask for a referral". Step 7 is "Launch your workspace": four check rows (first application, AI key, resume, integrations) that open the real screens, "N of 4 done", and "You do not need to do all of this today."
  - Footer per the boards: the seven-segment indicator, a 52pt ink Next (Finish on the last step), then Skip tour on the first step, Back and Skip tour in between, and Back on the last. Steps slide in from the side (a cross-fade under Reduce Motion).
  - Mac: the same steps in one centred 560 by 660 panel at Mac density, with the indicator, Skip tour, Back and Next in one row at the bottom (Return is Next). Escape still skips; Replay the guided tour stays in Settings.
  - Integrations counts as done when Google Calendar is connected or a LinkedIn export is imported (the same test the Toolkit hub uses).
  - The setup guidance cards (`OnboardingChecklistCard` in Insights, Pipeline's empty state and Resume; `OnboardingFeatureCalloutCard` in Pipeline, the Board and Resume) now use the same check rows, a plain card, an inset icon tile, ink, quiet and ghost buttons, sentence-case labels and Phosphor icons. No gradient tiles remain.
- **Lock screen** (PhoneLock, both platforms): the app mark on a 72pt ink tile, "Pipeline is locked", "Unlock to see your job search.", one ink button "Unlock with Face ID" (or Touch ID, Optic ID, passcode) with its icon, the spinner while authenticating, and the result line under it: the error when there is one, otherwise what unlocking uses or why it can't. Mac uses the same layout at Mac density.
- **Motion** (Motion board; every moment cross-fades under Reduce Motion):
  - Stage track: on a stage change each segment fills left to right, 80 ms apart; moving to Offered gives one sheen across the track; moving forward plays the success haptic.
  - Opening an application on iPhone: the Pipeline or Today row grows into the screen (`navigationTransition(.zoom)` on iOS 18 and later, a plain push on iOS 17). Each tab's stack has its own namespace. Mac is unchanged: no animation around selection, per the panel guardrails.
  - Filtering: Pipeline rows that leave the filter close up (0.4 s, the design curve) instead of a 0.2 s fade.
  - Finishing a task: the tick draws, a line runs through the title (Today rows, application tasks and prep steps), the success haptic plays, and on Today the row then closes up after a beat (650 ms) before the action runs.
  - Reading a job link: empty fields shimmer while the page is read, then the filled fields land one after another, 45 ms apart.
  - The dock's current-tab pill slides between tabs (already built); under Reduce Motion it now fades instead.
  - Rolling digits were already done.
- **Application screen:** the tab control pins under the top bar once it scrolls up, and the top bar then shows the compact title (role, company and stage), as on the tab boards. On Overview the header collapses this way; the other tabs show the compact title as before.
- **Consistency pass** over screens without a board, keeping their structure: follow-up drafter, referral request, cover letter, interview prep, the debrief, interview learnings and the question bank, company research, the rejection log and analysis, resume tailoring and history, the full edit form, Manage contacts, Add skill, the watchlist confirmation, the import picker, the denoise review, the privacy policy, the Integrations hub and the new application form's parse view.
  - System bordered buttons became quiet buttons; secondary and tertiary colours became ink 2 and ink 3; blue, purple and green became ink; orange and yellow became the warning amber; red became the destructive red (resume diffs keep green and red for added and removed text).
  - System fonts became the design type scale; nine uppercase, letter-spaced eyebrow labels became sentence-case section labels; 122 Title Case labels became sentence case (proper nouns such as Google Calendar, LinkedIn, AI and ATS kept).
  - SF Symbols in `Image(systemName:)` and `Label(…, systemImage:)` became Phosphor icons where a match exists (`AppLabel` for labels). Menus keep SF Symbols, since system menus draw only images.
  - The tour follows the new labels (Add task, Follow up, Cover letter, Interview prep, Interview learnings, Debrief latest, Add snapshot).
- **Mac provider cards** in Settings > AI provider now share the tallest card's height when a name wraps.
- **Mac Pipeline rows** keep the state line beside the rail at narrow widths; the role and company truncate first.
- **CHANGELOG:** the Redesign bullet is no longer "in progress" and covers the tour, lock, motion, pinned tabs and the pass.

## Files

- Rewritten: `Views/Onboarding/OnboardingFlowView.swift`, `Views/Onboarding/OnboardingGuidanceViews.swift`, the overlay in `Views/Components/AppLockRootView.swift`.
- Design system: `DesignSystem/DesignComponents.swift` (ShimmerBar, drawnStrike, landing, the zoom pieces, AppLabel), `DesignSystem/StageViews.swift` (stagger, sheen, haptic, cross-fade).
- Motion and layout: `Views/Shell/PhoneDock.swift`, `Views/Shell/TodayRows.swift`, `Views/Main/ApplicationListView.swift`, `Views/Forms/NewApplicationParts.swift`, `Views/Detail/JobDetailView.swift`, `Views/Main/PrepPlanDetailView.swift`, `ContentView.swift`, `Views/Shell/PipelineRow.swift`, `Views/Settings/AIProviderSettingsView.swift`.
- Pass: `FollowUpDrafterView`, `InterviewPrepView`, `JobDetailView`, `ResumeWorkspaceView`, `ManualEntryFormView`, `EditApplicationView`, `CyclesAndGoalsSheet`, `PrivacySettingsView`, `AIParseFormView`, `ManageApplicationContactsView`, `SkillAdditionSheet`, `IntegrationsHubView`, `ApplicationTimelineView`, `JobDetailFieldsView`; callout call sites in `KanbanBoardView`, `ApplicationListView`, `ResumeWorkspaceView`, `InsightsSearchView`; copy in `ViewModels/OnboardingStore.swift`.
- Tour: `PipelineUITests/PipelineTourUITests.swift` (labels only). Tool: `plans/redesign/tools/hang-watch.sh`.
- Build 7: `Views/Shell/PipelineRow.swift` (Mac row columns), `Views/Detail/JobDetailView.swift` (question bank chips, company cards, Growth areas icon), `Models/ResumeTailoringMode.swift` and `Views/Main/ResumeWorkspaceView.swift` (titles, link prompt), `Views/Main/ApplicationListView.swift` (row menu labels), and the tour (row menu labels; the Mac tests repaired as described above).

## Files taken out of the app target

Moved to `plans/redesign/removed/` (not deleted) and removed from `project.pbxproj`, along with the now-empty JobCard group. Each was left unused by the redesign; the copies keep the owner's uncommitted edits.

- `Views/Components/JobMatchBadge.swift` (the old score badge; the match ring replaced it)
- `Views/Detail/InterviewStageIndicator.swift` (the old interview stage strip; the header's rounds replaced it)
- `Views/Detail/JobDetailHeaderView.swift` (the old application header)
- `Views/JobCard/JobCardView.swift` (the old Mac grid card; Pipeline rows replaced it)
- `Views/Main/StatsBarView.swift` (the old stats bar over the list)
- `Views/Onboarding/OnboardingDemoData.swift` (the old tour's sample data)

Already unused before the redesign, so left in place for the owner to decide: `Views/Components/ChainedVerticalScrollContainer.swift`, `Views/Components/PlatformIcon.swift`, `Views/Components/SalaryRangeDisplay.swift`, `Views/Detail/InterviewHistoryView.swift`, `Views/Forms/AddInterviewLogView.swift`. The last two had their star ratings swapped for score segments in Phase 5 even so.

## Docs the redesign has made wrong (not edited)

- `WORKFLOW.md`, launch section: "iOS: `NavigationStack` list + add sheet flow". iPhone is now a five-tab dock, each tab with its own stack, and an application is pushed in the tab that opened it.
- `WORKFLOW.md`, app flow: "sidebar status filter". Status filters are the Pipeline flow bar and chips on both platforms.
- `WORKFLOW.md`, add-application flow: the "Manual Entry" and "AI Parse" branches and "User applies parsed data back into the manual form view model". New application is one form; pasted links fill its fields in place.
- `WORKFLOW.md`, "Platform UX differences": macOS "split-view layout with sidebar filters, card grid" and "add/edit/settings are presented as sheets". Mac shows Pipeline as rows (or the Board), the sidebar holds sections, and Settings is its own window. iOS "add/edit/settings use native mobile form/navigation patterns": settings panes are pushed from Toolkit with the app's own header.
- `AGENTS.md`, Panel Layout Guardrails: "opening or closing details from grid/kanban cards". Mac opens details from Pipeline rows and Board cards; the rule itself still holds.
- `README.md`, Company suggestions: "recorded in the Cost Center". The Cost Center is now Insights > AI spend.
- `CLAUDE.md`: nothing found that the redesign made wrong.

## How I checked

- Both platforms build (`build-for-testing`) after every step; `swift test` passed all 333 tests at the start of the phase (PipelineKit is untouched in this phase).
- iPhone simulator, light: `testOnboarding` and `testCaptureApplication` passed before the consistency pass. I looked at all seven tour screens next to the three boards: they match in layout, type and footer. That run showed the tabs not pinning (a preference that never left the scroll view); it now uses `onGeometryChange`, not yet seen on screen.
- iPhone simulator, light, full run after the pass: 19 of 20 passed. `testCaptureQuestionBank` failed because the pass had turned menu items into `AppLabel`s (custom icon views), and iOS menus then dropped "Interview learnings". Menu items (the more menu, AI tools, Manage contacts' add menu, the timeline row menu) are back to SF Symbol labels, and the test passed on its own afterwards.
- That run's 164 s for `testCaptureApplication` said nothing about the hang: the test left the application after the Activity tab and never opened the edit sheet (see "Tour fix" below). Its Match, People and Docs shots are the Pipeline list.
- Looked at: the application screen scrolled on Overview with the tabs pinned under the top bar and the compact title shown; the full edit form; the cycle import picker; the privacy policy; Pipeline with the seeded rows. The privacy policy's section titles stay Title Case: they come from data, not literals.

### Second session (build 6)

- **Builds and tests.** macOS, the iOS simulator and the iPhone 11 build (`build-for-testing`); `swift test` passes all 333.
- **Guided tour**, all seven steps, next to the three boards: they match. Setup shows real progress ("2 of 4 done": the seeded resume counts).
- **Tour fix: the application test was silently skipping.** `backToTabs()` dragged down until `segment-Overview` was hittable. With pinned tabs the visible copy can report not hittable, so on the short Activity tab it pulled down at the top, and on iOS 18+ a pull-down at the top of a zoom push dismisses the screen. The test then found no `edit-application` and returned early, still passing. `backToTabs()` and `applicationTab(_:)` now find the tab on screen by frame and drag only while no tab is showing. The full test now runs: 39 to 44 shots (tabs, edit form, menus, every log kind, the AI tool sheets, the interviewing header and timeline, swipe back, opened from Today).
- **App behaviour to know:** pulling down at the top of the application screen on iOS 18+ closes it (the system's zoom-transition gesture). Left as is; it is the system behaviour for zoom pushes.
- **Pinned tabs** seen on Overview and Match: the tabs sit under the top bar and the compact title (role, company and stage) shows.
- **Edit-sheet hang: not reproduced.** `testCaptureApplication` alone three times with the watchdog: passed in 189, 193 and 208 s, and the app never stayed at 90% CPU for 40 s. These are the first runs since Phase 5 that actually open the edit sheet.
- **Lock screen** on the simulator, launched with `-uiTestIsolatedStore -appLockEnabled YES` as launch arguments (nothing stored; the setting stays unset): the mark, "Pipeline is locked", the line under it, "Unlock with Face ID" and the support line match PhoneLock. The button dims with a spinner while the system Face ID sheet is up; after backgrounding and returning, the sheet comes back by itself, and a matching face opens Today. Not seen: the error line after Cancel (the simulator tools can't tap the system sheet's Cancel).
- **Audit of the scripted pass** (from the pre-pass copies the first session kept): 157 strings changed case and 109 SF Symbols became Phosphor icons.
  - No proper noun or acronym was lowercased (Google Calendar, LinkedIn, Face ID, iCloud, AI, ATS, PDF, JSON, PTO and provider names all intact). No accessibility identifier, raw value, tag, comparison, notification text or settings key changed; "Not set" and "No cycle" are labels on nil tags.
  - **Missed labels (fixed):** about 50 Title Case labels in the same 15 files, where the text went through a ternary, a `label:` or `actionTitle:` argument, a picker or a window title (for example "Hide Diff", "New Task", "Analyze Now", "Do Not Reapply", "Posted Total Comp", "Rejected At", "Tailor Resume" window). The question bank's filters were mixed ("All categories" in the menu, "All Categories" on the button beside "All Companies"); all three are sentence case now, with the view-local sentinels changed together. Also "Status & priority", "Source & platform", "Add to apply queue" (edit form and the Pipeline row menu) and the "Question bank" segment.
  - **Icons shrunk (fixed):** 28 `Image(systemName:)` sized with `.font(.system(size:))` became `Icon(.x, size: 16)` with the font left on, which a Phosphor icon ignores. The empty-state icons of the follow-up drafter and interview prep came out at 16pt instead of 40, and small 11 to 14pt glyphs grew to 16. Each icon now takes the size its font had.
  - **Toolbar labels (fixed):** ten `AppLabel`s in sheet toolbars (follow-up, referral, cover letter, interview prep, interview learnings) drew as empty capsules, the same cause as the menu items the first session reverted. They are SF Symbol `Label`s again.
  - **Tour labels (fixed):** the form-menus rows, the compensation toggles, the question bank filters, "Show diff" and the Mac "Tailor resume" window still used the old Title Case labels, so those steps were skipped. The Mac tour's "Show All Sections" and "Add Notes" had been skipped since earlier phases for the same reason (its matcher is case-sensitive).
  - **Layout from the pass (fixed):** the cover letter's tone cards broke "Conversational" mid-word at the new headline size (now one line, scaling to 75%); Resume history's diff toggle was a large ink button that wrapped beside the date (now a small quiet button).
  - Icon choices read sensibly; two lose a little meaning: Cover letter uses the generic file icon, and Unlink uses the plain link icon.
- The batch re-run of the fixed tests, the dark run, the device pass and the Mac tour are in "Third session (build 7)".

### Third session (build 7)

- **Builds and tests.** macOS, the iOS simulator and the iPhone 11 build (`build-for-testing`) after every change; `swift test` passes all 333.
- **Batch re-run of build 6's fixes** (light, simulator): 7 of 7 passed, 69 shots. Looked at the question bank and its three filter menus, the form menus (custom status, interview stage, source, platform, currency), the more-detail screens (more fields, linked prep plan, Manage contacts, document history, Tailor resume, add link and note, manual tasks, company research with Overview and Salary), Resume history's diff toggle (a small quiet button now), the Pipeline row menu, the rejection log and rejected application, the import picker, Resume preview and source, Add skill evidence, Appearance, AI provider and the Toolkit hub.
- **Dark run** (simulator; `testOnboarding`, `testCaptureOnboardingPages`, `testCaptureApplication`, `testCaptureSections`, `testCaptureSettings`): 5 of 5 passed, 156 shots; appearance set back to light. Looked at the seven tour steps, Today, Pipeline, Discover and its watchlist, the three Insights tabs, Toolkit, every Settings pane and the privacy policy, the five application tabs, the edit form, the more and AI tools menus, the interviewing header and timeline, the follow-up, cover letter, interview prep and interview learnings sheets, opening from Today and sort and filter. Ink inverts to near-white, the stage colours and amber hold, and nothing is unreadable. The follow-up and interview prep empty states have their large icons again, the cover letter's tone cards each fit on one line, and Refresh draws in the learnings toolbar.
- **Mac tour** (`testMacTour`, `testMacNewApplicationCommand`, `testMacSettingsPanes`, `testMacOffers`): 4 of 4 passed, 108 shots. Looked at the guided tour panel (matches its board), the AI provider cards (one height while "Google Gemini" wraps), the application panel with its tabs pinned, and Pipeline at narrow and wide widths, plus Today, Insights, Discover, Contacts, Resume, Prep, the Board and the edit sheet.
- **Fixed from the screenshots:**
  - Question bank: "All categories" and "All companies" wrapped onto two lines inside their chips; the chips now keep one line at their own width.
  - Tailoring sheet titles were still Title Case ("Tailor Resume", "ATS Fixes", "ATS Quick Fixes", "Add Skill Evidence", and the Mac unsaved-changes alert); now sentence case.
  - New link: the "https://example.com" prompt drew blue (parsed as a markdown link); it is a verbatim prompt now.
  - Company research: the cards on Research and Salary hugged their content, so they came out at different widths; they fill the column now.
  - Pipeline row menu: "View Details", "Change Status" and "Set Priority" became sentence case (the tour follows).
  - Interview learnings: the "Growth areas" icon was amber, which is kept for warnings; it is ink like the other four.
  - Mac Pipeline rows: the state line ran under the match ring ("Applied 1 minute ago" over the ring). The row now uses a small layout with the board's 1.5 : 1 split between the role and the state line, and the state line never gets less than its own width, so the role truncates first. Seen in the next Mac run: the state lines form one column with clear space before the ring.
  - Each fix was seen on screen in a re-run (simulator: `testCaptureQuestionBank`, `testCaptureMoreDetail`, `testCaptureRelatedStates`, all passed).
- **Mac tour steps that never ran.** `testMacRelatedSheets`, `testMacQuestionBank`, `testMacInterviewTimeline` and `testMacAdditionalStates` passed in seconds while taking almost no shots: they opened the application by clicking the text "Northwind", but since Phase 3 a row is one element whose label starts with the role. They also used the pre-Phase 3 activity menu, the old Docs "Add" menu and the untabbed panel. They now open the row as the main tour does, use Log activity, the `add-link` and `add-note` buttons and the right tab for each sheet, and capture the notes editor in place. Now captured on Mac: every log kind, the logged interview, the linked prep plan, document history, the Tailor resume window, company research with Overview and Salary, the notes editor, add link, add note, new task and the rejection log.
  - Still not captured on Mac: "Show all sections" (and so Manage contacts, which is hidden for saved applications), the AI tools sheets and the question bank. The test can't find the more-actions button by identifier or label, and opening AI tools shows it no menu items. The same menus work in the iPhone tour; on Mac this needs an accessibility dump to sort out (listed below).
- **One Mac hang.** In one run the app stopped responding while the tour paged the interviewing application's panel (a UI query timed out at 30 s, and the next two tests could not activate the app). The same three tests then passed under a Mac copy of the hang watcher, which saw no hang. Cause unknown; it may be the intermittent hang noted in Phase 5.
- **Physical iPhone 11** (run by the overseer on 1 December at 20:30, after the owner unlocked the phone): `testCaptureApplication`, `testCaptureSections` and `testCaptureSettings` passed, 3 of 3 in 639 s, 106 shots, none missing; isolated store, notifications suppressed, installed in place. Looked at Today, Pipeline, the application screen on Overview and Match with pinned tabs, the edit form (opened with no stall), Insights, Toolkit and Appearance. Build 7's earlier attempt had waited on "Unlock iPhone to Continue" and given up at 20:27.
- Not changed, noted: on iOS 26 the import picker's title is cut off ("Import applicati…") between the toolbar's glass capsules; Pipeline's phone rows truncate the seeded "Applied 8 seconds ago" beside the Score chip (real dates read shorter); step 4 of the guided tour makes the tour take 36 pages, because the shimmering pay field never lets the screen settle.

## Differences from the boards, and why

- **Skip tour** on iPhone draws in ink, not ink 2: the ghost button style sets its own colour. Small; fix if wanted.
- **Step 2** shows three sample rows where the small board shows two, since the full screen has room.
- **Tour sample dates** are the coming Thursday at 10:30 in the device's locale, so "Thursday, 10:30" reads naturally anywhere.
- **The lock screen's second line** is the error when there is one, otherwise the support summary ("Uses Face ID or device passcode to unlock Pipeline."), so the passcode wording stays.

## Not done across the whole redesign

The one list for the redesign as a whole (Phases 1 to 6).

- **Mac tour gaps:** the Mac UI test can't reach the application panel's more-actions menu or the AI tools menu items, so "Show all sections", Manage contacts, the AI tool sheets and the question bank aren't captured on Mac (they are on iPhone).
- **Hangs:** one Mac hang while paging the interviewing application's panel (build 7, not reproduced under the watcher); the iPhone edit-sheet hang from Phase 5 not reproduced in three watched runs. Causes unknown.
- **Lock screen:** seen on the iPhone simulator only; its error line after Cancel and the Mac lock not seen.
- **Wording and system chrome:** grouped `Form` sheets (debrief, full edit form, task editor) keep system rows and some Title Case prompts; the privacy policy's section titles are Title Case (data); AI spend's per-feature names ("Resume Tailoring", "Job Match Scoring") are Title Case names from PipelineKit's usage records, left alone; menus keep SF Symbols; on iOS 26 the import picker's title is cut off between the toolbar's glass capsules.
- **Small layout notes:** iPhone Pipeline rows truncate a long relative time beside the Score chip ("Applied 8 seconds…" with fresh sample data); Skip tour draws in ink, not ink 2.
- **Integrations:** the board's rows that open their own screens (review queue, linked interviews, aliases, imported connections) are still stacked cards.
- **Skip on PhonePrep:** no one-tap skip in the plan model.
- **Mac response-rate line on Insights:** no weekly series in the analytics (Phase 4).
- **The Discover badge in the dock** is a dot with the count as its VoiceOver value (no board).
- **Command-N** is not disabled while sheets opened from inside the application screen are up.
- **Docs** the redesign made wrong are listed above, not edited.
- **Tour upkeep:** step 4 of the guided tour takes 36 pages because its shimmer never settles; Mac tests that return early still pass, so a skipped step only shows as a missing shot.
- **Known, left to the owner:** the launch-time SwiftData crash in reminder sync, the interview brief crash within 48 hours, the two Google Calendar tests that fail about one run in six, iCloud settings sync starting under the tour.
