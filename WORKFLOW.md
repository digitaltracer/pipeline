# Pipeline Workflow

## What the app does

Pipeline is a SwiftUI app for tracking job applications from first save to final outcome. It lets you:

- add applications manually or by AI parsing from a job URL
- track status, priority, source, platform, compensation, and interview stage
- log interview history and notes per application
- schedule local follow-up reminders
- configure AI providers and models for parsing

The app is local-first. Core data is stored with SwiftData, API keys are stored in Keychain, and preferences/custom lists are stored in UserDefaults.

## Architecture at a glance

```mermaid
flowchart LR
    User["User"] --> UI["SwiftUI Views"]
    UI --> VM["Observable ViewModels"]

    VM --> SD[("SwiftData\nshared store and Discovery store")]
    VM --> UD[("UserDefaults\nappearance, filters, models, custom values")]
    VM --> KC[("Keychain\nprovider API keys")]
    VM --> NS["NotificationService"]
    NS --> UNC[("UNUserNotificationCenter")]

    VM --> AIS["AIServiceProtocol"]
    AIS --> WEB["Fetch Job URL HTML"]
    AIS --> API{{"AI Provider APIs\nOpenAI, Anthropic, Google Gemini, Custom"}}
    API --> AIS
```

Custom is an OpenAI-compatible service at an address the user supplies in Settings > AI providers. Requests to it go through `OpenAIService`, pointed at that address.

Each saved key is an `AIConnection` with its own name, address and model list. `AISetup` gives each `AIJob` (reading, writing, research) a model from one of those keys, plus one stand-in. What a model can do is found by trying it (`AIModelCheck`), when it is chosen or before research first uses it, and never worked out from its name or provider. A feature asks `SettingsViewModel.withAI(for:)` by its `AIUsageFeature`; `AIRouteRunner` tries the job's model, then the stand-in when the failure is the key's, the model's or the service's.

## Startup and shell workflow

### Lifecycle summary

1. `PipelineApp` opens the shared store through `SharedContainer` in PipelineKit:
   - the schema is the one model list in `PipelineKit/Sources/PipelineKit/SharedContainer.swift` (see "Data model relationship")
   - the store file is `Pipeline.store` in the App Group `group.io.github.digitaltracer.pipeline`, so the app, the Safari extension and the native host read the same data
   - before opening, a store left at the old default location is copied into the App Group (`migrateStoreIfNeeded`), and synced settings are pulled in (`SettingsSyncCoordinator`)
   - after opening, three backfills run on every launch: old interview logs become activities, applications without a search cycle get one, and applications are linked to company profiles
2. Cloud sync mode is read from the saved `cloudSyncEnabled` preference:
   - `true`: private CloudKit database with `iCloud.com.pipeline.app`
   - `false`: local-only store
   - changes are applied on next launch
3. `ContentView` loads applications via `@Query` sorted by `updatedAt` descending.
4. `ContentView` opens on Today and renders the platform shell:
   - macOS: `MainView`, a split view with the sidebar, the selected section and, when an application or contact is selected, a detail panel on the right
   - iOS: five sections (Today, Pipeline, Discover, Insights, Toolkit) switched from a dock at the bottom, which also holds the add button (`PhoneDock`). Each section has its own `NavigationStack`. An application is pushed in the section that opened it, so the other sections keep their place.

```mermaid
flowchart TD
    A["App Launch"] --> B["PipelineApp init"]
    B --> C["Create SwiftData schema and ModelContainer"]
    C --> D{"cloudSyncEnabled preference true?"}
    D -->|"Yes"| E["Use private iCloud container"]
    D -->|"No"| F["Use local-only SwiftData store"]
    E --> G["Render ContentView"]
    F --> G
    G --> H{"Platform"}
    H -->|"macOS"| I["MainView: sidebar, section, detail panel"]
    H -->|"iOS"| J["Dock with five sections, one NavigationStack each"]
    J --> K["Application pushed in the section that opened it"]
```

## Core user workflow

### Browse, filter, and inspect

- `ApplicationListViewModel` applies:
  - the status filter picked in Pipeline, in the tabs over the list (`PipelineTabs`)
  - text search on company/role/location
  - the match score filter (all scores, 80 and above, 60 to 79, under 60, not scored, out of date)
  - sort order: match score unless changed; column headings on Mac (company, role, place, stage, added, match), a menu on iPhone (match score, updated, created, company, applied date, priority)
  - grouping by match, stage or company (`sections(for:)`)
- The menus are listed in `PipelineMenus` and drawn by `popMenu` (`DesignSystem/PopMenu.swift`).
- The counts on the tabs are derived on the fly from current in-memory query results.
- Selecting a row in Pipeline or Today, or a card on the Mac Board, opens the application screen (`JobDetailView`). Its tabs are Overview, Activity, Match, People and Docs. Status and priority changes, edit, archive and delete are on this screen.

### Add or edit application

New application is one form (`AddApplicationView`): a job link field, then company, role, location, pay and description, then stage and priority. Pasting a link and tapping Read fills the fields in place. The remaining fields are behind "Source, pay, dates and more". Editing opens the full form (`EditApplicationView`) from the application screen.

`AddEditApplicationViewModel` owns form state and validation for both. On save it:

1. validates required fields and URL/salary rules
2. normalizes URL and auto-detects platform when possible
3. inserts or updates `JobApplication` in SwiftData
4. syncs reminder state via `NotificationService`

```mermaid
flowchart TD
    A["User opens New application"] --> B{"Has a job link"}
    B -->|"Yes"| D["Paste the link and tap Read"]
    D --> E["Read fields fill in place"]
    E --> C["Check or type the fields, set stage and priority"]
    B -->|"No"| C

    C --> H{"Valid"}
    H -->|"No"| I["Footer shows the first problem, Add to pipeline stays disabled"]
    I --> C
    H -->|"Yes"| F["Tap Add to pipeline"]
    F --> J["Create or update JobApplication"]
    J --> K["Save to SwiftData"]
    K --> L["Sync follow-up reminder"]
    L --> M["Dismiss sheet"]
```

## AI parsing workflow

The parsing path is provider-aware and resilient to inconsistent model output.

1. `AIParsingViewModel` refreshes configured providers based on saved API keys.
2. URL is normalized and validated (`http/https` only).
3. The model chosen for reading and scoring is asked with its own key and address (`SettingsViewModel.withAI`). The stand-in is asked next only when the key is rejected or over its limit, or the service or model is unavailable. Any other error, a timeout included, ends the read.
4. Provider service fetches HTML from the job URL, strips markup, truncates content, and sends a strict JSON extraction prompt. The model answers with the fields and the posting's first and last words, not the description itself.
5. `AIResponseParser` repairs/normalizes model output and maps aliases into `ParsedJobData`. `JobPostingText` cuts the description out of the page between those words, so it is the posting's own text; when they aren't found, the whole page text is kept.
6. Every AI request in the app goes through `AIRequestSender`. A 400 or 422 that names the output limit or the temperature is corrected and sent again, at most four times and never with the same body; what worked is remembered per address and model until the app closes. Any other refusal is sent once.
7. When the read finishes, `AddApplicationView` copies the result into the form's view model and marks the fields that were read. The user checks them before saving.

```mermaid
sequenceDiagram
    actor User
    participant ParseView as AIParseFormView
    participant ParseVM as AIParsingViewModel
    participant Settings as SettingsViewModel
    participant Keychain as KeychainService
    participant Service as Provider Service
    participant Site as Job URL
    participant Provider as AI API
    participant Parser as AIResponseParser
    participant Form as AddApplicationView
    participant FormVM as AddEditApplicationViewModel

    User->>ParseView: Paste a link and tap Read
    ParseView->>ParseVM: parseJobURL()
    ParseVM->>Settings: is a reading model set (refreshConfiguration)
    ParseVM->>ParseVM: normalize and validate URL
    ParseVM->>Settings: withAI(for: .jobParsing)
    Settings->>Keychain: key of the reading model, then of the stand-in
    Keychain-->>Settings: routes, in order
    loop each route, until one succeeds
        Settings->>ParseVM: run the read with this route
        ParseVM->>Service: create provider service
        Service->>Site: GET job posting page
        Site-->>Service: HTML content
        Service->>Provider: Structured extraction prompt
        Provider-->>Service: JSON-like output or error
        Service->>Parser: parseJobData(output)
        Parser-->>ParseVM: ParsedJobData
        Note over Settings,ParseVM: next key only after an unauthorized, rate-limit or key-related error
    end
    ParseVM-->>ParseView: parsedData or error
    ParseVM-->>Form: parsedData changed
    Form->>ParseVM: applyToViewModel(formVM)
    ParseVM->>FormVM: Copy company, role, location, salary, description, URL
    Form-->>User: Filled fields marked as read
```

## Share panel workflow (iPhone)

`PipelineShareExtension` is the panel in the share sheet. Its logic is in PipelineKit (`Services/SharePanel/`), where the tests are; the extension only collects what was shared and draws the panel. `PipelineActionExtension` is the same code as "Save to Pipeline" in the list of actions; there the panel fills its sheet.

- **Only the app writes to the store.** The panel writes one folder per capture to the app group (`SharedJobQueue`) and reads the store read-only, closing it at once. If the store can't be opened as it is, such as after an update the app hasn't opened since, the panel only saves.
- **Saved once.** The application takes the capture's id, so `SharedJobIngestor` can stop anywhere and run again.
- **Settings.** An extension can't see the app's settings, so `ContentView` keeps a copy in the app group (`SharePanelSettings`): provider, model, domain, match preferences, theme and app lock. Keys stay in the shared Keychain group.
- **One look at a link.** `SharedPageFetcher` downloads it once. If the site refuses that (403, 429, 999) or sends no text, and at once for LinkedIn, `WebPageReader` loads it in a web view that keeps no cookies and is gone before the AI is asked. A sign-in page counts as unreadable.
- **Screenshots become text.** The panel moves the pictures into the capture's folder and `ScreenshotReader` reads them on the device, one at a time, into the capture's text; then they are deleted. Their order comes from what they share, since Files hands them over newest first. If the panel closes first, the app does this. `TrackedJob.toComplete` decides whether they fill in a job saved in the last day without a description; the panel says so and the ingestor does it.
- **Refused requests are final.** A request the provider refuses is recorded as failed and not sent again.
- **Outages are not failures.** When no answer comes (5xx, 429, no connection), the job waits and is tried again when the app opens, comes to the front or stays open, after a pause that grows from 1 to 15 minutes (`AIRetryState`). There is no limit. A timeout may have been charged for, so three of those end it. First automatic scores follow the same rule.

```mermaid
sequenceDiagram
    actor User
    participant Panel as Share panel
    participant Queue as SharedJobQueue
    participant Reader as SharedJobReader
    participant App as SharedJobCoordinator
    participant Store as SwiftData store

    User->>Panel: Share, then Pipeline
    Panel->>Queue: capture
    alt app lock is on
        Panel-->>User: Saved
    else
        Panel->>Store: resume and tracked links (read-only)
        Panel->>Reader: page or screenshot text, or the link to read
        Reader-->>Panel: details, then score
        Panel->>Queue: reading
        Panel-->>User: company, role, score, gaps
    end
    opt Undo
        Panel->>Queue: undo
    end
    User->>App: opens or unlocks Pipeline
    App->>Queue: captures
    App->>Store: Saved application with its score
    App->>Reader: captures nobody has read
```

## Reminder synchronization workflow

Reminders are local notifications keyed by `followup-<application-id>-...`.

- When application data changes, reminder sync runs for that application.
- When notification settings change, reminder sync runs for all applications.
- Archived items, missing follow-up dates, and past dates clear pending reminders.

```mermaid
flowchart TD
    A["Trigger: save app or change notification settings"] --> B["NotificationService sync"]
    B --> C{"Notifications enabled"}
    C -->|"No"| D["Remove pending reminder notifications"]
    C -->|"Yes"| E{"Application eligible for reminder"}
    E -->|"No"| D
    E -->|"Yes"| F{"Reminder timing"}
    F -->|"Day Before"| G["Schedule 9 AM on day before"]
    F -->|"Morning Of"| H["Schedule 9 AM on follow-up day"]
    F -->|"Both"| I["Schedule both notifications"]
```

## Discover workflow

Discover pulls postings from three kinds of source, recorded as each posting's origin:

- **Board:** the public Greenhouse, Lever, Ashby, Workable and SmartRecruiters boards of watched companies.
- **Search:** the opt-in feeds (Remotive, Remote OK, Hacker News "Who is hiring?" and Adzuna), under pseudo board keys such as `search:remotive`.
- **Alert:** jobs from alert emails the browser extension sends, under keys such as `alert:linkedin`.

The watchlist lives on synced `CompanyProfile` fields, but discovered postings live in a separate on-device store (`DiscoveryContainer`, `Discovery.store`, never synced). Only a saved posting becomes a synced `JobApplication`. Only board postings are pruned when their company is unwatched.

### Discovery run

- `ContentView.refreshAppState` starts `DiscoveryCoordinator.runIfDue` as a separate task after its other steps. The coordinator keeps the in-app parts (the running flag, the Adzuna source from the Keychain, the inbox reload and company suggestions) and hands the run itself to `DiscoveryRunner`, which works from any process.
- The runner reads settings from a `DiscoverySettingsSnapshot` that the app keeps in app-group defaults. The 12-hour throttle and per-source fetch times also live there, so the app and the background runner share one schedule.
- Only one process runs discovery at a time: the runner takes a non-blocking `flock` on `Discovery.lock` next to the shared store and skips the run if another process holds it.
- Fetching and scoring run off the main actor. Store changes are applied on the main actor that owns the discovery context.
- Postings are upserted by `sourceKey` (`<board key>:<posting id>`), so a user's Dismiss or Save survives every refresh. Board postings close after two consecutive misses on complete scans. Search postings close after 21 days unseen or past the profile's maximum age, and alert postings 21 days after they arrive. The same job from a board and a feed is shown once, as the board posting.
- After saving, the runner writes a new store revision to app-group defaults. When the app becomes active and sees a revision it didn't write, it reopens the discovery store and refetches the inbox, so rows written by another process aren't read stale.

```mermaid
sequenceDiagram
    participant Content as ContentView
    participant Coordinator as DiscoveryCoordinator
    participant Runner as DiscoveryRunner
    participant Group as App-group defaults
    participant Shared as Shared store
    participant Service as DiscoveryService
    participant Sources as Board and feed APIs
    participant Local as Discovery store

    Content->>Coordinator: runIfDue() after refresh steps
    Coordinator->>Group: store revision changed by another process?
    opt changed
        Coordinator->>Local: reopen the store and refetch the inbox
    end
    Coordinator->>Runner: run(settings snapshot, Adzuna source if full run)
    Runner->>Group: queued alert hints, last run time
    alt not due and no hints
        Runner-->>Coordinator: not due
    else nothing watched, no feeds, no hints
        Runner-->>Coordinator: nothing to check (coordinator only checks suggestions)
    else another process holds Discovery.lock
        Runner-->>Coordinator: locked, run skipped
    else run
        Runner->>Shared: watched companies and saved discoverySourceKeys
        Runner->>Local: delete board postings of unwatched boards (skipped if the watchlist looks empty)
        Runner->>Service: run(boards, feeds, alert hints, profile, preferences)
        loop up to 4 boards at a time
            Service->>Sources: GET public postings (details only for new or changed SmartRecruiters postings)
            Sources-->>Service: postings (complete or partial)
        end
        loop each due feed
            Service->>Sources: search by target titles
        end
        Service->>Service: filter, eligibility, local score, cross-source dedupe
        Service->>Local: upsert by sourceKey, apply closure rules, save
        Service-->>Runner: summary (new, updated, closed, board and feed errors)
        Runner->>Group: feed fetch times, new store revision, throttle if a fetch succeeded
        Runner->>Group: remove drained hints (only if the save succeeded)
        Runner-->>Coordinator: completed
        Coordinator->>Coordinator: refresh badge and status
        opt this device opted in and a week has passed
            Coordinator->>Coordinator: suggestCompaniesIfDue()
        end
    end
```

### Alert import

The extension reads alert emails the user opens in Gmail. It sends only what the email shows (link, posting ID, title, company, location); the app never fetches alert links.

```mermaid
sequenceDiagram
    actor User
    participant Gmail as content.js in Gmail
    participant Popup as popup.js
    participant Background as background.js
    participant Native as Native host or Safari handler
    participant Hints as PendingDiscoveryHintService (app group)
    participant Coordinator as DiscoveryCoordinator
    participant Runner as DiscoveryRunner

    User->>Popup: open the extension on an alert email
    Popup->>Gmail: extractJobData
    Gmail->>Gmail: find LinkedIn, Naukri or Indeed job links, dedupe by ID
    Gmail-->>Popup: jobAlert (N jobs)
    User->>Popup: Send to Pipeline Discover
    Popup->>Background: importJobAlert
    Background->>Native: alert-import (after the Chrome origin check)
    Native->>Hints: validate and enqueue, dedupe by source key, cap 500
    Hints-->>Popup: queued count, or an error when the queue is full
    Note over Coordinator: next app activation or run
    Coordinator->>Runner: runIfDue()
    Runner->>Hints: load hints
    Runner->>Runner: add as alert postings with no description
    Runner->>Hints: remove them after the store save succeeds
```

### Background runner (macOS)

An opt-in LaunchAgent (`io.github.digitaltracer.pipeline.discovery`, registered with `SMAppService` from Settings) starts the embedded native host every two hours while the user is logged in. The shared 12-hour throttle decides whether a run actually fetches.

```mermaid
sequenceDiagram
    participant Launchd as launchd
    participant Host as PipelineNativeHost --discovery-run
    participant Runner as DiscoveryRunner.runHeadless
    participant Group as App-group defaults
    participant Stores as Shared store (no CloudKit) and Discovery store
    participant App as Pipeline app

    Launchd->>Host: StartInterval 7200
    Host->>Host: route on arguments before the Chrome origin check
    Host->>Runner: runHeadless()
    Runner->>Group: settings snapshot (fails if the app never wrote one)
    Runner->>Stores: open
    Runner->>Runner: same run as in the app (boards, keyless feeds, alert hints) under Discovery.lock
    Note over Runner: never Adzuna, AI or the Keychain
    Runner->>Group: new store revision, throttle
    Runner-->>Host: outcome
    Host->>Host: one summary line on stderr, exit 0 (non-zero only on failure)
    Note over App: later, on activation
    App->>Group: store revision differs, reopen the discovery store and refetch
```

### Save

`DiscoverySaveService` creates the application the same way the native host saves browser captures. The posting is marked saved only after the application is persisted. The inbox also hides any posting whose `sourceKey` an application already has, so a save on another device hides it here once the application syncs, and any posting whose canonical URL matches an application's job URL, so an alert job saved through the extension disappears too. A saved alert posting has only the fields the email showed and no description.

```mermaid
sequenceDiagram
    actor User
    participant Inbox as DiscoverView
    participant Save as DiscoverySaveService
    participant Shared as Shared store
    participant Coordinator as DiscoveryCoordinator
    participant Local as Discovery store

    User->>Inbox: Save posting
    Inbox->>Save: save(job, companyID)
    Save->>Shared: application with the same discoverySourceKey?
    alt already saved
        Shared-->>Save: existing application
        Save-->>Inbox: existing application
        Inbox->>Coordinator: markSaved(job, applicationID)
        Coordinator->>Local: state = saved
    else duplicate check matches
        Save-->>Inbox: possible duplicate, nothing created
        Inbox-->>User: Open existing, Save anyway or Cancel
    else new posting
        Save->>Shared: insert Saved JobApplication with full description, URL and source key
        Save->>Shared: link company, sync checklist, seed timeline, save
        Save-->>Inbox: new application
        Inbox->>Coordinator: markSaved(job, applicationID)
        Coordinator->>Local: state = saved
        Note over Shared: Job match scoring picks up the new application as usual
    end
```

## Assistant import workflow

An assistant (Claude, Gemini, ChatGPT) reads email, calendar invites or a job page with its own connectors and sends Pipeline a "Pipeline import v1": a JSON document with a source (`kind`, `ref`, optional `url`) and a list of items (`application`, `status`, `interview`, `contact`, `activity`, `followUp`, `task`, `offer`). The format is in `integrations/pipeline-import-skill/pipeline-import.schema.json`. Every route ends in `PipelineImportService` (PipelineKit) inside the running app, on the main context. Nothing writes to the store from another process.

The engine works in three steps:

1. **Check.** `PipelineImportDecoder` reads the document strictly. Unknown fields, bad enums, dates and lengths are refused, each with a message that names the field. Dates are local time.
2. **Plan.** Each item is matched to an application: an application ID, then the exact job URL, then a contact's email, then company and role, then company alone when only one application there is still open. Anything else is unmatched. An interview within two hours of one already on the application counts as the same one. An item already applied from the same source is skipped, using its `PipelineImportReceipt`.
3. **Apply.** Changes go through the services a change by hand uses: the status change rules (timeline entry, checklist, follow-up cadence), company linking and the first timeline entry of a new application. Each applied item writes a `PipelineImportReceipt` (source key, item type, origin, application ID, summary, time), which syncs, so the Mac and the iPhone skip the same items. Timeline entries the import adds carry `importOrigin` and read "Via assistant". Back in the app, `PipelineImportCoordinator.finishApplying` runs the reminder, Google Calendar and task-reminder work.

Imports that need a person wait in `PendingPipelineImportService`, a list in the shared app group with a count and size limit, until the review screen shows them. Settings › Claude lists the last 50 receipts, newest first, each opening its application.

### Through the connector (Mac)

Claude Desktop, Claude Code, Codex or Gemini CLI start the bundled helper, `Pipeline.app/Contents/Helpers/pipeline-mcp` (`Pipeline/PipelineMCP`), which speaks MCP over standard input and output. The protocol code is the `PipelineMCPCore` target in the PipelineKit package. The helper sends each tool call as one JSON line over a Unix socket in the app group container (`PipelineBridgeSocket`). The app listens only while "Connect to Claude" is on (`ClaudeConnectorService`), the socket is readable by its owner only, and each peer's user ID is checked. While app lock is on and Pipeline is locked, every call except the status check is refused.

Read tools (`pipeline_overview`, `find_applications`, `get_application`, `find_contacts`) answer from the store. `preview_import` runs check and plan. `submit_import` applies new jobs, contacts, notes, tasks and follow-up dates at once, and sends status changes, interviews, offers and unmatched items to the review screen.

```mermaid
sequenceDiagram
    actor User
    participant Assistant as Claude Desktop or Claude Code
    participant Helper as pipeline-mcp helper
    participant Socket as App group socket
    participant Connector as ClaudeConnectorService
    participant Router as ClaudeBridgeRouter
    participant Engine as PipelineImportService
    participant Store as Shared store
    participant Waiting as PendingPipelineImportService
    participant Review as Review screen

    User->>Assistant: "Go through my Gmail from this week and update Pipeline"
    Assistant->>Assistant: read mail with its own Gmail connector
    Assistant->>Helper: tools/call find_applications
    Helper->>Socket: {"method": "applications.find"}
    alt Pipeline not running
        Helper->>Helper: open -g Pipeline, wait up to 8 s for the socket
    end
    Socket->>Connector: line from a peer with the same user ID
    Connector->>Router: route on the main actor
    alt app locked
        Router-->>Helper: error "locked"
    else
        Router->>Store: query applications
        Router-->>Helper: matches with IDs
    end
    Assistant->>Helper: tools/call submit_import (Pipeline import v1)
    Helper->>Socket: {"method": "import.submit"}
    Socket->>Router: request
    Router->>Engine: check and plan
    Engine-->>Router: planned items
    Router->>Engine: apply items that need no review
    Engine->>Store: save changes and receipts
    Router->>Waiting: queue status, interview, offer and unmatched items
    Router-->>Helper: saved, skipped as already applied, waiting for review
    Helper-->>Assistant: tool result
    Waiting-->>Review: shown when Pipeline is next in front
    User->>Review: check items, change a match, Apply
    Review->>Engine: apply ticked items
    Engine->>Store: save changes and receipts
```

### Paste, file or link (every assistant, Mac and iPhone)

The Claude Skill (exported from Settings › Claude) and the plain-text instructions for Gemini and ChatGPT are built from `integrations/pipeline-import-skill/` into `Pipeline/Resources/AssistantKit/` by `scripts/build_assistant_kit.sh`. With them the assistant prints an import as a code block, saves a `.pipelineimport` file, or builds a `pipeline://import` link. These routes can't read Pipeline first, so every item goes through the review screen.

```mermaid
sequenceDiagram
    actor User
    participant Assistant as claude.ai, Gemini or ChatGPT
    participant App as Pipeline
    participant Coordinator as PipelineImportCoordinator
    participant Review as Review screen
    participant Engine as PipelineImportService
    participant Store as Shared store

    User->>Assistant: "Read this recruiter email for Pipeline"
    Assistant-->>User: Pipeline import (code block, .pipelineimport file or link)
    alt paste
        User->>App: Paste import (Shift-Cmd-V on Mac; paste button on iPhone)
        App->>Review: text from the clipboard, JSON found inside any surrounding text
    else file or link
        User->>App: open the file or tap the link
        App->>Coordinator: open(url)
        Coordinator->>Review: import text, or a message saying why it can't be read
    end
    Review->>Engine: check and plan
    Engine-->>Review: matches, changes, evidence lines, problems
    User->>Review: untick items, change a match, Apply
    Review->>Coordinator: apply(ticked items)
    Coordinator->>Engine: apply
    Engine->>Store: save changes and receipts
    Coordinator->>Coordinator: finishApplying: reminders, calendar, task reminders
```

## Data model relationship

The shared store's schema is the model list in `SharedContainer` (`PipelineKit/Sources/PipelineKit/SharedContainer.swift`). The models are in `PipelineKit/Sources/PipelineKit/Models/`. The diagram shows the main ones. Solid lines are SwiftData relationships. Dotted lines are links kept as a stored ID, with no relationship.

```mermaid
erDiagram
    JOB_SEARCH_CYCLE |o--o{ JOB_APPLICATION : groups
    JOB_SEARCH_CYCLE |o--o{ SEARCH_GOAL : "has goals"
    COMPANY_PROFILE |o--o{ JOB_APPLICATION : "employer of"

    JOB_APPLICATION ||--o{ APPLICATION_ACTIVITY : "timeline"
    APPLICATION_ACTIVITY ||--o| INTERVIEW_DEBRIEF : "interview debrief"
    APPLICATION_ACTIVITY ||--o| REJECTION_LOG : "rejection log"
    JOB_APPLICATION ||--o{ APPLICATION_CONTACT_LINK : has
    CONTACT ||--o{ APPLICATION_CONTACT_LINK : has
    CONTACT |o--o{ APPLICATION_ACTIVITY : "took part in"
    JOB_APPLICATION ||--o{ APPLICATION_TASK : has
    JOB_APPLICATION ||--o{ FOLLOW_UP_STEP : has

    JOB_APPLICATION ||--o{ RESUME_JOB_SNAPSHOT : "tailored resumes"
    RESUME_MASTER_REVISION |o..o{ RESUME_JOB_SNAPSHOT : "tailored from"
    JOB_APPLICATION ||--o| JOB_MATCH_ASSESSMENT : "match score"
    RESUME_MASTER_REVISION |o..o{ JOB_MATCH_ASSESSMENT : "scored against"

    JOB_APPLICATION |o--o{ PREP_PLAN : "prep plans"
    RESUME_MASTER_REVISION |o..o{ PREP_PLAN : "gaps measured against"
    PREP_PLAN ||--o{ PREP_REQUIREMENT : has
    PREP_REQUIREMENT ||--o{ PREP_STEP : has

    WEEKLY_DIGEST_SNAPSHOT ||--o{ WEEKLY_DIGEST_INSIGHT : has
    WEEKLY_DIGEST_SNAPSHOT ||--o{ WEEKLY_DIGEST_ACTION_ITEM : has

    JOB_APPLICATION |o..o{ AI_USAGE_RECORD : "AI calls for"
    JOB_APPLICATION |o..o| DISCOVERED_JOB : "saved from"
    COMPANY_PROFILE |o..o{ DISCOVERED_JOB : "watched board of"

    JOB_APPLICATION {
        UUID id
        string companyName
        string role
        string location
        string statusRawValue
        string priorityRawValue
        string sourceRawValue
        string platformRawValue
        string interviewStageRawValue
        int salaryMin
        int salaryMax
        date appliedDate
        date nextFollowUpDate
        string discoverySourceKey
        date createdAt
        date updatedAt
    }

    APPLICATION_ACTIVITY {
        UUID id
        string kindRawValue
        string interviewStageRawValue
        date occurredAt
        int rating
        string notes
    }

    DISCOVERED_JOB {
        string sourceKey
        string stateRawValue
        int localScore
        UUID watchedCompanyID
        UUID savedApplicationID
    }
```

What the diagram leaves out or simplifies:

- **Interviews.** An interview is an activity of kind interview, with its stage, time and rating. The other activity kinds are email, call, text, note, status change and follow-up. `InterviewLog` is the older interview model. It stays in the schema so its rows can be turned into activities at launch.
- **Per application.** Also checklist suggestions, attachments (files, links and notes), one cover letter draft, an ATS assessment with its scan runs, referral attempts and Google Calendar import records.
- **Per company.** Research snapshots with their sources and salary snapshots. Company aliases and dismissed alias suggestions are kept by name.
- **Interview learning.** A debrief has question entries. `InterviewLearningSnapshot` and `RejectionLearningSnapshot` hold the summaries built from debriefs and rejection logs. `InterviewBriefSnapshot` holds the brief made before an interview, linked by application and activity ID.
- **Network.** A LinkedIn import batch has imported connections. A connection can link to a contact and has referral attempts.
- **Offers.** A comparison worksheet has factors, and each factor has values that point at an application by ID.
- **Google Calendar.** The connected account, its calendar subscriptions, import records and the links between interviews and calendar events. All of it syncs, but the sign-in stays in each device's Keychain: a device is connected when its own saved sign-in matches the synced account (`GoogleCalendarConnection`). `GoogleCalendarDuplicateMerger` folds rows that two devices made before iCloud caught up into the oldest one, and never changes anything at Google.
- **AI spend.** `AIUsageRecord` is one row per AI call, with feature, provider, model, the saved key's name and last four characters, tokens and cost. `AIModelRate` holds the price per model.
- **Imports.** `PipelineImportReceipt` is one row per applied import item, keyed by source and item, with the application ID as a stored ID (see "Assistant import workflow").
- **Discovery.** `DiscoveredJob` and `DiscoveryBoardScanState` are in the separate `Discovery.store` (see "Discover workflow"), not in the shared store. A saved posting and its application point at each other by ID and source key.

## Settings and persistence behavior

- `SettingsViewModel` persists:
  - appearance mode
  - saved AI keys' names, addresses and model lists, and the model for each job (`AISetupStore`, on this device only)
  - notification switches and reminder timing
- `CustomValuesStore` persists custom statuses, sources, and interview stages.
- A key's model list is refreshed when it is over a day old and the AI providers pane opens, or from the key's menu.
- API keys are never stored in UserDefaults; only in Keychain.

## Platform UX differences

- **macOS**
  - the sidebar lists Today, Pipeline, Discover and Insights, then the Toolkit tools (Resume, Prep, Contacts, Compare offers) and Settings (`SidebarView`)
  - Pipeline shows applications as rows, or as the Board with a column per stage, where dragging a card changes its stage
  - an application opens in a detail panel on the right
  - New application (Cmd+N) and edit are sheets; Settings is its own window (Cmd+,)
- **iOS**
  - a dock at the bottom switches between Today, Pipeline, Discover, Insights and Toolkit and holds the add button; each section keeps its own `NavigationStack`
  - Pipeline shows applications as rows; an application is pushed in the section that opened it
  - New application and edit are sheets
  - Toolkit lists the tools and the settings panes, each pushed in the Toolkit stack; a pane opened from another screen, such as AI settings from the new application form, comes up as a sheet
