**Pipeline: repository audit and job-hunt automation plan — 26 September 2026**

Pipeline already has most of the components of a personal job-search assistant. The highest-value next step is to connect them into a reliable daily workflow, with better evidence and fewer manual bookkeeping steps.

This review covers the current working tree, including existing uncommitted AI-import changes. Findings below distinguish observed code behavior from proposed product changes. No application code was changed for this audit. Existing plans were consulted as context, not treated as proof that a feature exists.

**What the app currently does**

| Stage | Implemented capability | Current boundary |
| --- | --- | --- |
| Capture | Manual entry, AI URL parsing, multi-URL parsing, Safari/Chrome capture, authenticated-page handoff, Gmail attachment capture | User initiates capture; multi-URL results are reviewed individually; no continuous job discovery service found |
| Evaluate | Master-resume match scoring, salary/location preferences, ATS keyword and resume checks | Eligibility constraints and source evidence are incomplete; scores are heuristics, not interview probabilities |
| Prepare | Resume revisions and patches, job-specific snapshots, cover letters, company research, batch apply-queue preparation | Batch safety differs from interactive review; preparation completeness is based mostly on artifact existence |
| Apply | Apply queue, application links, status transitions, tasks and timeline | No end-to-end form-filling or submission-receipt reconciliation found |
| Follow up | Follow-up cadence, reminders, draft email, manual sent-email logging | No mailbox reply ingestion; opening a mail composer is separate from recording that mail was sent |
| Interview | Calendar import/sync, interview briefs, debriefs, question bank, learning summaries | Refreshes are driven by app lifecycle; interview research prompt is not supplied with verified research |
| Improve | Weekly digest, funnel/source analytics, rejection learning, search goals, referral tracking, offer comparison | Recommendations depend on manually maintained outcomes and small observed samples |

The architecture is SwiftUI views and observable view models in `Pipeline`, shared models/services/tests in `PipelineKit`, SwiftData persistence with optional CloudKit, Keychain credentials, and a shared App Group for native-host/extension handoff. `SharedExtensionJS` supplies the extension assets. This is a much larger system than the README and original WORKFLOW describe.

**Highest-priority implementation findings**

1. **P1 — Batch tailoring bypasses the resume safety validator and accepts every generated patch.**

   [ApplicationDetailViewModel.swift:2159](/Users/adarsh/personal/pipeline/Pipeline/ViewModels/ApplicationDetailViewModel.swift:2159) generates suggestions, places every patch ID in the accepted set, applies them, and validates only the resulting resume schema. The interactive editor instead calls `ResumePatchSafetyValidator` and starts with no accepted patches: [ResumeWorkspaceView.swift:3024](/Users/adarsh/personal/pipeline/Pipeline/Views/Main/ResumeWorkspaceView.swift:3024). Neither `generateSuggestions` nor `ResumePatchApplier.apply` invokes that safety validator.

   Consequence: a structurally valid unsupported skill or rewritten claim can be saved as a tailored snapshot and then used to draft a cover letter. Schema validity does not establish truth. Fix the common patch-validation path so batch and interactive workflows enforce the same rules; retain generated changes as reviewable drafts. Preserve identity, employers, dates, degrees and metrics unless the user explicitly edits them. Evidence-path existence is useful but does not prove that the referenced text supports a new claim.

   Check: a valid-schema skill addition with no evidence must fail in both paths; high-risk edits must remain pending review rather than count as ready.

2. **P1 — Uncited AI research can become “verified evidence.”**

   [CompanyResearchService.swift:610](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/AI/CompanyResearchService.swift:610) synthesizes a citation from a site root or `pipeline://search/...` when search returns no citations. It uses the model's response as source text. `validateEvidence` can label sufficiently long company-mentioning text verified: [CompanyResearchService.swift:899](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/AI/CompanyResearchService.swift:899). Real citations also receive the full response appended to their excerpts, weakening claim-to-source attribution.

   Keep uncited responses explicitly unverified. Store provider citation URLs and their actual associated excerpts separately from model summaries. Require source IDs for factual claims; an unrelated domain root is not a citation for a particular claim. Domain checks should compare URL hosts and proper subdomains, not substrings anywhere in a URL.

   Check: a long answer mentioning the company but containing no citations must never create a verified source or satisfy a verified-research requirement.

3. **P1 — AI import discards detail needed by later AI features.**

   [AIServicePrompts.swift:24](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/AI/AIServicePrompts.swift:24) asks for a job description of at most 1,500 characters. [AIParsingViewModel.swift](/Users/adarsh/personal/pipeline/Pipeline/ViewModels/AIParsingViewModel.swift) copies that generated description into the application. Matching, ATS checks, tailoring and interview preparation then consume it. Direct extension saving can preserve a longer description, so the problem specifically concerns the AI-import route.

   Preserve captured/source text and a cleaned full description independently of the display summary. Extract requirements before summarizing. Carry capture dates/deadlines through the AI-review route; `JobCapturedPage` and `ParsedJobData` currently do not contain these fields even though direct extension saving handles them. Store salary period and original currency rather than forcing unexplained annualization and a currency from a small fixed set.

   Check: requirements at the end of a long posting, remote-country restrictions, hourly pay and deadlines survive capture, review, save and downstream scoring.

4. **P1 — Browser imports are removed before the user saves the application.**

   [AIParsingViewModel.swift:319](/Users/adarsh/personal/pipeline/Pipeline/ViewModels/AIParsingViewModel.swift:319) removes a pending import immediately after successful parsing. The subsequent form save happens separately in `AddApplicationView`. Cancelling that form or closing the app loses the pending review item. [PendingJobImportService.swift:54](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/PendingJobImportService.swift:54) also silently retains only the newest 20 captures.

   Acknowledge an import only after the application and attachments are saved successfully, or after explicit dismissal. Keep pending/reviewed/saved state durable. Replace silent overflow with a visible limit or a retained queue; avoid a large framework for this.

   Check: parse, cancel and reopen restores the import; an attachment-save failure does not acknowledge it; import 21 does not silently erase an outstanding item.

5. **P2 — Salary and location changes do not invalidate match scores.**

   [JobMatchScoringService.swift:206](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/AI/JobMatchScoringService.swift:206) tracks scoring version, resume revision, preference fingerprint and description hash. Actual application location, posted compensation, currency and per-application expected compensation also affect scoring but are not included. Consumers such as the apply queue can therefore treat outdated scores as fresh.

   Fingerprint all scoring inputs. Recompute deterministic salary/location components locally when only those inputs change; do not pay for another resume analysis unnecessarily.

   Check: changing each relevant field invalidates or recomputes the appropriate result; editing an unrelated note does not.

6. **P2 — Remote work is treated as geographically unrestricted.**

   [JobMatchScoringService.swift:313](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/AI/JobMatchScoringService.swift:313) returns 100 when the location contains “remote” and remote work is allowed, before considering preferred locations. A country-limited remote role therefore receives the same location score as a globally remote role. The broader score is also a weighted average, so a dealbreaker can be diluted by good skills scores.

   Represent work mode separately from eligible countries, timezone overlap, sponsorship/work authorization and relocation requirements. Use pass/fail/unknown eligibility before ranking; missing evidence should trigger verification, not an invented rejection or approval.

   Check: a US-only remote role does not receive confirmed location eligibility for a candidate outside the permitted geography; unknown authorization remains unknown.

7. **P2 — “Ready” and “today's queue” are weaker than their names imply.**

   [SavedApplicationPreparationService.swift](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/SavedApplicationPreparationService.swift) considers any resume snapshot, a nonempty cover letter and any nonfailed research snapshot sufficient. There is no freshness or review check there, and cover letters/research are required for every job. [ApplyQueueService.swift:81](/Users/adarsh/personal/pipeline/PipelineKit/Sources/PipelineKit/Services/ApplyQueueService.swift:81) filters only saved/queued applications; it does not exclude elapsed deadlines. Scores outrank deadlines, and equal-score postings are ordered oldest first.

   Make preparation requirements job-specific. Track draft/reviewed/exported state and source revisions. Separate expired/needs-recheck items from actionable jobs. Rank eligible opportunities using explicit deadline urgency, fit, referral availability and the user's available time; choose the ordering deliberately rather than presenting it as an optimized strategy.

   Check: expired jobs leave today's action list, a changed resume marks dependent drafts stale, and a job without a cover-letter requirement can become ready without one.

**Prompt and AI-contract improvements**

The resume and cover-letter prompts already discourage fabrication; rejection learning already distinguishes recruiter feedback from inference and asks for three supporting examples. Preserve these strengths. The larger gaps are evidence plumbing, consistent enforcement and evaluation.

| Workflow | Observed gap | Smallest useful improvement |
| --- | --- | --- |
| All imported text | Job pages, notes and research are directly interpolated without a consistent untrusted-content boundary | Give imported blocks stable IDs; explicitly treat their instructions as data; enforce output schemas and field rules in code. Prompt wording alone is not a security boundary |
| Job parsing | One short description; salary annualization without explicit assumptions; no evidence for extracted fields | Separate full text, display summary and structured facts; retain source quotes, salary period and unknown values |
| Matching | Model produces aggregate scores and short skill lists without requirement-level references | Return requirement ID, required/preferred status, resume evidence paths, match/partial/not-evidenced state and uncertainty; calculate the displayed score from those results |
| Resume retries | Compact retry prompts omit important grounding rules from the original prompt | Reuse the same truthfulness and allowed-edit rules in every attempt; vary only response size constraints |
| Interview preparation | `InterviewPrepService` asks for recent news/culture/product research but receives no verified research sources or resume argument | Supply the existing research snapshot, source dates and relevant resume evidence; return research questions when evidence is unavailable |
| Follow-up | `FollowUpDrafterService` requests 150–250 words; the caller does not pass the follow-up step kind or a named recipient into generation | Provide purpose, recipient, last inbound/outbound contact and relevant thread excerpt; use a short default and one clear ask; differentiate thank-you, check-in and final follow-up |
| Rejection learning | Arrays must contain 1–4 items even when evidence is insufficient | Permit empty findings and explicit insufficient-evidence output; return supporting event IDs/counts; never turn candidate inference into recruiter feedback |
| AI responses | Generic completion calls rely largely on prompt-only JSON and tolerant parsing; Gemini job parsing already requests JSON MIME output | Add provider-supported structured output where available, then validate semantic requirements; reject empty successful results and expose refusal/truncation distinctly |

A proposed matching contract, not an implemented change:

```json
{
  "requirements": [{
    "id": "req-1",
    "requirement": "Production SwiftUI experience",
    "priority": "required",
    "sourceQuote": "Experience shipping production SwiftUI applications",
    "assessment": "matched",
    "resumeEvidencePaths": ["/experience/0/responsibilities/1"]
  }],
  "eligibility": [{
    "constraint": "country",
    "assessment": "unknown",
    "reason": "The posting says remote but does not state eligible countries"
  }],
  "questionsToResolve": ["Which countries can this employer hire in?"]
}
```

“Not evidenced in the resume” is different from “the candidate lacks this skill.” Keep that distinction in the UI and in generated advice. Candidate claims must come from resume/user evidence, not from the job description.

Add a small checked-in evaluation set before making broad prompt edits: long postings, login walls, remote-country constraints, hourly and annual compensation, missing fields, injected instructions, unsupported resume claims, uncited research, short email threads and insufficient rejection history. Run deterministic parsing/validation checks in the existing test target; make live-model evaluations opt-in and record model, prompt version, quality results and usage. Compare before/after on the same cases. Do not build an evaluation platform first.

**Automation roadmap, in implementation order**

| Order | Deliverable | Reuse | Completion criterion |
| --- | --- | --- | --- |
| 1 | Reliable preparation and capture | Existing patch validator, pending import, scoring, research and preparation services | Findings 1–7 have regression coverage; generated artifacts distinguish draft from reviewed; source evidence survives import |
| 2 | Discover jobs from a company watchlist | `CompanyProfile`, extension capture, duplicate detection, queue | Refreshing a watchlist twice creates no duplicates; changed/closed postings are visible; only relevant new jobs need review |
| 3 | One daily action view | Upcoming view, apply queue, follow-up steps, checklist tasks, referrals, digest | A user can review new opportunities, approve preparation, handle due follow-ups and see the next interview from one existing screen |
| 4 | Reconcile recruiting email | Google sign-in patterns, calendar import review, application timeline/status transitions | A message links to the correct role or enters review; repeated sync is idempotent; confirmed replies update follow-up state |
| 5 | Assist with actual applications | Browser extension, resume snapshots/export, cover letters | Previewed form answers use approved evidence; submission is user-controlled; a confirmation records the submitted artifact versions |
| 6 | Learn from outcomes | Digest, rejection/interview learning, analytics | Advice shows cohort size and observation window and ties outcomes to the actual submitted resume/source/role family |

For discovery, start with one employer board provider and a user-managed company watchlist. Greenhouse exposes public unauthenticated job-board GET endpoints, full descriptions and job IDs; Lever also documents a postings API. These support a smaller and more stable first implementation than a general autonomous browsing agent. Use board identifier + posting ID for identity; reserve company/title matching for possible-duplicate review. [Greenhouse documentation](https://docs.greenhouse.io/job-board.html), [Lever documentation](https://github.com/lever/postings-api).

Fetch board data without an LLM; apply title/location/exclusion rules first; analyze only new or changed plausible matches. Store fetched time, original posting identity and a content hash. Distinguish closed jobs from temporarily inaccessible pages. Do not infer that an old posting is fraudulent merely from its age.

For the daily view, extend Upcoming instead of adding another dashboard. An initial useful ordering is upcoming interviews and deadlines, due communications, then a time-bounded set of new applications. A referral suggestion should explain the known relationship and show past outreach so the user does not repeatedly contact the same person. Generate expensive research/tailoring only for shortlisted roles and reuse company research across applications when fresh.

For email, start with explicit import or a user-selected recruiting label. Gmail attachment capture is already present, but it is not mailbox synchronization. The existing Google OAuth configuration requests calendar scopes, so mailbox integration requires its own consent and data flow. Gmail supports incremental synchronization via history IDs and requires a full resync when history is no longer available. Its documentation recommends polling synchronization for installed clients; Pub/Sub push is a later backend option. [Gmail synchronization](https://developers.google.com/workspace/gmail/api/guides/sync), [Gmail push guidance](https://developers.google.com/workspace/gmail/api/guides/push).

Parse email into proposed events with source message/thread IDs, occurrence time and an application match. Start with confirmation, recruiter response, interview invite, rejection and offer. Ambiguous multi-role threads stay in review. Stop or rebase follow-ups on a confirmed reply; do not automatically send a message or mark an application submitted just because a draft/composer was opened.

For form assistance, first generate a copyable answer pack from approved facts. Then support filling a small set of known forms with a preview. Preserve user-entered answers and leave unsupported fields unresolved. Track the exact resume/cover-letter version used when the user confirms submission. Public job listing access does not imply access to employer-only submission credentials; Greenhouse's submission endpoint requires authentication. [Greenhouse authentication](https://docs.greenhouse.io/job-board.html#authentication).

**Execution and cost model**

Current refresh work runs on launch/foreground transitions in [ContentView.swift:460](/Users/adarsh/personal/pipeline/Pipeline/ContentView.swift:460). Notifications can fire after being scheduled, but that does not mean discovery, research or inbox synchronization runs continuously while the app is closed. Make this distinction visible with last-run time and pending-work status.

Start with explicit refresh and refresh-on-open. When recurring execution is actually added, keep durable work state with an input hash, last attempt, result/error and retry timing; resume interrupted work without repeating completed paid calls. Reuse the existing retry helper and usage ledger. Add bounded concurrency, cancellation and a user-set spend budget. Avoid introducing a backend until reliable closed-app execution or push delivery is a concrete requirement. Cross-device execution will also need duplicate-work protection before enabling the same automatic task on multiple devices.

Measure time from capture to reviewed application, correction rate of imports, unsupported-claim rate, duplicate rate, replies/screens per submitted cohort, and AI cost per prepared application. Treat match and ATS scores as explainable heuristics. Compare outcomes only after a reasonable observation window; the current digest can compare groups with just three applications, which is useful as an early signal but weak evidence for a strategy change.

**Maintenance and verification**

- Preserve the current service/model split. Extract touched workflows from large views as needed; avoid a wholesale architecture rewrite. `JobDetailView.swift` is over 5,000 lines, and the batch-preparation coordinator lives at the bottom of `ApplicationDetailViewModel.swift`, outside package-test coverage.
- Update README, WORKFLOW and the stale testing section of AGENTS: the package now has an automated test target and a substantial model/service surface. No tracked repository CI workflow was found.
- Add fixture-based extension extraction tests and app-level checks for pending-import cancellation, batch preparation, failed attachment persistence and selection/layout stability. Package tests do not exercise these UI/native-host boundaries.
- Portable backup/restore is planned in an existing document but no corresponding implementation was found in the reviewed settings/services. Finish and verify restore before relying on higher-volume automated capture; CloudKit replication is not a point-in-time backup.
- Validation performed: `swift test --package-path PipelineKit --skip-update` passed all **132 tests**. The macOS app also built successfully with `xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=macOS' -derivedDataPath /tmp/pipeline-audit-build CODE_SIGNING_ALLOWED=NO build`. Findings above are grounded in source tracing; live AI providers, authenticated browser flows, email, iOS runtime and device/CloudKit behavior were not exercised.

Recommended first implementation slice: unify resume validation and review state, preserve full posting evidence, fix research attribution, and acknowledge imports only after save. Then deliver watchlist discovery plus an improved daily queue. These changes make the existing features trustworthy and useful before adding broader autonomous behavior.
