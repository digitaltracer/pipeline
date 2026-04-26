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

There is no automated test target for the SwiftUI app itself — UI changes are validated manually (see AGENTS.md "Testing Guidelines"). All automated tests live in `PipelineKit/Tests/PipelineKitTests/`.

## High-Level Architecture

This is a **cross-platform (macOS + iOS) job-application tracker** with **browser extensions** that pipe job postings into the app via a **Chrome native messaging host**. Reading any single folder will mislead — the moving parts span four pieces:

### 1. Two Swift modules

- **`Pipeline/`** — the SwiftUI app target (Xcode project at `Pipeline/Pipeline.xcodeproj`). Holds `PipelineApp`, `ContentView`, `Views/`, `ViewModels/`, and a thin `Services/` layer that orchestrates UI-side concerns (`AppLockService`, `NotificationService`, coordinator services). ViewModels are `@Observable` and owned via `@State`.
- **`PipelineKit/`** — a Swift Package (`PipelineKit/Package.swift`) that holds the **domain layer**: every `@Model` SwiftData type, the `SharedContainer` schema, the AI provider services (`Services/AI/`), resume/ATS services (`Services/Resume/`), Google Calendar integration, keychain, deep-linking, and analytics. The app target imports `PipelineKit`. **When adding a new SwiftData model, AI service, or domain service, it almost always belongs in PipelineKit, not in the app target.** PipelineKit depends on `GoogleSignIn-iOS`.

### 2. SwiftData store is shared across processes

`PipelineKit/Sources/PipelineKit/SharedContainer.swift` is the **single source of truth** for the schema. It writes the store into the App Group `group.io.github.digitaltracer.pipeline` so the main app and the Safari extension see the same data. To register a new `@Model`, add it to the `Schema([...])` list in `SharedContainer.makeModelContainer`.

CloudKit sync is opt-in: `PipelineApp.init()` reads `Constants.UserDefaultsKeys.cloudSyncEnabled` and either creates the container with `.private(Constants.iCloud.containerID)` or falls back to `.none`. If CloudKit setup fails (signing profile mismatch, etc.) the app **must** continue to launch with a local-only store — the existing fallback path writes the failure into `cloudSyncStartupError` and keeps the user productive. Don't remove that fallback.

`SettingsSyncCoordinator.shared.start()` runs **before** any view model is constructed in `PipelineApp.init()` — it pulls iCloud-synced preferences into `UserDefaults` so view models read consistent values on first launch. Order matters; don't reorder these init steps.

### 3. Browser extensions are sourced from a single folder

`SharedExtensionJS/` is the canonical implementation. `scripts/sync_extension_assets.sh` copies `content.js`, `background.js`, `popup.{html,css,js}` into both `ChromeExtension/` and `Pipeline/PipelineSafariExtension/Resources/`. The Xcode build phase **"Sync Extension Assets"** runs this script automatically during a build, so editing the file in `ChromeExtension/` or the Safari resources folder will be **silently overwritten** on next build. Always edit `SharedExtensionJS/`.

The Chrome extension talks to the app through `Pipeline/PipelineNativeHost/` (a separate executable bundled inside the .app). For local dev the Xcode build phase **"Register Chrome Native Host (Debug)"** writes the per-user `NativeMessagingHosts` manifest. For shipped builds the signed `.pkg` installer registers it system-wide via `packaging/macos/pkg-scripts/`.

### 4. AI parsing pipeline

In `PipelineKit/Sources/PipelineKit/Services/AI/`:

```
URL → WebContentProvider (URLSession primary, WKWebView fallback for JS-heavy sites)
    → AIServicePrompts (structured JSON-extraction prompt)
    → OpenAIService | AnthropicService | GeminiService  (all conform to AIServiceProtocol)
    → AIResponseParser (repairs truncation, markdown fences, field aliases, salary formats)
    → ParsedJobData → AddEditApplicationViewModel form fields
```

`ModelCatalogService` (in the same folder) fetches live model lists from each provider and caches per-provider for 24 hours; `SettingsViewModel` exposes them. **API keys are stored only in Keychain** (`KeychainService`), never in `UserDefaults`. To add a new provider: implement `AIServiceProtocol`, add a case to the `AIProvider` enum, and add it to the switch in `AIParsingViewModel.createAIService()`.

## Conventions That Are Easy to Get Wrong

- **SwiftData enum storage pattern**: `@Model` types store enums as `private var fooRawValue: String` plus a computed `var foo: FooEnum { get/set }`. Don't store enum types directly — CloudKit + schema migrations expect raw strings. All app enums conform to `String, Codable, CaseIterable, Identifiable` with `displayName`, `icon`, and `color` computed properties.
- **`MainView` panel layout (see AGENTS.md "Panel Layout Guardrails")**: do **not** force `NavigationSplitViewVisibility.doubleColumn`, do **not** toggle `columnVisibility` to reveal the detail panel, and do **not** wrap `selectedApplication` changes in `withAnimation`. Each of these is a known regression source — the app must explicitly switch between a 2-column (no selection) and 3-column (selection) layout instead.
- **Custom user values** (custom statuses, sources, interview stages) live in `UserDefaults` via helpers in `Constants.swift` and are **deduplicated case-insensitively**. Don't write to those keys without going through the helpers.
- **Reminder sync**: `NotificationService` keys notifications as `followup-<application-id>-...`. Reminder sync runs automatically when an application changes or when notification settings change; archived items, missing follow-up dates, and past dates clear pending reminders.
- **CHANGELOG**: keep entries under `## [Unreleased]` grouped **by feature**, not by commit. If multiple commits refine the same feature in one release cycle, update the existing bullet — don't append near-duplicate bullets.

## Reference Docs in This Repo

- `AGENTS.md` — repository-wide engineering guidelines and the panel-layout guardrails (read this when touching `MainView`).
- `runlocal.md` — local Xcode/signing/iCloud setup, simulator commands, troubleshooting.
- `TESTING_EXTENSIONS.md` — manual test plan for the Safari and Chrome extensions, supported sites list, and native-host troubleshooting.
- `WORKFLOW.md` — sequence diagrams for app launch, AI parsing, reminder sync, and the data model ER diagram.
- `plans/` — design notes for in-progress features (configured via `.claude/settings.local.json` `plansDirectory`).
