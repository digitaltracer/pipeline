# Recover Dark Theme Style + LinkedIn CSV Import Optimization

## Context

The user's previous laptop built Pipeline v0.85 on 2026-03-29 but died before the changes were pushed; the repo is stuck at v0.6 (Mar 25) plus recent recovery commits. Two concrete losses are confirmed:

1. **Dark Theme Style picker**: the installed app's Appearance settings has a second section titled "Dark Theme Style — Choose the color palette used in dark mode" with four cards — **Cool Blue** (default, blue-tinted dark), **Warm Neutral** (warm charcoal grays), **Deep Ocean** (deep saturated blue-black), **True Dark** (near-black OLED). The repo only has Light/Dark/System. No trace of the picker, no palette abstraction, nothing in Constants.swift.
2. **LinkedIn CSV import freeze**: the installed app imports thousands of LinkedIn contacts without freezing. In the repo, `LinkedInCSVImportService` is `@MainActor`, parses + inserts row-by-row on the main thread with a single `context.save()` at the end, and the caller dispatches it on the main actor. `ContactsListView` compounds the pain — `ContactCardView` reads `contact.linkedApplications.count` (triggers a relationship traversal + sort) on every render, and `ContactsListViewModel.filterContacts` re-scans + re-sorts the full list on every keystroke.

Scope confirmed with the user: include progress + cancel UI for the importer, and include list-render optimizations in this pass.

---

## Part 1 — Dark Theme Style

### Model

Add `DarkThemeStyle.swift` next to `AppearanceMode.swift`:

- `PipelineKit/Sources/PipelineKit/Settings/DarkThemeStyle.swift` — `public enum DarkThemeStyle: String, CaseIterable, Identifiable, Sendable { case coolBlue, warmNeutral, deepOcean, trueDark }` with `displayName`, `description` (subtitle text from the screenshot), and a `palette: DarkThemePalette` computed property.
- `PipelineKit/Sources/PipelineKit/Settings/DarkThemePalette.swift` — `public struct DarkThemePalette: Sendable` with one RGB field per semantic color that currently branches on `scheme == .dark` in `DesignSystem.Colors`. Fields (match the 14 cases in `Pipeline/Utilities/Constants.swift:36-149`): `primary`, `windowGradientTop`, `windowGradientBottom`, `sidebarBackground`, `contentBackground`, `surface`, `surfaceElevated`, `inputBackground`, `stroke`, `divider`, `shadow` (opacity baked in), `placeholder`, `destructive`, `glassBackground`, `glassBorder`, `glassShadow`. Provide four static palettes — `.coolBlue` is the existing RGB values verbatim; the other three shift hue/saturation/lightness:
  - **Warm Neutral** — neutral gray (~HSL 30°, low saturation), charcoal base around `RGB(0.10, 0.095, 0.085)`
  - **Deep Ocean** — saturated blue-black, base around `RGB(0.04, 0.06, 0.12)` (HSL 220°, 50% sat)
  - **True Dark** — near-pure black OLED, base around `RGB(0.02, 0.02, 0.025)`, surfaces `RGB(0.06, 0.06, 0.07)`

### Routing colors through the palette

The simplest minimal-risk change: keep `DesignSystem.Colors` function signatures unchanged (they still take `ColorScheme`) and add a static current-style property that the dark branch consults.

- `Pipeline/Utilities/Constants.swift:36` — replace each dark-branch literal with `DarkThemeStyle.current.palette.<field>`. Add `static var current: DarkThemeStyle` on `DesignSystem` (actually on the enum itself — `DarkThemeStyle.current` read from `UserDefaults.standard` via a lazy static, updated via a `setCurrent(_:)` helper that both assigns and broadcasts via `objectWillChange`-free manual signal since this is not `@Observable`).
- To force SwiftUI to re-render when the palette changes without scanning every view: route through `SettingsViewModel` instead. The cleanest path is to extend `SettingsViewModel` with `var darkThemeStyle: DarkThemeStyle` (pattern mirrors `appearanceMode` at `Pipeline/ViewModels/SettingsViewModel.swift:63-67`) and have its `didSet` call `DarkThemeStyle.setCurrent(newValue)`. `SettingsViewModel` is `@Observable` and is already held in `@State` at the app root, so any view that reads `DesignSystem.Colors.*` after `colorScheme` changes will re-render naturally when the VM property changes if we also pass the VM's `darkThemeStyle` into a computed `palette` where the view reads colors. **Simpler mechanic that actually invalidates SwiftUI**: add a `@AppStorage("darkThemeStyle")` read to a new env-value `\.darkThemePalette` and have `DesignSystem.Colors` functions accept an optional palette override. Avoid — too invasive across hundreds of call sites.

Picked approach (lowest blast radius):

1. Add `DarkThemeStyle.current` backed by `UserDefaults.standard` key `"darkThemeStyle"`.
2. In `Pipeline/Utilities/Constants.swift`, read `DarkThemeStyle.current.palette.<field>` inside each dark branch.
3. In `PipelineApp.swift` (or `ContentView.swift:127` right next to `preferredColorScheme`), attach `.id(settingsViewModel.darkThemeStyle)` (or a hash of it) so a palette change forces the root view hierarchy to rebuild. This is the pragmatic fix — the user switches dark style only from Settings, so a one-shot root re-render is fine.
4. On app launch, `SettingsViewModel.init` seeds `DarkThemeStyle.setCurrent(...)` from UserDefaults before any views render.

### Settings UI

Extend `Pipeline/Views/Settings/AppearanceSettingsView.swift`:

- Add a new `struct DarkThemeStyleSection: View` below `AppearanceSettingsContent`. Uses the same `SettingsFormSectionCard` wrapper (title "Dark Theme Style", subtitle "Choose the color palette used in dark mode.", icon `"moon.stars.fill"`).
- Inside the card, render a 2-column `LazyVGrid` of `DarkThemeStyleCard` views (matching the screenshot's 2×2 layout).
- `DarkThemeStyleCard` mirrors `ThemeCard` (lines 46-110): each card's preview is a small mockup with sidebar strip + title bar + accent line, tinted with that style's palette so the user sees the actual colors. Selected state uses the existing 2px accent stroke overlay.
- Add the section to both `AppearanceSettingsView.body` (macOS, line 7-15) and any iOS equivalent paths that currently render `AppearanceSettingsContent`.

### Files touched

- **New**: `PipelineKit/Sources/PipelineKit/Settings/DarkThemeStyle.swift`, `PipelineKit/Sources/PipelineKit/Settings/DarkThemePalette.swift`
- **Modified**:
  - `Pipeline/Utilities/Constants.swift:36-149` — swap dark literals for palette lookups
  - `Pipeline/ViewModels/SettingsViewModel.swift:24-67` — add storage key + observable property for `darkThemeStyle`
  - `Pipeline/Views/Settings/AppearanceSettingsView.swift` — add `DarkThemeStyleSection` + `DarkThemeStyleCard`
  - `Pipeline/PipelineApp.swift` or `Pipeline/ContentView.swift:127` — `.id(settingsViewModel.darkThemeStyle)` on the root split view

---

## Part 2 — LinkedIn CSV import: unfreeze + progress + cancel

### Service rewrite

Rewrite `PipelineKit/Sources/PipelineKit/Services/LinkedInCSVImportService.swift`:

- **Drop `@MainActor`** from the class (line 43). Parsing (`CSVParser.parse`) and candidate construction are pure, no SwiftData — they can run on a background task.
- **Split the pipeline** into three phases:
  1. `parse(csv:)` — pure function returning `[[String]]` (already exists, stays pure; move out of main-actor isolation).
  2. `makeCandidates(rows:headerMap:)` — pure, returns `[ImportedConnectionCandidate]`. Runs on the background task.
  3. `persist(candidates:sourceFileName:container:progress:cancellation:)` — the only phase that touches SwiftData. Uses a **background `ModelContext`** created from the app's `ModelContainer` (passed in from the caller) rather than the main-actor `@Environment(\.modelContext)`.
- **Batch saves** — call `try context.save()` every N candidates (N=200) and `await Task.yield()` between batches so the UI thread stays responsive even though persistence is on a background context.
- **Progress + cancel**:
  - Add `struct LinkedInCSVImportProgress: Sendable { var processed: Int; var total: Int }`.
  - New public API:
    ```swift
    public func importFile(
        at url: URL,
        container: ModelContainer,
        progress: (@Sendable (LinkedInCSVImportProgress) -> Void)? = nil
    ) async throws -> LinkedInCSVImportResult
    ```
    Internally uses `Task.checkCancellation()` after each batch save so the caller can cancel by cancelling the `Task`.
- **Keep existing sync signature** `importFile(at:into:)` + `importCSVString(_:sourceFileName:into:)` as a deprecated thin wrapper that calls the new path synchronously on the current context — preserves the single existing test site (`PipelineKit/Tests/PipelineKitTests/NetworkReferralTrackerTests.swift`) without requiring test rewrites. Mark with `@available(*, deprecated, message: "Use async importFile(at:container:progress:)")`.

### Background ModelContext pattern

SwiftData background contexts from a CloudKit-backed `ModelContainer` work like:

```swift
let context = ModelContext(container)
context.autosaveEnabled = false
// mutate, then save()
```

Objects created in the background context are not visible to main-actor `@Query` subscribers until `context.save()` commits. This is exactly what we want — the grid stays responsive while rows land in batches. CloudKit picks up changes via the normal mirroring.

### Call site — progress + cancel UI

Update `PipelineKit/Sources/PipelineKit/Views/GoogleCalendarIntegrationViews.swift:306-320`:

- Extend the existing `busyMessage` pattern (lines 376-390, 1092-1109) with two new `@State` properties on the enclosing view: `importProgress: LinkedInCSVImportProgress?` and `importTask: Task<Void, Never>?`.
- Rewrite the `fileImporter` success branch to spawn a detached `Task { ... }` (not `@MainActor`), store it in `importTask`, and hop back to the main actor to mutate `importProgress` from the progress callback.
- Replace the simple `ProgressView()` spinner in the `busyMessage` HStack with a `ProgressView(value:total:)` determinate bar plus `"Imported \(processed) of \(total)"` caption and a `Button("Cancel") { importTask?.cancel() }`.
- Adjust `runTask` if we want a shared helper for progress tasks; otherwise keep `runTask` for the other callers and inline this one.

Wiring the `ModelContainer` into the call site: the view has `@Environment(\.modelContext)` but SwiftUI exposes the container via `modelContext.container`. That property is the right source for the background context.

### ContactsListView render perf (scope expansion)

`Pipeline/Views/Contacts/ContactsListView.swift` + `Pipeline/ViewModels/ContactsListViewModel.swift`:

1. **Cache `linkedApplications.count`**: in `ContactCardView` (line 117), reading `contact.linkedApplications` triggers a relationship traversal + the computed sort in `PipelineKit/Sources/PipelineKit/Models/Contact.swift:68-75` on every render. Introduce a lightweight row struct: `struct ContactRow: Identifiable { let contact: Contact; let linkedCount: Int; let initials: String; let displayCompanyName: String }`. Build this array once in `filterContacts` and pass it to the grid. `ContactCardView` takes `row: ContactRow` instead of `Contact`.
2. **Debounce search**: `ContactsListViewModel.searchText` fires a filter on every keystroke. Add a `debouncedSearchText` property updated via a `.task(id: searchText) { try? await Task.sleep(for: .milliseconds(150)); debouncedSearchText = searchText }` pattern from the view. Filter + sort keys off `debouncedSearchText`.
3. **Sort once, not per render**: the sort in `filterContacts` (lines 22-29) already runs once per filter call — fine. But today the view re-invokes `filterContacts(contacts)` every body evaluation. Gate it via `@State` cached result keyed on `(contacts.count, debouncedSearchText, contacts.map(\.updatedAt).max())` or via a computed-once `.task(id:)`.

### Files touched

- **Modified**:
  - `PipelineKit/Sources/PipelineKit/Services/LinkedInCSVImportService.swift` — drop `@MainActor`, add async API with progress/cancellation, split phases, background context + batched saves
  - `PipelineKit/Sources/PipelineKit/Views/GoogleCalendarIntegrationViews.swift:306-320, 376-390, 1092-1109` — progress + cancel UI, detached import Task
  - `Pipeline/Views/Contacts/ContactsListView.swift` — consume `ContactRow` instead of `Contact` in cards
  - `Pipeline/ViewModels/ContactsListViewModel.swift` — produce `[ContactRow]`, debounce search
  - `PipelineKit/Tests/PipelineKitTests/NetworkReferralTrackerTests.swift` — either keep using the deprecated sync wrapper or migrate one test to the async API

---

## Verification

### Dark Theme Style

1. Build macOS target in Xcode (`Cmd+R`) on Sonoma+.
2. Open Settings → Appearance. Verify the new "Dark Theme Style" section appears below the Light/Dark/System picker, matches the screenshot layout (2×2 card grid).
3. With appearance set to Dark, click each of the four cards. Verify the main window's sidebar, content area, card surfaces, and input fields shift hue/tint accordingly, no SwiftUI rebuild crash.
4. Quit and relaunch the app — the previously selected style persists (UserDefaults `"darkThemeStyle"`).
5. With appearance set to Light, the Dark Theme Style section should still be visible but selecting variants should have no visible effect until the user switches to Dark or System-at-night.
6. Run `swift test --package-path PipelineKit` to confirm no PipelineKit tests broke.

### LinkedIn CSV import

1. Grab a large LinkedIn `Connections.csv` (if the user doesn't have one handy, generate a synthetic 5,000-row CSV — a small helper in the test target is fine).
2. Settings → Integrations → LinkedIn → Import CSV.
3. Verify during import: the progress bar moves with "Imported N of M" text, the **main window stays responsive** (can scroll the Applications grid, switch sidebar filters), and the Cancel button interrupts within ~1 second.
4. After completion, verify `contacts` count matches `M - skipped - errors`, and that re-importing the same file produces `updatedCount == M` and `importedCount == 0` (dedup still works).
5. Open the Contacts tab — the grid should render smoothly with 5,000 rows (no multi-second hang), typing in search should not stutter (debounce), and scrolling should hit 60fps on M-series hardware.
6. Run `swift test --package-path PipelineKit --filter NetworkReferralTrackerTests` to confirm the import still works via the sync wrapper.

### Cross-cutting

- `git diff --stat` should show changes isolated to the files listed above; no stray formatter churn in unrelated files.
- Build iOS simulator target too — `AppearanceSettingsView` is shared, and `@MainActor` removal on the import service is platform-neutral.
