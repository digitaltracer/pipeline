# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build, Run, and Test

Primary workflow is Xcode (`Cmd+R`); CLI equivalents:

```bash
# Open the Xcode project
open Pipeline/Pipeline.xcodeproj

# Build the macOS app
xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=macOS' build

# Build for an iOS simulator
xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=iOS Simulator,name=iPhone 15 Pro' build

# Clean
xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline clean

# Run the PipelineKit test suite (this is where the automated tests live)
cd PipelineKit && swift test

# Run a single PipelineKit test class or method
cd PipelineKit && swift test --filter ATSCompatibilityTests
cd PipelineKit && swift test --filter ATSCompatibilityTests/testScoringHonorsKeywords

# Build a signed/notarized macOS release (zip/dmg/pkg). Reads scripts/release-macos.env if present.
scripts/release-macos.sh --format pkg

# Sync the shared JS into Chrome + Safari extension folders
scripts/sync_extension_assets.sh
```

Logic tests live in `PipelineKit/Tests/PipelineKitTests/`. The app target has no assertions of its own, but `Pipeline/PipelineUITests` holds a UI tour that walks the iPhone and Mac apps and saves a screenshot of each screen, for checking layout by eye (see AGENTS.md "Testing Guidelines"). The test target builds for iOS and macOS, and the destination picks which walk runs. The tour launches the app with `-uiTestIsolatedStore`, which swaps in an in-memory store seeded by `UITestSupport`, so it never reads or writes real data. Under that flag the app also acts as if no API keys are saved and adds or removes no system notifications. It is skipped unless `PIPELINE_TOUR` is set:

```bash
TEST_RUNNER_PIPELINE_TOUR=1 xcodebuild test -project Pipeline/Pipeline.xcodeproj -scheme Pipeline \
  -destination 'platform=iOS Simulator,id=<simulator id>' -resultBundlePath /tmp/tour.xcresult
xcrun xcresulttool export attachments --path /tmp/tour.xcresult --output-path /tmp/tour-shots
```

For the Mac walk, use `-destination 'platform=macOS'`. It runs `testMacTour` and the other tests named `testMac...`, and `TEST_RUNNER_PIPELINE_TOUR_THEME=Dark` switches them to dark mode. A Mac step that cannot find its control is skipped without failing the test, so check that the screenshots you expect were saved.

For a physical iPhone, use `-destination 'platform=iOS,id=<device id>'`. `xcodebuild` cannot see the Apple account that the Xcode app is signed in with, so when the provisioning profile lacks the device, build once for that device from the Xcode app first. A real device has a smaller main-thread stack than the simulator, so a crash that only shows there is usually one view body building too much inline.

The `Pipeline` scheme is a shared scheme file. A second shared scheme that also builds the app target hides it from `xcodebuild`, so add test bundles to this scheme instead of creating another.

## High-Level Architecture

This is a **cross-platform (macOS + iOS) job-application tracker** with **browser extensions** that pipe job postings into the app via a **Chrome native messaging host**. Reading any single folder will mislead — the moving parts span five pieces:

### 1. Two Swift modules

- **`Pipeline/`** — the SwiftUI app target (Xcode project at `Pipeline/Pipeline.xcodeproj`). Holds `PipelineApp`, `ContentView`, `Views/`, `ViewModels/`, `DesignSystem/`, and a thin `Services/` layer that orchestrates UI-side concerns (`AppLockService`, `NotificationService`, coordinator services). ViewModels are `@Observable` and owned via `@State`.
- **`PipelineKit/`** — a Swift Package (`PipelineKit/Package.swift`) that holds the **domain layer**: every `@Model` SwiftData type, the `SharedContainer` schema, the AI provider services (`Services/AI/`), resume/ATS services (`Services/Resume/`), Google Calendar integration, keychain, deep-linking, and analytics. The app target imports `PipelineKit`. **When adding a new SwiftData model, AI service, or domain service, it almost always belongs in PipelineKit, not in the app target.** PipelineKit depends on `GoogleSignIn-iOS`.

### 2. SwiftData store is shared across processes

`PipelineKit/Sources/PipelineKit/SharedContainer.swift` is the **single source of truth** for the schema. It writes the store into the App Group `group.io.github.digitaltracer.pipeline` so the main app and the Safari extension see the same data. To register a new `@Model`, add it to `SharedContainer.modelTypes`. A new synced type or field also has to reach Apple's production database before the next release; see "Releasing" in README.md, which has the steps for every release.

CloudKit sync is opt-in: `PipelineApp.init()` reads `Constants.UserDefaultsKeys.cloudSyncEnabled` and either creates the container with `.private(Constants.iCloud.containerID)` or falls back to `.none`. If CloudKit setup fails (signing profile mismatch, etc.) the app **must** continue to launch with a local-only store — the existing fallback path writes the failure into `cloudSyncStartupError` and keeps the user productive. Don't remove that fallback.

`SettingsSyncCoordinator.shared.start()` runs **before** any view model is constructed in `PipelineApp.init()` — it pulls iCloud-synced preferences into `UserDefaults` so view models read consistent values on first launch. Order matters; don't reorder these init steps.

### 3. Browser extensions are sourced from a single folder

`SharedExtensionJS/` is the canonical implementation. `scripts/sync_extension_assets.sh` copies `content.js`, `background.js`, `popup.{html,css,js}` into both `ChromeExtension/` and `Pipeline/PipelineSafariExtension/Resources/`. The Xcode build phase **"Sync Extension Assets"** runs this script automatically during a build, so editing the file in `ChromeExtension/` or the Safari resources folder will be **silently overwritten** on next build. Always edit `SharedExtensionJS/`.

The Chrome extension talks to the app through `Pipeline/PipelineNativeHost/` (a separate executable bundled inside the .app). For local dev the Xcode build phase **"Register Chrome Native Host (Debug)"** writes the per-user `NativeMessagingHosts` manifest. For shipped builds the signed `.pkg` installer registers it system-wide via `packaging/macos/pkg-scripts/`.

### 4. The iPhone share panel

`Pipeline/PipelineShareExtension/` is a share extension embedded on iOS only. It never writes to the store: it queues captures in the app group and the app turns them into applications (`PipelineKit/.../Services/SharePanel/`, diagram in WORKFLOW.md). It shares `DesignSystem.swift`, `AppIcon.swift`, `DesignComponents.swift`, `StageViews.swift` and `Assets.xcassets` with the app target, so those files can't use anything that lives only in the app. `Pipeline/PipelineActionExtension/` holds only the Info.plist and icon of a second extension, "Save to Pipeline" in the share sheet's list of actions, which is built from the same sources. Its UI tests are `testShare...` and `testSaveToPipeline...` in the tour and run on a simulator only.

### 5. AI parsing pipeline

In `PipelineKit/Sources/PipelineKit/Services/AI/`:

```
URL → WebContentProvider (URLSession primary, WKWebView fallback for JS-heavy sites)
    → AIServicePrompts (structured JSON-extraction prompt)
    → OpenAIService | AnthropicService | GeminiService  (all conform to AIServiceProtocol)
    → AIResponseParser (repairs truncation, markdown fences, field aliases, salary formats)
    → ParsedJobData → AddEditApplicationViewModel form fields
```

Each saved key is an `AIConnection` with its own address and model list, and `AISetup` gives each `AIJob` (reading, writing, research) a model from one of them, plus a stand-in. Call AI with `SettingsViewModel.withAI(for: <AIUsageFeature>)`, which runs the operation with an `AIRoute` and moves to the stand-in when the first one fails; a new `AIUsageFeature` needs a job in `AISetup.swift`. Never infer what a model can do from its name or provider: `AIModelCheck` finds out with a small real request, and `AICompletionClient.searchesWeb` tells a service what it found. `AIRouteRunner` holds the saved key's name while a call runs and `AIUsageMetrics` picks it up, which is how AI spend knows the key, so create the metrics inside the call. `ModelCatalogService` fetches a key's live model list, kept for 24 hours. The setup stays on the device and doesn't sync, like the keys. **API keys are stored only in Keychain** (`KeychainService`), never in `UserDefaults`. To add a new provider: implement `AIServiceProtocol`, add a case to the `AIProvider` enum, and add it to the switch in `JobParsingServiceFactory`.

## Conventions That Are Easy to Get Wrong

- **SwiftData enum storage pattern**: `@Model` types store enums as `private var fooRawValue: String` plus a computed `var foo: FooEnum { get/set }`. Don't store enum types directly — CloudKit + schema migrations expect raw strings. All app enums conform to `String, Codable, CaseIterable, Identifiable` with `displayName`, `icon`, and `color` computed properties.
- **Design system**: it lives in `Pipeline/DesignSystem/`. The app icon is `Resources/AppIcon.icon` (Icon Composer, light and dark), with the asset catalog's `AppIcon` for older systems. Views use its tokens (`DesignSystem.Colors`, `Spacing`, `Radius`), the type scale (`.typography(_:)`), the button styles (`.ink`, `.quiet`, `.ghost`) and `Icon`/`AppIcon` (Pipeline's own drawings in `Assets.xcassets/Line`, SF Symbols for the rest), not raw colours, system fonts or `Image(systemName:)`. Use one `.ink` button per screen, for the next thing to do. Build sheets with `FormKit.swift`: `.sheetFrame(...)` for the title and buttons, `FormPage`, `FormCard` and the `Form...` rows inside, not `Form` with a toolbar. Multi-line text is `FormTextArea` in a card, `FormTextEntry` on its own or `FormTextPage` to fill a sheet, never a `TextEditor` in a box. A match score is a `MatchRing` on a card about one job and a `MatchBar` in a list. A pill that only shows a value is `ValueChip`. A Mac page starts with `MacPageHeader`. Ink is the accent, and colour is reserved for application stage (`DesignSystem.Stage`). The exception is system menus and sheet toolbars, which keep SF Symbol `Label`s. Pipeline's own menus use `popMenu` with `PopMenuButton` (`PopMenu.swift`).
- **`MainView` panel layout, the Mac shell (see AGENTS.md "Panel Layout Guardrails")**: do **not** force `NavigationSplitViewVisibility.doubleColumn`, do **not** toggle `columnVisibility` to reveal the detail panel, and do **not** wrap `selectedApplication` changes in `withAnimation`. Each of these is a known regression source — the app must explicitly switch between a 2-column (no selection) and 3-column (selection) layout instead.
- **Custom user values** (custom statuses, sources, interview stages) live in `UserDefaults` via helpers in `Constants.swift` and are **deduplicated case-insensitively**. Don't write to those keys without going through the helpers.
- **Reminder sync**: `NotificationService` keys notifications as `followup-<application-id>-...`. Reminder sync runs automatically when an application changes or when notification settings change; archived items, missing follow-up dates, and past dates clear pending reminders.
- **CHANGELOG**: keep entries under `## [Unreleased]` grouped **by feature**, not by commit. If multiple commits refine the same feature in one release cycle, update the existing bullet — don't append near-duplicate bullets.

## Reference Docs in This Repo

- `AGENTS.md` — repository-wide engineering guidelines and the panel-layout guardrails (read this when touching `MainView`).
- `runlocal.md` — local Xcode/signing/iCloud setup, simulator commands, troubleshooting.
- `WORKFLOW.md` — sequence diagrams for app launch, AI parsing, reminder sync, and the data model ER diagram.
- `plans/` — design notes for in-progress features (configured via `.claude/settings.local.json` `plansDirectory`).
