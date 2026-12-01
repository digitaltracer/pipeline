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

Custom is an OpenAI-compatible service at a domain the user supplies in Settings > AI provider. Requests to it go through `OpenAIService`, pointed at that domain.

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
  - the status filter picked in Pipeline, on the flow bar or the chips under it (`PipelineFilters`)
  - text search on company/role/location
  - the match score filter (all scores, 80 and above, 60 to 79, under 60, not scored, out of date)
  - sort order (updated, created, company, applied date, priority, match score)
- Sort and the match score filter are set in the Sort and filter sheet on iPhone and in the menus beside the search field on Mac.
- The counts on the flow bar and chips are derived on the fly from current in-memory query results.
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
3. The saved API keys for the parse provider are loaded from Keychain and tried in order, primary first (`SettingsViewModel.withAPIKeyWaterfall`). The parse provider is the selected provider, or the first provider with a key when the selected one has none. The next key is tried only after an unauthorized, rate-limit or key-related API error. Any other error ends the read.
4. Provider service fetches HTML from the job URL, strips markup, truncates content, and sends a strict JSON extraction prompt.
5. `AIResponseParser` repairs/normalizes model output and maps aliases into `ParsedJobData`.
6. When the read finishes, `AddApplicationView` copies the result into the form's view model and marks the fields that were read. The user checks them before saving.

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
    ParseVM->>Settings: which providers have keys (refreshConfiguration)
    ParseVM->>ParseVM: normalize and validate URL
    ParseVM->>Settings: withAPIKeyWaterfall(parseProvider)
    Settings->>Keychain: getAPIKeys(parseProvider)
    Keychain-->>Settings: saved keys, primary first
    loop each key, until one succeeds
        Settings->>ParseVM: run the read with this key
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
- **Google Calendar.** The connected account, its calendar subscriptions, import records and the links between interviews and calendar events.
- **AI spend.** `AIUsageRecord` is one row per AI call, with feature, provider, model, tokens and cost. `AIModelRate` holds the price per model.
- **Discovery.** `DiscoveredJob` and `DiscoveryBoardScanState` are in the separate `Discovery.store` (see "Discover workflow"), not in the shared store. A saved posting and its application point at each other by ID and source key.

## Settings and persistence behavior

- `SettingsViewModel` persists:
  - appearance mode
  - selected AI provider/model
  - fetched model catalogs per provider (with refresh timestamps)
  - notification switches and reminder timing
- `CustomValuesStore` persists custom statuses, sources, and interview stages.
- Model catalogs are refreshed from provider APIs when needed or on manual refresh.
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
