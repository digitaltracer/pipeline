# Save Settings, Integrations & Import Data

## Context

Today Pipeline syncs SwiftData models across devices via CloudKit, but two gaps remain:

1. **UserDefaults settings are local-only.** Theme, AI provider choice, weekly digest schedule, analytics currency, hidden statuses, onboarding flags, and user-added custom values (statuses/sources/interview stages) live in `UserDefaults.standard` and never leave the device.
2. **No portable backup exists.** The only exporter is `OfferComparisonExportService` (PDF, macOS-only). Users who disable iCloud sync, want a point-in-time snapshot, or need to restore after accidental deletion have nothing.

**User's decision:** build **both** cross-device settings sync **and** a manual backup/restore file. **Keychain secrets (AI API keys, Google OAuth tokens) are explicitly excluded** from both — user re-enters them after restore/on a new device.

**Key insight:** SwiftData + CloudKit already replicates every `@Model` (job applications, interviews, LinkedIn imports, aliases, dismissed suggestions, Google Calendar account metadata, etc.). So the backup file's job is primarily: (a) disaster recovery if CloudKit data is deleted/corrupted, (b) snapshots before risky actions, (c) takeout/archival, (d) cross-device transfer for users who disabled cloud sync.

---

## Feature 1 — Settings Sync via `NSUbiquitousKeyValueStore`

### Why KVS over a SwiftData singleton

- **Entitlement is already wired on both platforms** (verified: `Pipeline/Pipeline.CloudKit.entitlements` and `Pipeline/Pipeline.CloudKit.iOS.entitlements` both contain `com.apple.developer.ubiquity-kvstore-identifier`).
- Zero schema migration risk — the SwiftData schema stays untouched, avoiding the class of issues already handled in `SharedContainer.migrateStoreIfNeeded`.
- Last-writer-wins per key is exactly what settings need.
- Payload is small — stays well under the 1 MB KVS ceiling **provided** the provider-model cache dictionaries stay local (see allowlist).
- Graceful degrade when not signed into iCloud: KVS no-ops locally, app keeps working.

### Sync allowlist (source of truth: new `Constants.Sync.syncableUserDefaultsKeys`)

**Sync:** `appearanceMode`, `darkThemeStyle`, `lightThemeStyle`, `selectedAIProvider`, `selectedAIModel`, `customModelsByProviderID`, `notificationsEnabled`, `reminderTiming`, `weeklyDigestNotificationsEnabled`, `weeklyDigestWeekday/Hour/Minute`, `applyQueueDailyTarget`, `applyQueueNotificationHour/Minute`, `analyticsBaseCurrency`, `jobMatchPreferredCurrency`, `jobMatchPreferredSalaryMinText`, `jobMatchPreferredSalaryMaxText`, `jobMatchAllowedWorkModes`, `jobMatchPreferredLocations`, `hiddenStatusesInAllApplications`, `hasCompletedOnboarding`, `onboardingGuidanceMuted`, `onboardingLastSeenVersion`, `customApplicationStatuses`, `customSources`, `customInterviewStages`.

**Stay local:** `cachedModelsByProviderID` (per-device cache, can balloon), `modelRefreshTimestampsByProviderID` (paired with cache), `cloudSyncEnabled` / `cloudSyncStartupError` (the knob *for* sync and a device diagnostic — syncing creates a loop/footgun), `appLockEnabled` (biometric enrollment is per-device), `SharedContainer.migrationCompleted` (internal).

### Mirror layer: new `SettingsSyncCoordinator`

New file: `Pipeline/Services/SettingsSyncCoordinator.swift`. `@MainActor` singleton, instantiated in `PipelineApp` **before** `SettingsViewModel` so startup pull completes before the view model reads defaults.

**Responsibilities:**

1. **Startup sync.** On init: call `NSUbiquitousKeyValueStore.default.synchronize()`. For each allowlisted key:
   - KVS has value, Defaults does not → copy KVS → Defaults (new device inherits cloud state).
   - Defaults has value, KVS does not → push Defaults → KVS (migration path for already-shipped users, so device A doesn't lose their theme when device B installs the new version).
   - Both have values → last-write-wins via KVS timestamp (native behavior).
2. **Local → cloud.** Expose `setSyncable(_:forKey:)` / `setSyncableInt` / `setSyncableBool` / etc. Writes through to **both** `UserDefaults.standard` **and** `NSUbiquitousKeyValueStore.default`. Compare-and-skip on the KVS side to avoid loops.
3. **Cloud → local.** Observe `NSUbiquitousKeyValueStore.didChangeExternallyNotification`. On fire: inspect `NSUbiquitousKeyValueStoreChangedKeysKey`, write each allowlisted changed key into `UserDefaults.standard`, post a single `Notification.Name.settingsDidChangeRemotely` event.
4. **Reactivity.** `SettingsViewModel`, `OnboardingStore`, and `CustomValuesStore` subscribe to `.settingsDidChangeRemotely` and **re-read their allowlisted fields** from `UserDefaults.standard` (which updates `@Observable` properties and triggers SwiftUI view refresh).

**Coexistence:** `SettingsViewModel` currently mirrors notification keys to the app-group `sharedDefaults` for widgets/extensions — this mirror stays untouched. KVS push is additive.

### Files modified (Feature 1)

- **New** `Pipeline/Services/SettingsSyncCoordinator.swift`
- `Pipeline/ViewModels/SettingsViewModel.swift` — wrap `UserDefaults.standard.set(...)` in allowlisted `didSet` blocks with `SettingsSyncCoordinator.shared.setSyncable(...)`. Subscribe to `.settingsDidChangeRemotely` on init, rehydrate allowlisted fields. ~30 mechanical touches.
- `Pipeline/ViewModels/OnboardingStore.swift` — same treatment for its three `didSet` blocks.
- `Pipeline/Utilities/Constants.swift` — route `CustomValuesStore` writes through the coordinator. Add `Constants.Sync.syncableUserDefaultsKeys: Set<String>` as the single source of truth (used by both the coordinator and the backup service).
- `Pipeline/PipelineApp.swift` — instantiate coordinator before `SettingsViewModel` and trigger startup sync.

---

## Feature 2 — Backup & Restore File

### Format: `.pipelinebackup` (zip)

Zip over single-JSON because attachments (currently in iCloud container under `Applications/<id>/Attachments`, model type `ApplicationAttachment`) will plausibly want inclusion in a v2 — choosing zip now avoids a future format break.

**No external zip dependency.** Use `FileManager`'s `zipItem(at:to:)` / `unzipItem(at:to:)` (deployment targets macOS 14 / iOS 17 both support it). If that turns out to not work on a `FileWrapper` basis at implementation time, fall back to `AppleArchive`.

### Zip entries

- `manifest.json` — `formatVersion: 1`, `schemaHash`, `appVersion`, `appBuild`, ISO8601 `exportedAt`, `deviceName`, `platform`, per-model `counts`, `excludes` list (keychain, googleCalendarTokens, aiApiKeys, cachedModelsByProviderID).
- `settings.json` — the `Constants.Sync.syncableUserDefaultsKeys` allowlist. Explicitly excludes `cloudSyncEnabled`/`cloudSyncStartupError` (don't force-toggle sync on target device) and `appLockEnabled` (can't restore biometric state).
- `models.json` — one object keyed by model name, each value is an array of DTOs. Relationships serialize as foreign-key UUIDs (flat file). Parents ordered before children so importer resolves refs in one pass.
- `attachments/` — empty in v1; reserved for v2 `<application-uuid>/<filename>` payloads.

### DTO layer: new `Pipeline/Services/BackupDTOs.swift`

One `Codable` struct per `@Model` (~40 types in `PipelineKit/Sources/PipelineKit/Models/`). Hand-written — no SwiftUI or SwiftData imports — so the backup schema is auditable in one file. Plus `BackupEnvelope { manifest, settings, models }`.

Don't try to make `@Model` classes themselves `Codable`; SwiftData + `Codable` is fraught and a dedicated DTO is cleaner for field exclusions anyway.

### Import semantics

**Default: merge-by-UUID (upsert).** All models already have stable `UUID id` — lookup by id, overwrite scalar fields, re-resolve relationship UUIDs, or insert if missing. Records deleted on-device but present in the backup get re-inserted (intentional for disaster recovery).

**"Replace All" option** — behind a red destructive confirm (user must type "Replace"). Wipe-then-merge. Warn that CloudKit will then propagate this state to other devices.

**Two-phase flow:**
1. **Preview.** Read `manifest.json` only. Show "Backup from 2026-04-20, 42 applications, 12 interviews. App version 1.2 → current 1.3. Continue?"
2. **Apply.** Merge (or wipe-then-merge) the models, then UserDefaults, then post `.settingsDidChangeRemotely` to refresh live view models.

**Schema mismatch:** `formatVersion > current` → refuse with upgrade prompt. `formatVersion < current` → run registered migration adapter (empty in v1; `BackupMigration` protocol scaffolded for future version bumps). `schemaHash` differs but `formatVersion` matches → soft-warn; missing fields become nil / default.

**Excluded models** (reconstructible, noisy, or derived): TBD per-pass over the full model list. Starting candidates: `AIUsageRecord`, transient scan results. **Recommendation: include everything by default** — SwiftData syncs them anyway, so excluding them creates asymmetry between "backup" and "CloudKit state".

### UI: new `BackupRestoreSettingsView`

Add `.backupRestore` case to `SettingsCategory` in `Pipeline/Views/Settings/SettingsView.swift`:
- Label: "Backup & Restore"
- Icon: `externaldrive.badge.timemachine` or `archivebox.fill`
- Subtitle: "Export a snapshot for disaster recovery or migration"

macOS nav rail picks it up from `SettingsCategory.allCases`; iOS root list needs the corresponding entry.

New view `BackupRestoreSettingsView` (split into `View` + `Content` following the existing `SyncSettingsView` / `SyncSettingsContent` pattern in `SettingsView.swift`):
- **Export Backup…** — `.fileExporter` with `UTType(filenameExtension: "pipelinebackup")`. Progress modal (yield between model batches, cancellable via `Task.cancel()`).
- **Import Backup…** — `.fileImporter` → preview dialog → apply with per-model `ImportSummary` (inserted / updated / skipped counts).
- **What's included?** disclosure — explains exclusions.
- When `cloudSyncEnabled == false`, show a prominent callout: "iCloud Sync is off — the backup file is the only way to transfer your data between devices."

**Privacy copy (in UI):**
> "Backups do not include your API keys or Google Calendar sign-in. After restoring, re-enter your AI provider keys and reconnect Google Calendar in Integrations."

### Files modified (Feature 2)

- **New** `Pipeline/Services/BackupService.swift` — `exportBackup(from:defaults:)`, `previewBackup(at:)`, `importBackup(at:mode:into:defaults:)`. `@MainActor` orchestrator, accepts `ModelContext` as parameter.
- **New** `Pipeline/Services/BackupDTOs.swift` — Codable mirrors of each `@Model` + `BackupEnvelope`.
- **New** `Pipeline/Views/Settings/BackupRestoreSettingsView.swift`
- `Pipeline/Views/Settings/SettingsView.swift` — add `.backupRestore` case; thread into selection switch and iOS list.
- `Pipeline/Utilities/Constants.swift` — add `Constants.Backup.fileExtension = "pipelinebackup"`, `Constants.Backup.currentFormatVersion = 1`.

**Not touched:** `PipelineKit/Sources/PipelineKit/SharedContainer.swift` (no schema change), any `@Model` file (backup uses DTOs), Keychain services (policy is "don't reach for them," not "filter them").

---

## Phased Implementation

Ship **Feature 1 (settings sync) first.** Smaller change, higher-frequency user win, and defining the sync allowlist first clarifies exactly what `settings.json` in the backup should contain.

**Phase 1 — Settings sync** (~1–1.5 days)
1. Define `Constants.Sync.syncableUserDefaultsKeys`.
2. Build `SettingsSyncCoordinator` (startup sync, write-throughs, remote-change observer, fan-out notification).
3. Wire into `PipelineApp` before `SettingsViewModel`.
4. Refactor `SettingsViewModel`, `OnboardingStore`, `CustomValuesStore` to use the coordinator.
5. (Optional) Add a "Settings sync — last sync <timestamp>" row to the existing Sync settings panel.

**Phase 2 — Backup / restore** (~2.5–3 days)
1. Settle on zip approach via a short spike (`FileManager.zipItem` vs. `AppleArchive`).
2. Write `BackupDTOs` — one struct per `@Model`.
3. Implement `BackupService.exportBackup` (tmp dir → zip → return URL).
4. Implement `BackupService.previewBackup` (manifest-only read).
5. Implement `BackupService.importBackup` (two-pass: parents, then relationship wiring).
6. Build `BackupRestoreSettingsView` with `.fileExporter` / `.fileImporter`, progress, preview dialog, destructive confirm.
7. Wire `.backupRestore` into `SettingsView` / iOS list.

**Phase 3 — Hardening**
1. Schema-hash generation at build time from the `SharedContainer` model list.
2. Golden-file test: export → wipe → import → zero diff.
3. Large-dataset test: 5000 applications, tune batch yield size.
4. `BackupMigration` protocol scaffolding for future schema drift (empty in v1).

---

## Critical files

**Modified:**
- `Pipeline/ViewModels/SettingsViewModel.swift`
- `Pipeline/ViewModels/OnboardingStore.swift`
- `Pipeline/Utilities/Constants.swift`
- `Pipeline/Views/Settings/SettingsView.swift`
- `Pipeline/PipelineApp.swift`

**New:**
- `Pipeline/Services/SettingsSyncCoordinator.swift`
- `Pipeline/Services/BackupService.swift`
- `Pipeline/Services/BackupDTOs.swift`
- `Pipeline/Views/Settings/BackupRestoreSettingsView.swift`

**Existing code to reuse:**
- `SettingsCategory` pattern in `Pipeline/Views/Settings/SettingsView.swift` (just add a case).
- `SyncSettingsView` / `SyncSettingsContent` split pattern — mirror for `BackupRestoreSettingsView`.
- `SharedContainer.makeModelContainer` — read the model list from here for the backup's model enumeration (keeps the two in lockstep).
- App-group `sharedDefaults` mirror already in `SettingsViewModel` — leave untouched; KVS is additive.

---

## Verification

Requires two devices signed into the same iCloud account (or Mac + iOS Simulator).

**Settings sync:**
- Change `darkThemeStyle` on Mac → appears on iPhone within ~15s.
- Add a custom AI model on iPhone → appears in Mac provider picker.
- Toggle `weeklyDigestNotificationsEnabled` → propagates.
- Confirm `cachedModelsByProviderID` does **not** propagate (breakpoint/log).
- Toggle `appLockEnabled` on Mac → confirm iPhone is unaffected.
- Sign out of iCloud on one device → confirm settings still work locally, no crash.

**Backup export:**
- Export on Mac. `unzip -l` the `.pipelinebackup`:
  - `manifest.json` present, `formatVersion: 1`, counts match Settings → Stats.
  - No entries matching `keychain*`, `apiKey*`, `oauth*`, `token*`.
  - `settings.json` excludes `cachedModelsByProviderID`, `modelRefreshTimestampsByProviderID`.
  - `models.json` keys include `CompanyAlias`, `DismissedAliasSuggestion`, `NetworkImportBatch`, `ImportedNetworkConnection`.

**Backup import (fresh device / simulator reset):**
- Reset simulator, reinstall app, skip onboarding, import backup.
- Verify: JobApplications, InterviewLogs, LinkedIn batches, dismissed alias suggestions (regression-sensitive per recent commits), appearance settings, digest schedule.
- Verify: AI provider is selected but **no API key present** — user re-enters.
- Verify: Google Calendar shows disconnected (token in Keychain, not model).

**Merge vs. Replace:**
- On a device with existing data, import a backup containing an *older* version of the same UUID. Merge mode: backup overwrites newer (documented semantic). Replace All: destructive dialog is the only path, type "Replace" to confirm.

**CloudKit OFF path (primary value prop of backup file):**
- Disable `cloudSyncEnabled`, change on device A → confirm device B does NOT see it. Export on A, import on B → change now visible.

**Failure modes:**
- Truncated zip → import rejects with human-readable error.
- `formatVersion: 999` → import refuses with "upgrade Pipeline to open this backup".
- Import while mid-CloudKit-sync → no duplicates (stable UUIDs → upserts collapse).

---

## Open questions (non-blocking)

1. **Zip implementation** — `FileManager.zipItem` vs. `AppleArchive`. 1-hour spike before Phase 2 step 1.
2. **Settings-sync kill switch** — a user-facing "Sync preferences via iCloud" toggle, separate from the existing `cloudSyncEnabled` (which controls SwiftData). Not required for v1.
3. **Derived models in backup** — include `AIUsageRecord`, scan/snapshot types? Recommendation: include by default for symmetry with CloudKit state; decide per-model in Phase 2 step 2.
