# Phase 5 report: Toolkit and Settings

## What changed

- **Settings on iPhone** (the six PhoneSettings boards):
  - Each pane opens from the Toolkit hub as a pushed screen with a round back button, "Settings" and the title. The temporary All settings row is gone, and so is the two-row Privacy and sync list.
  - Hub subtitles are live: provider and key state, calendar and LinkedIn state, reminder timing and digest day, the mode and both theme styles, app lock and iCloud sync.
  - **AI provider:** provider as a list with round checks and key counts, the custom domain row (dimmed "Not used" unless Custom is chosen, with where requests go), the model as a chip menu, the list's age with Refresh models, the new-key card (secure field with show and hide, Test connection, Add key, the result line), and the saved keys in fallback order with move up, move down and remove. iPhone now has several keys per provider in order, as the Mac already did. The provider's about text and "Get an API key" link stay at the end.
  - **Search profile** takes everything from the old Analytics pane:
    - Pay and place: currency, preferred base pay from and to, work-mode chips, and preferred locations as removable chips with Add.
    - What to look for, with Draft from resume in the heading: target titles, excluded title words, seniority, must-have and nice-to-have skills, countries you can work in, visa sponsorship as Not set, Yes or No, and the maximum posting age. The draft hint (no resume saved, or the profile is older than the resume) sits under the card.
    - Where to look: Remotive, Remote OK, Hacker News and Adzuna switches, the Adzuna country, and the app ID and key (saved state with Remove key, or the fields with Save key), with the feed and Adzuna notes and the free-key link. Background checks are a Mac section here.
    - Pay analytics: the currency all pay figures convert to.
  - **Notifications:** allow notifications (the permission state as its second line, with Open System Settings when denied), reminders as Day before, Morning of or Both with a sentence for each, the weekly digest (switch, day, time; iPhone gains the digest settings the Mac had), and the apply queue's daily target as a − and + control and its morning reminder time. The permission and digest sync behave as before.
  - **Appearance:** System, Light and Dark as drawn tiles (System split down the middle), then the four light and four dark styles as "Aa" swatches in their own colours, each with its description.
  - **Privacy and sync:** app lock, iCloud sync with the current mode, the restart and startup-failure lines, the privacy policy (pushed on iPhone, a sheet on Mac), then About: replay the guided tour, hide setup guidance, report an issue, and the version and build.
  - **Integrations:** see "Integrations" below.
- **Settings on Mac** (MacSettings): the Settings scene is one window with the rail (AI provider, Search profile, Notifications, Integrations, Appearance, Privacy and sync, About, then the version) and the pane beside it, with Done. Every pane is the iPhone pane at Mac density; AI provider follows the board (provider cards in a row, the model menu with Refresh models, the key row with Test connection and Add key, saved keys with Primary or Make primary). The sidebar Settings row, Command-comma and every "open settings" link in the app open that window, on the right pane.
- **Entry points:** Insights > This week "Digest alerts" opens Notifications. Discover's search-profile link opens Search profile. Links that asked for AI provider or Integrations open those panes (a sheet on iPhone, the window on Mac).
- **Theme styles:** the palettes keep only what is still read (sidebar, ground, surface, inset). The other fields (`primary`, the window gradient pair, `inputBackground`, `stroke`, `divider`, `shadowOpacity`, `placeholder`, `destructive` and the two glass opacities) are gone. The six non-default styles' inset now takes the default pair's step: light inset is ground × 0.972 (Classic's ratio), dark inset is surface × 1.43 (Cool Blue's, which is nearly the same on every channel). Multiplying keeps each style's tint.
- **Integrations:** the hub views moved from PipelineKit into the app (`Views/Settings/IntegrationsHubView.swift`). Their one internal dependency, `GoogleOAuthService.isClientConfigured`, just returns the public `GoogleCalendarConfiguration.isConfigured`, so PipelineKit is unchanged and no design target was needed. In Settings the hub drops its dashboard header, metrics and provider directory, and shows Google Calendar then LinkedIn CSV stacked as on the board, with cards, status pills, buttons and type from the design system and sentence-case headings. Each section keeps its content and actions.
- **Contacts** (PhoneContacts, PhoneContact, PhoneContactEdit):
  - iPhone: back and add-contact buttons, the count line ("14 people · 5 on live applications"), the large title, the search field, then "On live applications" and "Everyone else" (on an application that isn't rejected or archived).
  - A contact is pushed like the application screen: in the Toolkit stack from the list, and on top of the application when tapped on its People tab. The contact sheet is gone. The screen has the initials and name, Email, Call and LinkedIn actions when those exist, the filled-in facts, notes, linked applications as Pipeline rows, and "Activity with …". Edit and Delete are in the more menu.
  - New and edit contact: labelled fields in cards, relationship as chips (Recruiter, Hiring manager, Interviewer, Referrer, Other, which opens a field for a custom value; an existing custom value shows as Other), notes, and "Only the name is required." over Save contact. Validation and saving are unchanged.
  - Mac: the list column has the title, count line and New contact in its header, the search field and the same two groups as rows; the contact shows in the detail panel, as Pipeline does. The stop-gap header button is folded into this header.
  - Manage contacts keeps its behaviour and takes the new button styles and colours.
- **Compare offers** (PhoneOffers, MacOffers):
  - iPhone: back, the counts line, the title, Included chips that add or remove offers, the calculated result ("Umbra Labs ranks higher, 4.20 to 3.60 of 5." with a bar per offer) or, when incomplete, "No recommendation yet" with how many scores are empty. Then the worksheet, one block per factor with its weight as a 1 to 10 menu (Delete factor in the menu for custom factors), and one line per offer with the value (an inline field for PTO, remote policy and custom factors) and the score. Add a factor, AI recommendation, Negotiation helper with citations, and Refresh AI analysis follow.
  - Mac: the title with Add factor, Export PDF and Refresh AI analysis; Comparing chips and the counts; the result sentence; the worksheet table (factor, weight with − and +, a column per offer with value, score and number), Add a factor and the weighted-score row; the AI recommendation, negotiation helper and citations in a panel on the right.
  - Built-in factors show under the board's names ("Base salary", "Equity, 4 year estimate", "Team and culture fit"); custom factors keep what you typed.
- **Scores:** `StarRating` is now `ScoreSegments` (file renamed): five ink segments, tap to set and tap the top one again to step down, adjustable with VoiceOver. It replaces the stars everywhere a 0 to 5 score is shown or set: the offers worksheet, offer fields in the application form, interview ratings when logging and in interview history, and the debrief rating.
- **Prep** (PhonePrep):
  - A plan: back and a more menu (open the posting, re-check gaps, delete), "Prep plan" and the title, the readiness figure with study hours left and hours available before the target date, the study bar (ink for what fits, amber for what won't), the amber "N hours will not fit" line naming what is left out, the plan summary, then a card with the target date and hours a week.
  - This week (week N of M and its hours) with round checks that strike the title through, then Gaps with each gap's importance and coverage and a level menu, the not-reviewed note and Generate or Regenerate plan.
  - No board, same language: Plan by gap (opens to target, steps, proof project, likely questions and the honest answer), Resume fixes with Add to resume, and Covered by your resume.
  - The plan list has back and New prep plan buttons, the count, the title and rows with status, gaps, due date and readiness. The New prep plan sheet keeps its form with the new state lines and button styles.
- **Resume** (PhoneResume, MacResume):
  - iPhone: back and a more menu, "Master revision saved …", the title and Add skill, then Preview and Source. Preview is the default: the resume as one card (name, contact line, Summary, Experience, Projects, Education, Skills). Source is the JSON editor with the validation line. Save as new revision, then History, Import and Export rows.
  - Mac: the title and saved line with Add skill, History, Import, Export (JSON or PDF) and Save as new revision; Source on the left with the validation line ("Valid. 2 fields are kept in the source but not shown in the PDF." or the error), Preview on the right as a page on an inset panel.
  - The first-run setup state (callout, checklist and "What happens next") stays, as do import, export, history with diffs and Add skill.
  - No board, kept structure: history, tailoring and Add skill take the new button styles and colours; accent blue becomes ink. Diff highlighting keeps green and red for added and removed text.
- **Shell:** every screen in the Toolkit tab now draws its own header, so the ground strip behind the status bar shows for the whole tab.
- **Tour:** follows the new navigation (settings panes by identifier, the contact flow, Resume Preview and Source, offers via status changes, the Mac Settings window). Under the tour (DEBUG and the isolated store only), Compare offers on both platforms and the Mac sidebar's Compare offers row treat AI as ready, since the tour has no key, so the worksheet can be seen. The capture tests now compile for a physical iPhone as well as the simulator.
- **Mac Settings window** takes the app's chosen appearance and theme styles, like the main window. Before, it followed the system.
- CHANGELOG redesign bullet extended; `plans/redesign.md` Status updated.

## How I checked

- **Builds.** macOS and the iOS simulator both build (`build-for-testing`). So does a device build for the iPhone 11.
- **PipelineKit.** `swift test` passes all 333 tests: the 331 from before plus the two notification suppression tests. `swift build -c release` succeeds.
- **iPhone tour, light, full run:** 18 of 20 passed.
  - `testCaptureApplication` hung in the Edit application sheet: one stall of about a minute between pages, then a 270-second wait that failed the test. `testCaptureContacts` failed straight after it, the same way.
  - Run alone afterwards, the application test passed (216 s). It passed again in the dark pass (212 s) and on the device (310 s), with the edit sheet taking a few seconds a page.
  - So it's intermittent, and I couldn't catch it in the act: the one sample I took went to my own shell, not the app. If it shows again, sample the app (find its pid with `ps -axo pid,command | grep Pipeline.app/Pipeline`, not `pgrep -f`).
- **iPhone, light, Phase 5 tests** (Settings, Contacts, Resume, Prep, Offers, workspaces, the settings-and-custom-provider test): all pass. I compared every screen with its board.
  - That led to these fixes: the blank model chip when a provider has no models, Test connection wrapping when disabled, a doubled "Allow notifications" row, the doubled timeline heading and dashed empty facts on a contact, the Save contact width, title-case strings left in Integrations, the wrapped Restore button in history, and the built-in factor names.
- **iPhone, dark** (Settings, Contacts, Resume, Prep, Offers, the application screen, Insights): 7 of 7 pass, and the screens read correctly in dark.
  - Prep failed on its first run because the app crashed at launch. The crash is in launch-time reminder sync (`refreshAppState` → `NotificationService.syncReminderState` → `syncInterviewDebriefReminder` → a SwiftData read of `ApplicationActivity.application`, EXC_BAD_ACCESS). This is the same family as the known SwiftData crash in that service, which I left alone.
  - Prep passed when re-run. The suppression flag stops only adds and removes, not the model reads before them, so it neither causes nor prevents this crash.
- **Physical iPhone** (iPhone 11, `00008030-001D24542178802E`): 7 of 7 pass (`testCaptureApplication`, `testCaptureSections`, `testCaptureSettings`, `testCaptureContacts`, `testCaptureResume`, `testCapturePrepPages`, `testCaptureOffers`).
  - Every launch used `-uiTestIsolatedStore`, with notifications suppressed.
  - Xcode built once for the phone through AppleScript, as advised; then `xcodebuild test` ran with `-allowProvisioningUpdates`. The install went through as an in-place update; nothing was uninstalled.
  - I looked at the application screen's five tabs, Insights > Search, Resume, Compare offers, AI provider and the prep plan. All render with no crash or stall. This clears the small-stack device check owed since Phase 3.
  - To make this possible, the capture tests' `#if targetEnvironment(simulator)` became `#if os(iOS)`. The onboarding and settings-provider tests keep their own simulator guards.
- **Mac tour, once:** `testMacTour`, `testMacNewApplicationCommand`, `testMacSettingsPanes` and `testMacOffers` all pass. I looked at the Settings window panes, Contacts with the detail panel, Resume side by side, the prep plan and the plan list.
  - That run showed the Settings window ignoring the app's appearance; it now applies it, along with the theme styles.
  - It also showed Compare offers greyed in the sidebar under the tour, because the Mac gate also needs an AI key. I added the same DEBUG tour hook and simplified `testMacOffers` to mark Northwind and Contoso as Offered.
  - Re-running just the Offers and Settings-window tests (about 90 seconds) showed the worksheet against MacOffers and the Settings window in Light. The Comparing chips then sat on one line after a last fix, confirmed by one more 21-second Offers run.

## A PipelineKit service was touched: notification suppression under the tour

The overseer authorised this one exception to the no-PipelineKit rule, so the tour can run on the owner's phone without touching its notifications.

- **Why.** The tour keeps data in an in-memory store, but at launch and on some screens the app still synced reminders, the weekly digest, the apply queue and interview briefs against that sample data. On a real device that could schedule sample reminders and replace or clear the owner's pending ones. The scheduling code is all in PipelineKit's `NotificationService`, so a guard in the app alone could not cover every path (the Google Calendar sync coordinator in PipelineKit calls it too).
- **What changed** in `PipelineKit/Sources/PipelineKit/Services/NotificationService.swift`, all under `#if DEBUG`:
  - `NotificationService.isSuppressed`, a static flag, false by default.
  - The service's private centre is a small `SuppressibleNotificationCenter` that forwards to `UNUserNotificationCenter.current()`. Its `add`, `removePendingNotificationRequests`, `removeAllPendingNotificationRequests` and `removeDeliveredNotifications` return early while the flag is set. Permission, settings, pending-request reads, categories and the delegate pass straight through.
  - In release (`#else`) the property is `UNUserNotificationCenter.current()` exactly as before, so the release build's API and behaviour are unchanged. `swift build -c release` for PipelineKit succeeds.
- **Where it is set.** `PipelineApp.init`, in the `UITestSupport.usesIsolatedStore` branch that also creates the in-memory store (DEBUG only). The Safari extension and the native host never set it.
- **Test.** `NotificationSuppressionTests` (two tests) stands a recording scheduler in for the system centre. With the flag set, an add and three kinds of remove do nothing; with it clear, they are forwarded. `swift test` passes all 333 tests.

## What the tour still touches on a real device

- **Data:** none. The app's store and the Discover store are in memory and seeded; CloudKit sync is off for the run.
- **Notifications:** none now (see above). Permission status is read, not requested, unless a test turns notifications on, and none in the device pass does.
- **Keychain:** AI keys and Adzuna credentials are neither read nor written (`SettingsViewModel.usesKeychain` is false). Opening Integrations restores a Google sign-in if the phone has one (`GoogleCalendarImportCoordinator.restoreSessionIfPossible`): it reads the Google SDK's saved session, which may refresh its token as a normal launch would, and writes the account only into the in-memory store. It does not sync calendars.
- **UserDefaults:** read for the selected provider and model, themes, currencies, the search profile, Discover sources, digest and notification settings. The tests in the device pass change no setting. Launch arguments such as `-hasCompletedOnboarding YES` sit in the arguments domain and are not stored. A launch can still write what any launch of this build writes: the onboarding "last seen version" if it differs, and the selected model if the stored one isn't in the provider's list.
- **iCloud key-value settings:** `SettingsSyncCoordinator.start()` runs at launch as it always does, before the tour branch. It pulls iCloud values into UserDefaults and mirrors a setting to iCloud only when that setting is written. So the launch-time writes above, if they happen, reach the owner's other devices, as they would on a normal launch of this build. If you want the tour to leave iCloud settings alone entirely, the same branch could skip `start()`; I haven't done that, since it wasn't asked for.
- **Network:** Discover's free feeds run if they're turned on in the phone's settings, and their results land in the in-memory store. AI calls don't run, since there's no key.

## Differences from the boards, and why

- **Integrations** keeps the hub's sections and their actions as stacked cards. The board folds the review queue, linked interviews, confirmed aliases, add an alias and imported connections into rows that open their own screens; that needs new screens for each, so it is left for Phase 6 or a follow-up.
- **Skip GraphQL** on PhonePrep isn't built: there's no one-tap skip in the plan model. The amber line says to set a nice-to-have to Skip and regenerate, as before.
- **Mac About** stays its own pane, as on MacSettings; on iPhone it is folded into Privacy and sync, as asked.
- **Score segments on iPhone** are short ink segments, as asked, where PhoneOffers draws dots.
- **Growth and Team and culture fit** show "4 of 5" or "Not scored" as their value. MacOffers shows free text there, but the model only stores a score.
- **Theme style descriptions** ("Cool neutral gray (default)") are user-visible strings in PipelineKit and stay as they are.
- **Appearance tiles** draw the selected light and dark styles, not fixed default colours, so they preview what you'll get.

## Screens with no board in this phase

Resume history and its diffs, resume tailoring, Add skill, the prep plan list and New prep plan, Plan by gap, Resume fixes and Covered, Manage contacts, the privacy policy, and the Integrations sections other than what the board draws. Each keeps its structure with the new components and colour.

## Files

- New: `Views/Settings/SettingsParts.swift`, `SearchProfileSettingsView.swift`, `NotificationSettingsView.swift`, `Views/Main/OfferComparisonParts.swift` (prefix `D660…`), and this report.
- Moved: `PipelineKit/Sources/PipelineKit/Views/GoogleCalendarIntegrationViews.swift` → `Pipeline/Views/Settings/IntegrationsHubView.swift`. Renamed: `SecuritySettingsView.swift` → `PrivacySettingsView.swift`, `Components/StarRating.swift` → `ScoreSegments.swift`.
- Rewritten: `SettingsView.swift`, `AIProviderSettingsView.swift`, `AppearanceSettingsView.swift`, `ContactsListView.swift`, `ContactDetailView.swift`, `ContactEditorView.swift`, `PrepPlanDetailView.swift`, and the main screens of `OfferComparisonWorkspaceView.swift`, `PrepWorkspaceView.swift` and `ResumeWorkspaceView.swift`.
- Restyled: `DiscoveryProfileDraftControl.swift` (button and hint split), `NewPrepPlanView.swift`, `SkillAdditionSheet.swift`, `ManageApplicationContactsView.swift`, `ApplicationTimelineView.swift` (a title parameter).
- PipelineKit: `LightThemePalette.swift` and `DarkThemePalette.swift` only.
- Wiring: `ContentView.swift`, `MainView.swift`, `PipelineApp.swift`, `ToolkitHubView.swift`; star call sites in `AddInterviewLogView`, `ManualEntryFormView`, `JobDetailView`, `InterviewHistoryView`.
- Tour: `PipelineUITests/PipelineTourUITests.swift`. Docs: `CHANGELOG.md`, `plans/redesign.md`, `plans/redesign/handover.md`.
