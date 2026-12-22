# Plan: Claude reads the mess, Pipeline gets clean records

9 December 2026.

## Status

Phase 1 built on 9 December 2026, not committed. The import format, its strict reader, matching, planning, applying and receipts are in PipelineKit with 24 tests. All 369 PipelineKit tests pass, and the Mac and iPhone simulator builds succeed. Nothing in the app uses the engine yet; that starts in phase 2.

On 21 December 2026 timeline entries got a marker for imports. Each entry an import adds, including the status change and follow-up entries the app records itself, stores the import's origin. The timeline's date line then ends with "Via assistant". It has 2 new tests (371 PipelineKit tests pass), the Mac and iPhone simulator builds succeed, and the iPhone application walk in the UI tour shows the label on a seeded interview. Not seen on the Mac.

Release step, owed by the owner: deploy the new receipt record type and the new marker field on timeline entries to the production CloudKit schema. CloudKit adds them to the development schema only when a debug build with iCloud sync first uploads one. Receipts exist only after an import is applied, so this is done after phase 2: apply one import in a debug build with sync on, check both changes in CloudKit Console under the development schema, then deploy the schema changes to production. It can't be undone. This Mac has no CloudKit management token, so it isn't done from here.

On 21 December 2026 phases 2 to 5 were built in parallel by four agents and put together, not committed. Checked together: 380 PipelineKit tests plus 18 connector tests pass, the Mac and iPhone simulator builds succeed, the built Mac app carries the `pipeline-mcp` helper (signed, app group entitlement) and the assistant kit, and the iPhone tour walks for the review screen and Settings › Claude pass with their screenshots looked at.

- Phase 2: the review screen, Paste Import (Edit menu, Shift-Command-V on Mac; a Paste button on Today and a row in Add Application on iPhone), `.pipelineimport` files, `pipeline://import?d=` links up to 24 KB (not advertised), and the waiting list opening by itself. Kept separate from the browser-capture list.
- Phase 3: the Skill in `integrations/pipeline-import-skill/` with a schema, eight examples and a reference file; `scripts/build_assistant_kit.sh` builds the zip and the Gemini and ChatGPT text into the app. A trial with the Claude command-line tool on 20 fictional job emails decoded 20 of 20.
- Phase 4: the `PipelineMCPCore` library, the `pipeline-mcp` helper in Contents/Helpers, the socket in the app group container, and the router with the app lock refusal. Claude Code run headless against a debug copy on the in-memory sample store read Pipeline and submitted an import.
- Phase 5: Settings › Claude (connect switch, setup copies for Claude Desktop, Claude Code, Codex and Gemini CLI, Add to Claude Desktop with a backup, Skill export, Gemini and ChatGPT instructions, recent changes), README, WORKFLOW and CHANGELOG.

Checked on the Mac on 21 December 2026, with the owner approving UI automation: two new Mac tour walks pass. One covers the review sheet: the waiting list, review, a picked match, the result, an import with problems, and Paste Import over an open application. The other covers Settings › Claude with the connector off and on. Their screenshots were looked at. The walks found that Escape over the review sheet closed the application behind it. Fixed: the main window's Escape handler now leaves Escape to any sheet in front. A run with the test copy locked on sample data confirmed the connector refuses every call with "Pipeline is locked". After a Touch ID unlock the same call returned the overview. Pipeline locks again as soon as it stops being the frontmost app, so a check has to run while it stays in front.

Not checked yet:
- The helper starting the app when it isn't running. Doing it live would open a debug copy on the real data.
- The real-assistant trials: claude.ai with the Gmail connector, the Claude iPhone app, the Gemini app.
- The Gemini and ChatGPT instructions are about 14 KB; ChatGPT project instructions may cap near 8,000 characters, so ChatGPT users may need to attach the file instead.
- A Developer ID or notarized build, for a macOS prompt about access to the app group.
- Choosing another application for an item that was already applied from the same source keeps it "already applied"; the review screen hides Change for those items.

This plan covers two ways in: a local MCP server for Claude Desktop and Claude Code (option 1), and pasted or opened import files with a Claude Skill for every other assistant (option 2). A hosted server for claude.ai, the phone apps and cloud schedules (option 3) and Apple Shortcuts (option 4) are left out on purpose. See "Not in this plan".

## Goal

Pipeline should stop reading raw text such as recruiter emails, calendar invites and job pages wherever an assistant can do it better. Claude, Gemini or ChatGPT already reach Gmail, Google Calendar, Drive and the open Chrome tab through their own connectors. The assistant reads the source, turns it into records Pipeline understands, and sends them in. Pipeline checks each record, matches it to the right application and saves it through its own rules, so the timeline, checklist and reminders stay correct.

Pipeline's own AI features are not affected. This plan is about getting data in.

What the user gets:

- In Claude Desktop: "Go through my Gmail from this week and update Pipeline." Claude finds the Acme reply, moves Acme to Interviewing, logs the phone screen on Thursday at 3 pm, adds the recruiter as a contact and sets a follow-up date.
- In Claude Desktop with Chrome: "Add the job I have open." Claude reads the tab and saves the job with salary, location and deadline filled in.
- On claude.ai, in the Claude or Gemini phone app, or in ChatGPT: the assistant writes a Pipeline import block. The user copies it, or opens it as a file, and Pipeline shows what it is about to change. One tap applies it.

## What happens today

- Jobs come in three ways. The user pastes a URL, and Pipeline fetches the page and asks its AI provider to parse it. The Chrome or Safari extension captures a page and the parse happens the same way. Or the user types the job in by hand. Captures wait in a shared list until reviewed.
- Interviews come from Google Calendar import, which matches events to applications with heuristics.
- Nothing reads email. A recruiter reply turns into a status change, an interview, a contact and a note only if the user types each one.
- The `pipeline://` scheme opens an application or its interview prep, and opens the capture review list. It cannot carry data.
- The Chrome helper bundled in the app writes to the store directly from its own process. It has to repeat by hand the work the app does when it creates an application: company linking, contact, checklist and first timeline entry.

## Design

### One import format for both options

Both options carry the same versioned JSON document, "Pipeline import v1". The MCP write tool takes it as its input schema. The paste and file routes carry it as text. The Skill teaches it.

An import is a source and a list of items:

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c2f0a9b1e4d7aa", "url": null, "receivedAt": "2026-12-08T10:42" },
  "items": [
    { "type": "status", "match": { "company": "Acme", "role": "Senior iOS Engineer" },
      "status": "interviewing", "occurredAt": "2026-12-08", "evidence": "We'd love to set up a call with the team" },
    { "type": "interview", "match": { "company": "Acme" },
      "stage": "phoneScreen", "scheduledAt": "2026-12-11T15:00", "durationMinutes": 30, "with": ["Priya Shah"] },
    { "type": "contact", "match": { "company": "Acme" },
      "fullName": "Priya Shah", "email": "priya@acme.com", "title": "Technical Recruiter", "role": "recruiter" }
  ]
}
```

Item types for v1:

| Type | What it does |
|---|---|
| `application` | Add a job, or fill in empty fields on the matched one: company, role, location, job URL, description, salary range and currency, platform, source, posted date, deadline, apply queue. |
| `status` | Change status through the app's status change rules: saved, applied, interviewing, offered, rejected, archived, or a custom status. |
| `interview` | Add an interview: stage, time, duration, who with, link or place, notes. |
| `contact` | Add or update a person and link them to the application: name, email, title, LinkedIn URL, role (recruiter, hiring manager, interviewer, referrer, other). |
| `activity` | Log an email, call, text or note with a date, subject and short summary, and link it to a contact. |
| `followUp` | Set or clear the next follow-up date. |
| `task` | Add a task with an optional due date. |
| `offer` | Fill in offer details: base, bonus, equity, paid time off, remote policy. |

Rules the format follows:

- **Dates are local time,** as `2026-12-11` or `2026-12-11T15:00`. Serenity's connector uses the same convention, and models get it right far more often than they get time zones right.
- **Matching uses keys a model can see in the source,** never Pipeline's internal ids. The keys are job URL, company and role, or a contact's email. The MCP route may also pass an application id it got from a read tool.
- **Every import names its source,** such as a Gmail message id or a page URL. Pipeline keeps a receipt for each applied item, keyed by source and item, so running "check my inbox" twice does not log anything twice.
- **Status, interview and offer items carry an `evidence` line** quoted from the source. The review screen shows it, so a wrong reading is easy to spot.
- **Email bodies are not stored.** An `activity` keeps the subject and the assistant's summary. The activity model already has a field for a full body snapshot, but filling it is off by default.
- **There is no delete.** Archiving is a status.
- **Unknown fields are refused, not dropped.** The error names the field, so the assistant can fix it and resend.

### The import engine in PipelineKit

One new service in PipelineKit applies an import inside the app's own process, on the main context. It has three steps:

1. **Check.** Decode the document, check versions, enums, dates and lengths, and collect every problem with a readable message.
2. **Plan.** Match each item to an application and say what would change, without saving. Matching tries these in order:
   - an application id, when given;
   - the job URL, exactly;
   - a contact's email that is already linked to an application;
   - company and role, ignoring case, using the existing duplicate check;
   - company alone, only if exactly one application at that company is still open.

   Anything else is "unmatched", and the review screen asks the user. An interview within two hours of one already linked from Google Calendar is reported as "already on your calendar import" instead of being added twice.
3. **Apply.** Save through the services the app already uses, so the result is the same as a change made by hand:
   - the status change rules, which record the timeline entry, sync the checklist and set follow-up cadence;
   - company linking;
   - first timeline entry for a new application.

   Then write the receipts. Back in the app, run the same reminder sync the application screen runs after a change.

Both options deliver the import to the running app. Neither writes to the store from another process, so iCloud upload, reminders and the app lock behave the same as for any other change.

Receipts are a new SwiftData model holding the source ref, item type, application id and time applied. It is registered in the shared schema, with enum values stored as raw strings. Because it syncs, the Mac and the iPhone skip the same items.

### The review screen

Option 2 always shows it. Option 1 shows it only for items that need a person (see Decisions). It lists each item with its match, what will change, and the evidence line. The user can:

- change the matched application;
- untick an item;
- apply all.

Items waiting for review are queued in the shared app group, the same way browser captures wait today, with a count limit and a size limit. The capture review list may be able to grow into this screen instead of adding a second list. Decide when building it.

## Option 1: local MCP server

### How it works

This follows Serenity's connector:

1. Claude Desktop, Claude Code, Codex, Gemini CLI or Cursor starts a small helper bundled in the app at `Pipeline.app/Contents/Helpers/pipeline-mcp`. The helper speaks MCP over standard input and output.
2. The helper sends each tool call as one line of JSON over a Unix socket to the running Mac app.
3. The app runs the call on the main actor through the import engine and the read queries.
4. If the app is not running, the helper starts it in the background with `open -g -b io.github.digitaltracer.pipeline` and waits up to eight seconds for the socket.

The Mac app is sandboxed and Serenity's is not, which changes three things:

- **Where the socket lives.** It goes in the app group container, where both the app and the helper (which has the app group entitlement, like the Chrome helper) can reach it. With a typical username the path is about 89 bytes of the 103 allowed. The app shortens the file name or binds by a relative path when a long username would go over.
- **One-click setup.** A sandboxed app cannot write Claude Desktop's config file. Settings instead offers:
  - "Copy for Claude Desktop" (the JSON entry);
  - "Copy for Claude Code" (`claude mcp add --scope user pipeline -- "<helper path>"`);
  - the same for Codex and Gemini CLI;
  - "Add to Claude Desktop…", which asks the user once to pick Claude's settings folder and keeps a security-scoped bookmark. The file is backed up before each change, as Serenity does.
- **Who may connect.** The socket file is readable by the owner only, and the app checks each peer's user id. The app does not open the socket at all until "Connect to Claude" is turned on in Settings.

The helper is a new executable target, not a fourth mode of the Chrome helper. The Chrome helper's launch logic is built around Chrome's origin checks, and Claude's settings show the command path, so a plainly named helper reads better. The MCP protocol code is a new dependency-free target in the PipelineKit package, so its tests run with `swift test`. It is ported from Serenity's server, which already speaks the current stateless protocol and the older handshake.

### Tools

Reads. Each is read-only and safe to repeat.

| Tool | Returns |
|---|---|
| `pipeline_overview` | Counts per status, interviews in the next 7 days, follow-ups due, size of the apply queue, items waiting for review. |
| `find_applications` | Matches for text, company, status or job URL, with ids, company, role, status and last activity. |
| `get_application` | One application: fields, contacts, upcoming interviews, open tasks, the last 20 timeline entries. |
| `find_contacts` | People by name, email or company, with their linked applications. |

Writes.

| Tool | Does |
|---|---|
| `preview_import` | Runs check and plan on an import and returns the matches and changes without saving. |
| `submit_import` | Runs check, plan and apply. Returns what was saved, what was skipped as already applied, and what is waiting for review in Pipeline. |

Having one write tool that takes the shared format keeps option 1 and option 2 identical. It also means the Skill's examples work unchanged in both. The tool descriptions tell the model to call `find_applications` before sending a `status` or `interview` item.

Prompts, which show as slash commands in Claude Desktop and Claude Code:

- `check-inbox`: scan job-related mail since a date and send updates.
- `add-this-job`: save the job in the open Chrome tab.
- `catch-up`: what changed and what is due this week.

The server's instructions say what Pipeline is, the date convention, that nothing can be deleted, and that changes appear in Pipeline and sync.

### In the app

- **Settings › Claude:**
  - the "Connect to Claude" switch, off by default;
  - the setup buttons above;
  - a list of the last 50 changes made through Claude, read from the receipts, each opening its application.
- **App lock:** while it is locked, every tool except a status check returns "Pipeline is locked. Unlock it on this Mac first."
- **Timeline entries** added through an import are marked as coming from Claude.

## Option 2: paste, file or link, with a Skill

### How it works

The assistant writes a Pipeline import. It reaches the app in one of three ways, most reliable first:

1. **Paste.** The assistant prints the import in a code block. The user copies it and uses "Paste import" in Pipeline. On the Mac that is in the Pipeline menu with ⇧⌘V. On iPhone it is a system paste button on Today and in Add, which avoids the paste permission prompt. Pipeline finds the JSON even with text around it, using the JSON extractor the AI layer already has.
2. **File.** On claude.ai or in Claude Desktop, where Claude can run code, it saves a `.pipelineimport` file. Pipeline registers that file type on Mac and iPhone, so double-clicking it, or "Open in Pipeline" from the share sheet or Files, brings up the review screen. This suits long job descriptions.
3. **Link.** A `pipeline://import?d=<base64url JSON>` link. Only small imports fit. A model cannot reliably base64-encode text in its head, so the Skill builds links only when it can run code. Whether the Claude and Gemini apps let a `pipeline://` link be tapped needs checking before this route is offered at all.

Option 2 always shows the review screen. It cannot read Pipeline first, so all matching happens on Pipeline's side.

### The Skill and its copies

- The Skill lives in the repo at `integrations/pipeline-import-skill/`. It holds:
  - `SKILL.md` with when to use it and how to read emails, invites and job pages into items;
  - the JSON schema;
  - worked examples: a recruiter reply, a rejection, an interview invite, an offer email, a job page.

  It works in claude.ai (uploaded as a zip), Claude Desktop and Claude Code. When the MCP server is connected, the Skill says to use `submit_import` instead of printing the block.
- A plain-text version of the same instructions works as a Gemini Gem or as ChatGPT project instructions. Settings › Claude offers:
  - "Export Claude Skill…", which saves the zip;
  - "Copy instructions for Gemini or ChatGPT".

  Both are generated from the same files at build time, so they cannot drift.
- The schema file is also what the PipelineKit tests decode against, so the format and the Skill fail together.

## Phases

1. **Format and engine.** Medium. Done. Import format types, check, plan and apply, receipts model, matching, calendar overlap, tests. PipelineKit only.
2. **Review screen and paste or file import.** Medium. The review screen on Mac and iPhone, "Paste import", the `.pipelineimport` file type, the shared waiting list. This is the first point where real assistant output can be tried.
3. **Skill and instruction copies.** Small. Write the Skill, export it from Settings, try it on claude.ai with the Gmail connector, in the Claude iPhone app and in the Gemini app on ten real job emails. Fix the format before anything depends on it.
4. **MCP helper and socket.** Medium to large. Helper target embedded in Helpers and signed, the protocol core ported from Serenity, the app-side socket and router, read tools, `preview_import` and `submit_import`, prompts.
5. **Settings and docs.** Small. Settings › Claude (switch, setup, recent changes), app lock refusal, links if the check passes, README, WORKFLOW diagram, CHANGELOG under Unreleased as one bullet per feature.

Phases 1 to 3 already give option 2 on every assistant, phone included. Phase 4 adds the two-way Mac route.

## Checks

- **PipelineKit tests:**
  - decoding every example in the Skill;
  - refusing unknown fields with named errors;
  - each matching rule and the unmatched case;
  - a second run of the same import applying nothing;
  - a status item producing the same timeline and checklist result as a manual status change;
  - the calendar overlap;
  - socket path length for long usernames;
  - the MCP protocol tests ported from Serenity.
- **UI tour:** new steps for the review screen and Paste import on iPhone and Mac, light and dark, with screenshots looked at.
- **End to end by hand:**
  - Claude Desktop with the Gmail connector and the helper: "check my inbox" against a mailbox with known job emails;
  - Claude Code with the helper;
  - claude.ai with the Skill: paste and file;
  - the Claude iPhone app and the Gemini app: paste;
  - the app closed when Claude calls a tool;
  - the app locked;
  - "Connect to Claude" off.

## Decisions

Owner approved the suggested answers on 9 December 2026:

1. **On the MCP route,** new saved jobs, notes, contacts, tasks and follow-up dates apply at once. Status changes, interviews, offers and anything unmatched wait in the review screen.
2. **Sources first:** recruiter email, calendar invites and job pages. LinkedIn messages come later.
3. **Email bodies are never stored,** only the subject and the assistant's summary.
4. **Whether the capture list and the import review become one screen** is decided when building phase 2.

Made while building phase 1:

- The source kind is `email`, not `gmail`, so Outlook and other mail fit too. The kinds are email, calendar, web, linkedin and other.
- Status, interview and offer items are refused without an `evidence` line.
- A date-only value is placed at noon for events and at 9 am for follow-ups and task due dates. A value with `Z` or an offset is read as that instant.
- Matching by company alone is used only when the role given doesn't match exactly and one application at that company is still open. Company names are compared with the same clean-up the company profiles use, so "Acme Inc." matches "Acme".
- An interview within two hours of any interview already on the application, from Google Calendar or added by hand, counts as the same interview.
- An application item fills in empty fields only. An offer in another currency is refused when the application already has money figures in its own currency.
- An item is applied once per source. The receipt key comes from the type and the match keys, not from the wording, so a second read of the same email that words the summary differently is still recognised.
- Timeline entries an import adds are marked "Via assistant", not "from Claude". The same import format comes from Gemini and ChatGPT too. The stored value is the route the import arrived by (assistant, paste, file or link), so a later screen can be more specific.
- The CHANGELOG entry waits for phase 2, when you can first import something.

## Not in this plan

- A hosted MCP server or inbox, needed for writes without a tap from claude.ai, the phone apps, the Claude in Chrome side panel, and scheduled agents that run in the cloud.
- App Intents and Shortcuts.
- Deleting anything through Claude.
- Attachments and résumé files.
- An interactive card inside Claude Desktop.
- Removing today's URL fetch and parse, which stays as the fallback when the user pastes a link into Pipeline directly.

Locators:
- Serenity's connector:
  - MCP server: `~/personal/serenity-mac/SerenityMCP/Core/SerenityMCPServer.swift`
  - Socket client: `SerenityMCP/Core/SerenityBridgeClient.swift`
  - App side: `Serenity/macOS/ClaudeBridgeServer.swift`, `Serenity/Shared/Integrations/ClaudeBridgeRouter.swift`
  - Setup: `Serenity/macOS/ClaudeDesktopInstaller.swift`
  - Tests: `SerenityTests/SerenityMCPTests.swift`
- Pipeline:
  - Status change rules: `PipelineKit/Sources/PipelineKit/Services/ApplicationStatusTransitionService.swift`
  - Duplicate check: `PipelineKit/Sources/PipelineKit/Services/DuplicateDetectionService.swift`
  - Capture waiting list: `PipelineKit/Sources/PipelineKit/Services/PendingJobImportService.swift`
  - Links: `PipelineKit/Sources/PipelineKit/Services/PipelineDeepLinkService.swift`, `Pipeline/PipelineApp.swift:104`
  - JSON extractor: `PipelineKit/Sources/PipelineKit/Services/AI/AIJSONObjectExtractor.swift`
  - How the Chrome helper saves today: `Pipeline/PipelineNativeHost/NativeMessageHandler.swift:205`
  - Shared schema: `PipelineKit/Sources/PipelineKit/SharedContainer.swift`
  - Sandbox entitlements: `Pipeline/Pipeline.CloudKit.entitlements`
