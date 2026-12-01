# Plan: iPhone app, custom AI domain, role prep

30 November 2026.

## Status

Built by 30 November 2026, not committed:

- iPhone phase A, make it usable. Done, and extended after a UI tour showed more screens running off the edge: Dashboard, Cost Center, the Resume header and an empty tab bar in Add Application.
- iPhone phase C, sync while open. Done.
- Custom AI domain. Done.
- Role prep phase 1, the core, and phase 2, the screens. Done.
- A UI tour that walks the iPhone app on sample data and saves a screenshot per screen. It is how the screens below were checked.

Dropped:

- iPhone phase B as first planned. Getting a browser page into the app is not worth the friction on a phone. A share extension that hands over only a link is still possible and is not built.

Not built yet:

- iPhone phase D, parity items.
- Role prep phase 3, extras.

Checked: 331 PipelineKit tests pass, 29 of them new. The Mac and iPhone simulator builds succeed. The UI tour passes in the iPhone 17 Pro simulator and on a physical iPhone 11. Its screenshots show every section, the Prep list, a finished plan, a plan in review, the new-plan form and the prep plan opened from an application. The simulator run also covers onboarding and the Custom provider settings. The first device run crashed opening the Dashboard with a stack overflow that the simulator never showed. The Dashboard now builds each section in its own call.

Not checked: no real AI call has run through the two new prompts or a custom domain. The Mac app has not been launched, since it would open the real data store.

--- | --- | --- |
| iPhone app | Partly. It compiles and launches, but the first screen is unusable on a phone and several features are Mac only. | Small to make it usable, medium for capture and sync, large for full parity |
| Custom AI domain | No. Only OpenAI, Anthropic and Gemini at their fixed addresses. | Small to medium |
| Role prep from a job URL | Partly. The app can fetch a posting, score it against the resume and list up to eight gaps. Nothing turns gaps into a study plan. | Large |

How I checked. I built the app for the iPhone simulator and launched it. I read the AI layer, the resume and job-match code, and the Serenity Mac AI client. A read-only audit agent swept the app for Mac-only code. I spot-checked its launch screen, Face ID, sheet sizing and appearance claims. The rest of its file references I did not re-verify line by line.

---

## 1. iPhone app

### What happens today

The one app target already lists iPhone and iPad as supported, and the shared package declares iOS 17. A simulator build succeeds. On launch the app runs in a letterboxed box with black bars above and below, and the onboarding tour is laid out in two desktop columns that run off the right edge. A new user cannot get past that screen comfortably.

Past onboarding, iPhone has its own navigation. It is a single stack with a menu to switch screens, and detail, contacts and settings open as sheets. Add, edit, interview log, tasks, debriefs and the dashboard have phone forms. Notifications, clipboard, app lock and previews have iOS code paths.

What is broken or missing on iPhone:

1. No launch screen entry in the app's property list. That is what causes the letterboxing.
2. No Face ID usage text. iOS kills an app that asks for Face ID without it, so turning on app lock would crash.
3. The add application, edit application and add interview sheets force a 400 to 500 point minimum width inside their iOS branch. An iPhone is about 400 points wide.
4. Onboarding uses fixed two-column layouts.
5. The appearance setting applies on Mac only, so light or dark selection does nothing on iPhone.
6. Resume PDF export buttons show on iPhone and fail when tapped. The PDF engine is a Mac binary, and that binary still ships inside the iOS bundle.
7. No way to send a job into the app from Safari or LinkedIn. The browser extensions and the native host are Mac only. The only path is copy link, open app, add, paste.
8. iCloud changes from the Mac arrive only at launch, because the iOS build has no push entitlement or background mode.
9. Discover checks run only while the app is open. Google Calendar sign-in is Mac only. No Kanban board. iPad gets the phone layout.
10. The cost center usage table has about 715 points of fixed columns and no horizontal scroll.

### What to build

Phase A, make it usable. Small.

- Add the launch screen entry and the Face ID usage text.
- Remove the desktop minimum sizes from the iOS branches of the three sheets.
- Give onboarding a single-column layout on narrow screens.
- Apply the appearance setting on iOS.
- Hide the resume PDF export buttons on iOS and keep the Mac binary out of the iOS bundle.
- Let the cost center table scroll sideways.

Phase B, capture on the phone. Medium.

- Add an iOS share extension. Sharing a job page from Safari or the LinkedIn app writes a pending import into the shared app group, the same queue the Mac browser extensions use. The app already opens that queue from a `pipeline://job-imports` link.

Phase C, sync while open. Small.

- Add the push entitlement and the remote notification background mode so iCloud changes arrive without a relaunch.

Phase D, parity. Large, pick per item.

- PDF export on iOS. The Mac path compiles LaTeX, which cannot run on iOS. An iOS version would render an HTML template to PDF, so the output would look different from the Mac PDF.
- Google Calendar sign-in on iOS.
- Background refresh for Discover.
- A sidebar layout and the Kanban board on iPad.

Checks. There are no UI tests for the app, so each phase is checked by hand on the simulator and on a device. A device build needs a provisioning profile with the iCloud container and the app group.

Locators: `Pipeline/Info.plist`, `Pipeline/Pipeline.CloudKit.iOS.entitlements`, `Pipeline/ContentView.swift:141` and `:159-291`, `Pipeline/Views/Forms/AddApplicationView.swift:138`, `Pipeline/Views/Onboarding/OnboardingFlowView.swift`, `Pipeline/Services/ResumeServices.swift:317`, `PipelineKit/Sources/PipelineKit/Services/PendingJobImportService.swift`.

---

## 2. Custom AI domain

### What happens today

Settings offers three providers. Every request goes to a hard-coded address for OpenAI, Anthropic or Gemini. There is no field for a domain, so a proxy or self-hosted service that speaks the OpenAI API cannot be used.

### What Serenity Mac does

Serenity has a fifth provider called custom. The user types a domain such as `adarshnb.com/llm/`. The app adds `https://` when it is missing, strips trailing slashes and appends `/v1`. It lists models from `/models` and drops embedding, audio and image models by name. It sends prompts to `/chat/completions` with a bearer key. Two details are worth copying. When a reasoning model returns an empty answer with reasoning text, Serenity looks for the JSON inside the reasoning. It also uses a 180 second timeout, because reasoning models behind a proxy are slow.

### What would change

Settings gains a fourth provider, Custom. Picking it shows a Domain field above the API key. Validating the key lists the models that domain serves. After that, every AI feature in the app works through the custom domain the same way it works through OpenAI.

Features that need live web search stay off for Custom, because a generic proxy has no search tool. That affects company research with sources, the offer comparison market lookup, negotiation guidance and company suggestions. Each of those already checks for web search support before it runs and falls back or hides.

### Steps

1. Add the Custom provider to the provider list with its own Keychain entry and no built-in models.
2. Store the domain in user defaults through the existing iCloud settings sync, so the Mac and the iPhone share it. The key stays in Keychain like the others.
3. Port Serenity's domain clean-up function and its tests into PipelineKit.
4. Route Custom through the existing OpenAI chat request code with the address passed in. Add the reasoning fallback and the longer timeout for Custom.
5. Fetch the model list from the domain with Serenity's name filter. The current OpenAI filter keeps only names starting with `gpt` or `o` plus a digit, which would hide most proxied models.
6. Let the OpenAI job parser take an address, so Add Application from a URL works with Custom.
7. Report no web search support for Custom.
8. Add the Domain field and its validation to the AI provider settings screen.
9. Update the changelog and the settings docs.

One design choice. About 35 files call the AI client with a provider, a key and a model. Passing a domain through all of them is a wide, noisy change. I recommend the client reads the domain from one small settings store in PipelineKit, with a test hook to override it. The cost is a hidden dependency on a setting. The app already has the same dependency for the selected provider.

Differences from Serenity:

- Serenity allows several custom domains because the address lives on each credential. Pipeline keeps one configuration per provider, so version one supports one custom domain.
- Serenity asks for strict JSON schema output. Pipeline's prompts ask for JSON in text and repair the reply, so no schema parameter is needed. That works with more proxies.
- Cost center has no price for custom models. The user can already add a rate by hand. Serenity borrows the price of the same model name from its real publisher. That is a later addition.

Tests, all in PipelineKit. Domain clean-up cases, the request the client builds for Custom, the model filter, and the reasoning fallback.

Locators: `PipelineKit/Sources/PipelineKit/Services/AI/AIProvider.swift`, `AICompletionClient.swift:83-248`, `ModelCatalogService.swift:164`, `OpenAIService.swift:6`, `Pipeline/ViewModels/AIParsingViewModel.swift:375`, `Pipeline/Views/Settings/AIProviderSettingsView.swift`. Serenity reference: `~/personal/serenity-mac/Serenity/Shared/AI/AIProviderAPIClient.swift:48-87` and `:714-832`, tests in `SerenityTests/AI/AIProviderRequestTests.swift`.

---

## 3. Role prep from a job URL

### What happens today

- Add Application can fetch a job page from a URL and extract company, role, location and the description. It falls back to a hidden web view for script-heavy pages and to the browser extension for pages behind a login.
- Each tracked application has a job match score. One AI call compares the master resume with the description and returns two scores, up to eight matched skills, up to eight missing skills and a paragraph of gap analysis. The detail screen shows the missing skills as orange chips.
- A missing skill can be added to the resume with an AI-drafted bullet.
- Interview prep generates likely questions and talking points. It never reads the resume.
- Interview learnings summarise growth areas from past debriefs.

So the app can say "you are missing Kubernetes". It cannot say what to do about it, in what order, by when, or what to say in the interview if the gap is still open. It also needs a tracked application before it scores anything.

### What the user would see

1. A new Prep entry in the sidebar and in the iPhone menu. It lists prep plans and has a New prep plan button. The job match section on an application also gets a Build prep plan button.
2. New prep plan asks for one of three inputs. A job URL, a tracked application, or pasted job text. Pasted text is the fallback for LinkedIn pages that refuse to load without a login. It also asks for a target date and hours per week, defaulting to four weeks and six hours.
3. The app fetches the posting and runs the gap analysis. The result is a table with one row per requirement in the posting. Each row shows whether it is a must-have or a nice-to-have, whether the resume covers it fully, partly or not at all, and the resume line used as evidence.
4. The user reviews the gaps. For each one they pick their real level. "I know this, it is not on my resume", "some exposure", "new to me" or "skip". This step matters more than any prompt. A resume is an incomplete record, and a plan built on the resume alone would spend weeks teaching things the user already knows.
5. The app generates the plan. Each gap gets a strategy. Learn it, practise it, reframe nearby experience, or skip it. Gaps to learn get ordered study steps with hours, one small project that proves the skill, the questions an interviewer is likely to ask, and an honest answer for when the gap is still open on interview day.
6. The plan screen shows readiness as a percentage, this week's steps with checkboxes, and the gap list. Gaps marked "I know this" appear as resume fixes and open the existing add-skill sheet.

A prep plan stands alone. It keeps its own copy of the company, role, URL and description, and it can link to a tracked application. That lets the user prepare for a role months before applying without adding a row to the tracker or skewing its statistics. An Add to tracker button covers the other direction.

### How it works

Two AI calls and one piece of plain Swift.

Call one, gap analysis. Input is the master resume JSON and the job description. Output:

```json
{
  "roleSummary": "string",
  "requirements": [{
    "text": "Production Kubernetes experience",
    "category": "technical | domain | experience | tooling | soft | credential",
    "importance": "required | preferred",
    "jobQuote": "exact phrase from the posting",
    "status": "covered | partial | missing",
    "resumeEvidence": "exact phrase from the resume, or empty",
    "note": "one sentence on what is missing"
  }]
}
```

A Swift check then looks for every evidence phrase in the resume text. If a phrase is not there, the row drops to partial and gets flagged as unverified. This catches the model crediting experience the resume does not contain, the same idea as the existing resume patch safety check.

Call two, plan generation. Input is the reviewed gaps with the user's levels, the time budget, the role and company, and growth areas from interview learnings when they exist. Output per gap:

```json
{
  "requirement": "Production Kubernetes experience",
  "strategy": "learn | practise | reframe | skip",
  "targetLevel": "can discuss | can do with docs | fluent",
  "steps": [{ "title": "string", "detail": "string", "kind": "study | exercise | project | mock", "hours": 3 }],
  "proofProject": "string",
  "likelyQuestions": ["string"],
  "honestAnswer": "string"
}
```

The prompt forbids URLs and the parser strips any that appear. Models invent links, and a dead link in a study plan wastes an evening. Steps name the resource in words instead, such as the official docs section or a well-known book chapter.

The scheduler is plain Swift, no AI. It packs steps into weeks from the hours per week and the target date. Must-haves go first and steps inside a gap keep their order. When the hours do not fit, it says which gaps will not be ready and suggests moving nice-to-haves to reframe. Arithmetic done in Swift is testable and never drifts.

Readiness is also plain Swift. It is the share of planned hours completed, weighted so must-haves count double.

### Data

Three new SwiftData models in PipelineKit, registered in the shared schema. All follow the existing iCloud rules, meaning default values, optional relationships with inverses, and enums stored as raw strings.

- Prep plan. Company, role, URL, description and its hash, the resume revision it was built from, status, target date, hours per week, summary, optional link to an application.
- Prep requirement. One row of the gap table with the user's level, the chosen strategy, likely questions and the honest answer.
- Prep step. Title, detail, kind, hours, week number, order, completed flag.

A plan remembers the description hash and the resume revision, the same way job match does. When either changes, the plan shows a banner offering to re-check gaps. A re-check keeps the user's levels and completed steps by matching requirements on their text.

Two new entries in the AI usage list, so both calls show up in the cost center.

Release note. New record types have to be deployed to the production iCloud schema before a build with this feature ships.

### Build order

Phase 1, the core in PipelineKit. Everything here has unit tests and no UI.

- The three models and the schema entry.
- Gap analysis service with its prompt, parser and evidence check.
- Plan generation service with its prompt and parser.
- Scheduler and readiness.
- Saving drafts into the models and merging on a re-check.

Phase 2, screens. Works on Mac and iPhone from the start.

- Prep in the sidebar and the iPhone menu, with the plan list.
- New prep plan sheet. It reuses the existing job fetcher, including the browser hand-off.
- Gap review screen.
- Plan screen with checkboxes and readiness.
- Build prep plan button in the job match section.
- Cost center entries, changelog, docs.

Phase 3, extras. Each is independent.

- Find resources. A per-gap button that runs a web search through the provider and stores links with their sources. Not available on a custom domain.
- Export a plan as Markdown.
- This week's steps in Upcoming, with reminders.
- Mock questions per gap that feed the question bank.

Tests in PipelineKit. Parser tests for both replies, including fenced, renamed and cut-off JSON. Evidence check. Scheduler with tight and loose budgets. Readiness. Merge on re-check. Stale detection.

### Risks

- LinkedIn often blocks anonymous fetches. Pasted text and the browser hand-off cover it, and the sheet should say so when a fetch fails.
- The job description is cut at 12,000 characters and the resume at 16,000. A very long posting loses its tail.
- A plan costs two large calls. Usage is recorded, and re-checks only rerun call one unless gaps changed.
- Advice quality depends on the model. A small model behind a custom domain will write thinner plans.

Locators: `PipelineKit/Sources/PipelineKit/Services/AI/JobMatchScoringService.swift`, `AIServicePrompts.swift:107`, `InterviewPrepService.swift`, `Models/JobMatchAssessment.swift`, `Models/ResumeSchema.swift`, `SharedContainer.swift:13`, `Models/AIUsageRecord.swift:4`, `Pipeline/Models/MainDestination.swift`, `Pipeline/Views/Detail/JobMatchSection.swift:127`, `Pipeline/ViewModels/AIParsingViewModel.swift`.

---

## Suggested order

1. iPhone phase A. It is small, and every later screen needs a working phone build to test on.
2. Custom AI domain.
3. Role prep phase 1, then phase 2.
4. iPhone phases B and C.
5. Role prep phase 3 and iPhone phase D, item by item.

## Decisions

Settled on 30 November 2026.

1. The custom domain speaks the OpenAI chat API only.
2. One custom domain.
3. https only. Plain `http://` is rejected.
4. A prep plan stands alone, with an optional link to an application.
5. Study steps live in their own list. Showing them in Upcoming waits for phase 3.
6. iPhone PDF export is hidden.
7. Prep plans stay inside Pipeline. Handing gaps to the interview prep tracker or LearnKit is out of scope.
