# Repository Guidelines

## Project Structure & Module Organization

- `PipelineKit/`: Swift package with the domain layer, imported by the app, the Safari extension and the native host.
  - `Sources/PipelineKit/Models/`: every SwiftData `@Model` type and the enums (stored as raw values when needed).
  - `Sources/PipelineKit/SharedContainer.swift`: the schema list and the App Group store. Register a new model here.
  - `Sources/PipelineKit/Services/`: domain services. `Services/AI/` has the AI provider services, prompts and response parsing; Keychain, notifications, Discover, resume and Google Calendar services are here too.
  - `Tests/PipelineKitTests/`: the automated tests.
- `Pipeline/`: SwiftUI app source (Xcode project lives at `Pipeline/Pipeline.xcodeproj`).
  - `Models/`: app-only types (navigation destinations, resume tailoring modes) and preview sample data. No `@Model` types live here.
  - `ViewModels/`: `@Observable` view models (generally owned via `@State` in views).
  - `Views/`: SwiftUI screens/components. `Views/Main/MainView.swift` is the Mac shell; `Views/Shell/` has the iPhone dock, Today, Insights, the iPhone Toolkit hub and Pipeline's rows and filters.
  - `DesignSystem/`: colour, type and spacing tokens, button styles, icons and the stage views.
  - `Services/`: app-side coordinators and helpers: match scoring, ATS and Discover coordinators, app lock, AI usage recording, resume and offer PDF export, and the web-view page loader for AI parsing. Files that only say a service moved to PipelineKit are stubs.
  - `Utilities/`: small helpers/constants (date formatters, URL helpers).
  - `Resources/`: assets (`Assets.xcassets`) and other bundled resources.
  - `PipelineUITests/`: the UI tour that screenshots the iPhone and Mac apps.
- `runlocal.md`: detailed local setup (signing, simulator, iCloud).
- `CHANGELOG.md`: public-facing list of notable changes.

## Build, Test, and Development Commands

Primary workflow is Xcode (Cmd+R). Useful CLI equivalents:

```bash
open Pipeline/Pipeline.xcodeproj
cd Pipeline && xcodebuild -scheme Pipeline -destination 'platform=macOS' build
cd Pipeline && xcodebuild -scheme Pipeline clean
xcrun simctl list devices
```

## Coding Style & Naming Conventions

- Indentation: 4 spaces; follow Xcode’s Swift formatting.
- Prefer `final` classes, `guard` for early exits, and `private` for implementation details.
- Keep files/folders aligned with feature type: `FooView.swift`, `FooViewModel.swift`, `FooService.swift`.
- Use `// MARK: -` to group sections; keep SwiftUI views small and compose via `Views/Components/`.
- Build screens from `Pipeline/DesignSystem/` (tokens, type scale, button styles, `Icon`), not raw colours, system fonts or SF Symbols. CLAUDE.md has the rules.

## Panel Layout Guardrails (MainView)

- Do not force `NavigationSplitViewVisibility.doubleColumn` in the main app shell. This repeatedly causes the sidebar to start closed, which is a known regression.
- Do not rely on `columnVisibility` toggling (`.automatic`/`.all`) to show and hide details in `MainView`; this can leave an empty right panel and can still collapse the sidebar.
- Prefer explicit layout switching:
  - No selection: use the 2-column split (sidebar + main content).
  - Selection present: use the 3-column split (sidebar + main content + detail panel).
- Do not wrap `selectedApplication` changes in `withAnimation` when opening or closing details on Mac, whether from Pipeline rows, Board cards or Today rows. This causes whole-layout motion ("app shaking") instead of a stable panel reveal.
- Preserve user-facing panel stability: sidebar stays visible by default, main panel resizes predictably, right detail panel opens without shifting the entire shell.

## Testing Guidelines

- Automated tests live in the PipelineKit package (`swift test --package-path PipelineKit`).
- For layout on iPhone or Mac, run the UI tour in `Pipeline/PipelineUITests` and look at its screenshots (commands in CLAUDE.md). It runs on sample data in a throwaway store, ignores saved API keys and leaves system notifications alone. On a real iPhone it skips the steps that would change synced settings.
- The SwiftUI app target has no assertions, so also validate app changes via a quick manual smoke test:
  - Launch app on macOS and an iOS Simulator.
  - Add/edit an application; verify list, filters, and detail view update correctly.
  - For panel/layout changes, verify:
    - Sidebar is visible on initial launch (not force-collapsed).
    - Clicking a Pipeline row or a Board card opens the right detail panel without "shaking" all panels.
    - Closing details returns to the default split view without hiding the sidebar.
  - If touching AI parsing, test with a real key and confirm failures are handled gracefully.

## Commit & Pull Request Guidelines

- Commit messages in this repo are short and action-oriented (e.g., “move files to repo root”); keep them concise and specific.
- PRs should include: summary of user-visible changes and manual test notes (macOS/iOS).
- When adding, removing, or modifying a user-facing feature, update `CHANGELOG.md` in the same change.
- Add changelog entries under `## [Unreleased]` using `Added`, `Changed`, or `Fixed` sections.
- Keep changelog entries grouped by release context: if multiple edits touch the same feature in one release cycle, update the existing bullet instead of appending near-duplicate bullets.
- Prefer compact, feature-level summaries in `## [Unreleased]` (what changed and why) over step-by-step implementation notes.

## Security & Configuration Tips

- Do not commit API keys. The app stores keys in Keychain; configuration is done via in-app Settings.
- iCloud/CloudKit sync is optional; if changing container identifiers, update `Constants.iCloud.containerID` in `PipelineKit/Sources/PipelineKit/Utilities/Constants.swift` and both `Pipeline/Pipeline.CloudKit*.entitlements` files, and document it in the PR.
