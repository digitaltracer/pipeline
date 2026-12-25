# Career-Ops vs Pipeline — Research & Feature Comparison

> Research target: [santifer/career-ops](https://github.com/santifer/career-ops) — "AI-powered job search system built on Claude Code. 14 skill modes, Go dashboard, PDF generation, batch processing."
>
> Comparison target: **Pipeline** — SwiftUI + SwiftData + CloudKit job application tracker (macOS + iOS).
>
> Purpose: understand what career-ops does, how it does it, and identify concrete feature gaps / opportunities for Pipeline.

---

## 1. What career-ops actually is

Career-ops is **not a standalone app**. It is a **skill pack for AI coding CLIs** (Claude Code / Gemini CLI / OpenCode). The "product" is a collection of markdown prompt files that instruct the AI agent on how to run a job-search workflow, plus a handful of Node scripts for the parts the agent can't do directly, plus a Go TUI for visual review.

### Shape of the system

| Layer | What it is | Tech |
|---|---|---|
| **Prompt logic** | 14 modes (markdown files in `modes/`) — each is a detailed system prompt | Plain markdown |
| **Orchestration** | Claude Code / Gemini CLI / OpenCode slash commands (`/career-ops …`) invoke the modes | Claude Code skills, `.gemini/commands/*.toml` |
| **Automation scripts** | Node scripts for things the LLM can't do in-context | `scan.mjs`, `followup-cadence.mjs`, `analyze-patterns.mjs`, `cv-sync-check.mjs`, `generate-pdf.mjs`, `gemini-eval.mjs` |
| **Browser automation** | Scrapes SPAs, fills forms | Playwright MCP |
| **Web search** | Comp data, Glassdoor, Blind, LeetCode | WebSearch MCP / WebFetch |
| **Data store** | Git-versioned files in the repo | Markdown tables, TSV, YAML |
| **Visual UI** | Terminal dashboard | Go + Bubble Tea + Lipgloss (Catppuccin Mocha) |
| **PDF renderer** | HTML-to-PDF | Playwright / Puppeteer + `cv-template.html` |

### Core philosophy (explicit in the README)

1. **It's a filter, not a spray tool.** Strongly recommends against applying to anything <4.0/5.
2. **Human-in-the-loop.** AI evaluates and recommends; the user decides and submits. System **never** submits applications.
3. **Nurture the context.** First evaluations won't be great — you must feed it your CV, proof points, preferences, things to avoid. Treat it like onboarding a new recruiter.
4. **Self-customizable.** Modes, archetypes, scoring weights, negotiation scripts — the user asks Claude to change them in-place.
5. **Reported result** of the author: 740+ offers evaluated, 100+ tailored CVs, landed Head of Applied AI role.

---

## 2. Deep dive: what each mode does

All modes live at `modes/*.md` and are loaded as system prompts. Persistence paths below are relative to repo root.

### 2.1 `oferta.md` — Single-offer evaluation (the core loop)

Emits **7 deterministic blocks (A–G)**:

- **A. Role summary table** — detected archetype, domain, function, seniority, remote policy, team size, TL;DR
- **B. JD-requirement ↔ CV-line mapping** — row-per-requirement table pointing to the exact CV line that satisfies it, or flagging it as a gap. Each gap gets a **4-step mitigation plan**.
- **C. Level strategy** — two framings: "sell senior without lying" vs "if downleveled, how to reframe"
- **D. Compensation research** — WebSearch of Glassdoor / Levels.fyi / Blind with cited sources
- **E. Personalization** — top-5 CV edits + top-5 LinkedIn edits for this specific offer
- **F. Interview prep** — 6–10 **STAR+R stories** (Situation / Task / Action / Result + **Reflection**) in a table, each mapped to specific JD requirements
- **G. Posting legitimacy** — triages to `High Confidence` / `Proceed with Caution` / `Suspicious`

#### Scoring system

1–5 scale across **6 weighted dimensions**:
- Match (skills vs requirements)
- North-Star (alignment with candidate's stated target roles / archetypes)
- Comp (compensation fit vs target range)
- Cultural
- Red-flags
- Global weighted average

**Thresholds** (referenced throughout the system):
- **≥ 4.5** — apply now (auto-drafts form answers)
- **4.0–4.4** — worth it
- **3.5–3.9** — only with specific reason
- **< 3.5** — skip
- **≥ 3.0** — triggers auto-PDF generation

Block G (legitimacy) is **qualitative only** — does not affect the 1–5 score.

#### Ghost-job detection (Block G heuristics)

- Posting age (<30d good, 60d+ concerning)
- Apply-button state (disabled / missing = red flag)
- Tech-stack specificity (vague = suspicious)
- Reposting count from `scan-history.tsv`
- Layoff / hiring-freeze WebSearch
- Edge cases for gov / academic / evergreen / exec / startup postings

#### Persistence

- Writes `reports/{###}-{company-slug}-{YYYY-MM-DD}.md` with full A–H sections + 15–20 extracted ATS keywords
- Appends row to `data/applications.md` with state `Evaluated`
- Appends new STAR+R stories to `interview-prep/story-bank.md` (cumulative across all evaluations)

---

### 2.2 `auto-pipeline.md` — End-to-end auto flow

Triggered when user pastes a JD or URL with no sub-command. 5 steps:

0. **Extract JD** — Playwright first (for SPAs: Lever / Ashby / Greenhouse / Workday), WebFetch fallback, WebSearch as last resort
1. Run `oferta` A–G
2. Save report .md
3. Run `pdf` pipeline (generates tailored CV)
4. **If score ≥ 4.5**: scrape form questions via Playwright, draft answers using the "I'm choosing you" tone (confident, 2–4 sentences, quantified proof points, no fluff)
5. Update tracker row to include Report and PDF ✅

**Fault-tolerant**: any failing step is marked pending in the tracker but doesn't block downstream steps.

---

### 2.3 `scan.md` — Portal scanner

**3-tier discovery** (additive, deduplicated at end):

- **Tier 1 — Playwright direct navigation** to each `tracked_companies` `careers_url` (primary, real-time, SPA-safe)
- **Tier 2 — ATS APIs** with provider-specific parsing:
  - Greenhouse (public JSON)
  - Ashby (GraphQL `ApiJobBoardWithTeams`)
  - Lever (public JSON)
  - BambooHR
  - Teamtailor RSS
  - Workday
- **Tier 3 — WebSearch** with `site:` filters to discover new companies

**Zero-token mode**: `scan.mjs` / `npm run scan` hits only Greenhouse / Ashby / Lever public APIs directly — no LLM involved.

#### Deduplication against 3 sources

- `data/scan-history.tsv` (exact URL match)
- `data/applications.md` (normalized company+role match)
- `data/pipeline.md` (URL match)

Title filtering via `portals.yml` (positive keywords, negative keywords, `seniority_boost`).

#### Liveness verification

Tier-3 results are verified via Playwright before adding:
- Detects `?error=true` Greenhouse redirects
- Detects "job no longer available" text
- Rejects pages with content < 300 chars

#### Rules

- **Always prefer the company's corporate careers URL** over a direct ATS URL (avoids 410s from ID mismatches when companies renumber postings)
- Results land in `pipeline.md` Pendientes section
- All attempted URLs are logged to `scan-history.tsv` with status `added` / `skipped_title` / `skipped_dup` / `skipped_expired`

#### Pre-configured portals

- **45+ companies** split across: AI Labs (Anthropic, OpenAI, Mistral, Cohere, LangChain, Pinecone); Voice AI (ElevenLabs, PolyAI, Parloa, Hume AI, Deepgram, Vapi, Bland AI); AI Platforms (Retool, Airtable, Vercel, Temporal, Glean, Arize AI); Contact Center (Ada, LivePerson, Sierra, Decagon, Talkdesk, Genesys); Enterprise (Salesforce, Twilio, Gong, Dialpad); LLMOps (Langfuse, W&B, Lindy, Cognigy, Speechmatics); Automation (n8n, Zapier, Make.com); European (Factorial, Attio, Tinybird, Clarity AI, Travelperk)
- **19 search queries** across Ashby, Greenhouse, Lever, Wellfound, Workable, RemoteFront

---

### 2.4 `pdf.md` — ATS-optimized CV generation

**15-step pipeline**:

1. Read `cv.md`
2. Extract 15–20 JD keywords
3. Detect JD language (English default)
4. Detect company country → `letter` (US / Canada) vs `a4` (rest of world)
5. Detect archetype
6. Rewrite Professional Summary with injected keywords + exit-narrative bridge
7. Pick top 3–4 projects most relevant to JD
8. Reorder bullets by JD relevance
9. Build 6–8-phrase competency grid
10. Inject keywords into **existing** achievements only — never fabricate
11. Render from `cv-template.html` with `{{PLACEHOLDER}}` substitution (name / phone / email / LinkedIn / portfolio / location fed from `profile.yml`)
12. Write HTML to `/tmp/`
13. Shell out to `node generate-pdf.mjs ... --format=letter|a4`
14. Validate output
15. Log to tracker

#### Design specs

- **Typography**: Space Grotesk (600–700 for headings) + DM Sans (400–500 body), self-hosted in `fonts/`
- **Accent**: cyan-to-purple gradient underline on header, purple company names
- **Margins**: 0.6in
- **Layout**: single-column — **no sidebars, ATS-safe**
- **Section order** (tuned for "6-second recruiter scan"): Header → Summary → Core Competencies (flex-grid tags) → Experience → Projects → Education → Skills

#### Optional Canva MCP flow

If `canva_resume_design_id` is set in `profile.yml`:
- Duplicate design via Canva MCP (`export-design` → `import-design-from-url`)
- Read elements with `get-design-content`
- Map text by content matching (name, summary, company, skills)
- Apply `find_and_replace_text` with a **±15% character budget rule** to avoid layout overflow
- Programmatically reflow sections with `position_element` based on original template gap (~30px)
- Verify thumbnail before `commit-editing-transaction`
- Export → `curl` download the S3 URL immediately (expires in 2h)

#### Hard rule

**Only reformulate existing experience with JD vocabulary.** Never add skills the candidate does not have. `generate-pdf.mjs` also normalizes em-dashes and smart-quotes to ASCII for maximum ATS compatibility.

---

### 2.5 `batch.md` — Parallel evaluation

Two execution modes:

- **Conductor mode** — `claude --chrome --dangerously-skip-permissions` navigates portals interactively with the user watching, extracting JD from DOM per offer
- **Standalone mode** — `batch/batch-runner.sh` processes a pre-collected `batch-input.tsv`

Each offer spawns a **`claude -p` worker** with clean 200K-token context and `batch-prompt.md` as system prompt. Workers are fully independent — a failure in offer #47 doesn't affect #1–46.

#### State & safety

- `batch/batch-state.tsv` tracks: `id url status started_at completed_at report_num score error retries`
- Lock file `batch-runner.pid` prevents double execution
- Runner flags: `--dry-run`, `--retry-failed`, `--start-from N`, `--parallel N`, `--max-retries N` (default 2)
- Resumable — restart reads state and skips `completed` rows

#### Output staging

Each worker emits:
- Report `.md`
- PDF
- Tracker-addition TSV (staged under `batch/tracker-additions/{id}.tsv`, merged into `applications.md` at the end)

This staging pattern avoids concurrent writes to `applications.md`.

---

### 2.6 `apply.md` — Live application-form assistant

Interactive live-fill assistant:

1. Detect active Chrome tab via Playwright snapshot (fallback: user screenshot or paste)
2. Grep `reports/` for a matching company
3. Load the full report + Section G draft answers as baseline
4. If the role on-screen differs from the evaluated one → offer to adapt or re-evaluate (updating tracker title if so)
5. Classify every form field (free text / dropdown / Y-N / salary / upload)
6. Generate copy-pasteable answers per field using report proof points + STAR stories + "I'm choosing you" tone
7. Include career-ops proof point in "Additional info" fields when present
8. Post-submission: update `applications.md` status `Evaluated` → `Applied`, save finalized answers into Section G, suggest `/career-ops contacto` next

**Never auto-submits.**

---

### 2.7 `followup.md` — Follow-up cadence

Driven by **`node followup-cadence.mjs`**, which emits JSON with metadata, entries, and `cadenceConfig`.

#### Default cadence rules

| Status | First follow-up | Subsequent | Cap |
|---|---|---|---|
| Applied | 7 days | every 7 | 2, then "cold" |
| Responded | 1 day (urgent) | every 3 | unlimited |
| Interview | 1 day (thank-you) | every 3 | unlimited |

Overridable via `--applied-days N`.

#### Urgency tiers

- **URGENT** — company replied, <24h response window
- **OVERDUE** — past cadence trigger
- **waiting** — within cadence
- **COLD** — 2+ follow-ups sent with no reply (suggests closing, does NOT auto-draft more)

#### Draft generation

- 3–4-sentence emails
- References specific role + application date
- One quantified proof point from Block B
- Soft ask with a concrete time window
- **Second follow-up must take a new angle** (no repetition)

**Banned phrases** (auto-rejected): "just checking in", "just following up", "touching base", "circling back"

#### Persistence

`data/follow-ups.md` table: `# | App# | Date | Company | Role | Channel | Contact | Notes`. Only records what the user confirms was actually sent.

---

### 2.8 `interview-prep.md` — STAR+R stories + company intel

Triggered manually or when evaluation ≥ 4.0 and status → `Interview`. Runs **5 targeted WebSearch queries**:

1. Glassdoor (interview process)
2. TeamBlind (insider detail)
3. LeetCode discuss (technical questions)
4. Company engineering blog (culture, stack)
5. General web

#### Output

- Process overview: N rounds, X days, difficulty (1–5), positive-experience %, known quirks
- Round-by-round breakdown
- Categorized likely questions: **Technical / Behavioral / Role-Specific / Background-Red-Flags**
- **Story-bank mapping table**: for each question, flag as `strong fit` / `partial fit` / `none` (gap flagged for user to draft)
- Tech-prep checklist (max 10, prioritized by frequency)
- Company signals: values, vocabulary, things to avoid, sharp questions to ask them

#### Hard rules

- **Never fabricate questions or Glassdoor stats.**
- Inferred questions must carry `[inferred from JD]` label
- Real questions cite source (`Glassdoor 2026-Q1`, `Blind`, etc.)

#### Persistence

- `interview-prep/{company-slug}-{role-slug}.md` — per-company dossier
- `interview-prep/story-bank.md` — **cumulative**, accumulates across all evaluations. Goal is 5–10 master stories that can answer any behavioral question.

---

### 2.9 `tracker.md` — Pipeline tracker

Thin mode — reads / displays `data/applications.md` table with columns:

`# | Fecha | Empresa | Rol | Score | Estado | PDF | Report`

- Explains status semantics (`Respondido` = inbound, `Contacto` = outbound LinkedIn)
- Supports in-place row edits
- Surfaces aggregate stats: total, per-status counts, avg score, % with PDF, % with report

---

### 2.10 `contacto.md` — LinkedIn outreach

Identifies targets via WebSearch: hiring manager, recruiter, 2–3 peers, scheduled interviewer. Classifies target type and picks primary.

#### 3-sentence framework per type (≤300 chars — LinkedIn connection-request limit)

- **Recruiter** — fit criteria → screening-answer proof point → "share CV" CTA
- **Hiring Manager** — team challenge hook → quantified achievement → curious CTA
- **Peer** — genuine reference to their work → connection without pitch → peer-conversation CTA (no job ask)
- **Interviewer** — their specific work → light connection → "looking forward on {date}"

English default; Spanish for Spanish companies. **Phone number never included.** Generates alt targets with rationale.

---

### 2.11 `deep.md` — Deep company research prompt

Thin generator — produces a structured **6-axis prompt** for pasting into Perplexity / Claude / ChatGPT:

1. AI strategy
2. Recent moves (last 6 months)
3. Engineering culture
4. Likely challenges
5. Competitors & differentiation
6. Candidate angle

Not itself a research runner — customizes axes with offer context from `cv.md` + `profile.yml`. Companion to `interview-prep` when WebSearch intel is thin.

---

### 2.12 `patterns.md` — Rejection/pattern analysis

**Gated**: requires ≥ 5 applications past `Evaluated` state or exits gracefully.

Runs `node analyze-patterns.mjs`, parses JSON with:

- Metadata
- **Funnel** (Applied → Responded → Interview → Offer conversions)
- **`scoreComparison`** — avg / min / max score per outcome group (accepted vs rejected)
- **`archetypeBreakdown`** — conversion rate per archetype
- **`blockerAnalysis`** — most frequent geo-restriction, stack-mismatch, seniority, onsite blockers
- **`remotePolicy`** breakdown
- **`companySizeBreakdown`**
- **`scoreThreshold`** — data-driven recommendation for minimum score
- **`techStackGaps`**
- **`recommendations`** — top 5 with impact tags

#### Outcome classification

- **Positive**: Applied, Responded, Interview, Offer
- **Negative**: Rejected, Discarded
- **Self-filter**: SKIP
- **Pending**: Evaluated

Writes `reports/pattern-analysis-{date}.md`.

Offers to **auto-apply recommendations**:
- Edit `portals.yml` to filter geo-restricted roles
- Add score threshold to `config/profile.yml` under `patterns` key
- Adjust archetype targeting in `modes/_profile.md` (**never** `_shared.md` — shared is user-safe)

---

### 2.13 `_shared.md` — System context (loaded by all modes)

#### Declared sources of truth

- `cv.md` — the CV
- `article-digest.md` — proof points, **takes precedence over cv.md for project metrics**
- `config/profile.yml` — structured profile
- `modes/_profile.md` — user overrides, **never auto-updated by the system**

#### 6 archetypes (with JD keyword triggers)

1. AI Platform / LLMOps
2. Agentic / Automation
3. Technical AI PM
4. AI Solutions Architect
5. AI Forward Deployed Engineer
6. AI Transformation

#### Global rules

**NEVER**:
- Invent metrics
- Modify `cv.md`
- Submit on behalf of the candidate
- Share the candidate's phone number

**ALWAYS**:
- Include cover letter if form allows
- Cite exact CV lines (no paraphrase inflation)
- Use WebSearch for compensation data
- Register every evaluation in tracker
- Write tracker additions as TSV staged in `batch/tracker-additions/` (never edit `applications.md` directly from multi-worker flows)
- Run `node cv-sync-check.mjs` on first eval per session

#### ATS writing rules

**Banned words** (auto-rejected): `passionate`, `results-oriented`, `leveraged`, `spearheaded`, `synergies`, `seamless`, `cutting-edge` …

Enforced patterns: vary sentence structure; specifics > abstractions.

`generate-pdf.mjs` normalizes em-dashes and smart-quotes to ASCII for ATS compatibility.

#### MCP tools declared

WebSearch, WebFetch, Playwright (**never 2+ Playwright agents in parallel**), Read / Write / Edit, Canva MCP (optional), Bash.

---

### 2.14 `pipeline.md` — URL inbox ("second brain")

Reads `data/pipeline.md`, finds `- [ ]` items in "Pendientes" section. For each:

1. Auto-number next `REPORT_NUM` (scan `reports/` for max + 1)
2. Extract JD (Playwright → WebFetch → WebSearch fallback chain)
3. Run full auto-pipeline (A-G → report → PDF if score ≥ 3.0 → tracker)
4. Move to "Procesadas" section as: `- [x] #NNN | URL | Company | Role | Score/5 | PDF ✅/❌`

- **≥ 3 URLs pending** → runs parallel Agents in background
- Unreachable URLs marked `- [!]`
- Supports `local:jds/…` prefix for offline JD files
- Supports LinkedIn manual-paste path (when Playwright can't scrape the login-walled LI page)

---

### 2.15 Other modes (shorter)

| Mode | Purpose |
|---|---|
| `training.md` | Evaluate whether a course / cert is worth pursuing given target archetypes |
| `project.md` | Evaluate a portfolio project for relevance |
| `ofertas.md` | Bulk variant of `oferta` |
| `latex.md` | LaTeX-based CV generation variant |
| `followup.md` | (covered above) |

---

## 3. The dashboard (Go TUI)

Location: `dashboard/` — `go build -o career-dashboard . && ./career-dashboard --path ..`

Stack: **Go + Bubble Tea + Lipgloss**, Catppuccin Mocha theme.

### Three screens

1. **Pipeline** (main list view)
2. **Report viewer** (renders individual `reports/{###}-*.md`)
3. **Progress analytics** (funnel, distributions)

### Pipeline screen

#### Columns / state per application

company, role, score, status, report path, job URL, archetype, TL;DR, remote policy, comp — latter fields **lazy-loaded** from report headers and cached.

#### Filter tabs

`ALL` · `EVALUATED` · `APPLIED` · `INTERVIEW` · `TOP ≥4` (score ≥ 4.0 excluding SKIP) · `SKIP`

#### Sort modes (cycled via `s`)

`score` · `date` · `company` · `status`

#### View modes

- **Grouped** — by status in order: interview > offer > responded > applied > evaluated > skip > rejected > discarded
- **Flat**

#### Keybindings

| Key | Action |
|---|---|
| `j` / `k` / `↓` / `↑` | Move |
| `h` / `l` / `←` / `→` | Switch tab |
| `s` | Cycle sort |
| `v` | Toggle view mode |
| `enter` | Open report in viewer |
| `o` | Open job URL in OS browser (`open` / `xdg-open` / `start`) |
| `c` | Open status picker (8 canonical statuses) |
| `g` / `G` | Top / bottom |
| `pgdn` / `pgup` / `ctrl+d` / `ctrl+u` | Half-page / full-page |
| `r` | Reload tracker |
| `p` | Open progress screen |
| `q` / `esc` | Quit |

### Progress screen

Renders: funnel · score distribution · conversion rates · weekly activity. Scrollable.

### Write-back

`c` (status change) mutates `data/applications.md` via `data.UpdateApplicationStatus` then reloads. This is the **only write action** from the dashboard.

---

## 4. Canonical data surface

### `templates/states.yml` — 8 canonical statuses

With multi-language aliases (case-insensitive):

| Canonical | Aliases |
|---|---|
| `evaluated` | `evaluada` |
| `applied` | `aplicado`, `enviada`, `aplicada`, `sent` |
| `responded` | `respondido` |
| `interview` | `entrevista` |
| `offer` | `oferta` |
| `rejected` | `rechazado`, `rechazada` |
| `discarded` | `descartado`, `descartada`, `cerrada`, `cancelada` |
| `skip` | `no_aplicar`, `no aplicar`, `monitor` |

**Format rule**: `applications.md` must contain exactly one value — no markdown bold, no dates, no extra text. Dates live in their own column.

### `config/profile.example.yml` — user profile schema

- **candidate**: `full_name`, `email`, `phone`, `location`, `linkedin`, `portfolio_url`, `github`, `twitter`, optional `canva_resume_design_id`
- **target_roles**:
  - `primary` — list of North-Star titles
  - `archetypes` — list of `{name, level, fit: primary|secondary|adjacent}`
- **narrative**:
  - `headline`
  - `exit_story`
  - `superpowers[]` (3–5)
  - `proof_points[]` of `{name, url, hero_metric}`
  - optional `dashboard: {url, password}` for demo access
- **compensation**: `target_range`, `currency`, `minimum` (walk-away), `location_flexibility`
- **location**: `country`, `city`, `timezone`, `visa_status`, optional `onsite_availability`

### File tree (what career-ops persists)

```
career-ops/
├── CLAUDE.md                       # Agent instructions
├── cv.md                           # User CV (SoR)
├── article-digest.md               # Proof points (overrides cv.md metrics)
├── config/profile.yml              # Structured profile
├── modes/_profile.md               # User-editable archetype overrides
├── data/
│   ├── applications.md             # Main tracker table
│   ├── pipeline.md                 # URL inbox (pending / processed)
│   ├── scan-history.tsv            # Scanner dedup log
│   └── follow-ups.md               # Follow-up send log
├── reports/
│   └── {###}-{slug}-{YYYY-MM-DD}.md
├── interview-prep/
│   ├── story-bank.md               # Cumulative STAR+R bank
│   └── {company-slug}-{role-slug}.md
├── output/
│   └── cv-{candidate}-{company}-{YYYY-MM-DD}.pdf
├── jds/                            # Offline JD files (local:jds/...)
├── batch/
│   ├── batch-input.tsv
│   ├── batch-state.tsv
│   └── tracker-additions/{id}.tsv  # Staged merges
└── portals.yml                     # Scanner config
```

---

## 5. Pipeline (the app) — feature surface

From `CLAUDE.md` + `JobApplication.swift` + the project structure:

### Data model (`JobApplication`)

Fields: `companyName`, `role`, `location`, `jobURL`, `status`, `priority`, `source`, `platform`, `interviewStage`, `currency`, `salaryMin`, `salaryMax`, `appliedDate`, `nextFollowUpDate`, plus `InterviewLog` relationships.

Enums: `ApplicationStatus`, `Priority` (high/med/low), `Source`, `Platform`, `InterviewStage`, `Currency`. All user-extensible via UserDefaults (case-insensitive dedup).

### Views

- Three-column `NavigationSplitView` (sidebar / grid / detail)
- `JobCardView` cards in the grid
- `JobDetailView` right panel
- `AddApplicationView` with **Manual / AI Parse** tabs
- Settings (theme, API keys, model selection)

### AI stack

- 3 providers: OpenAI, Anthropic, Gemini
- `WebContentFetcher` — URLSession primary, **WKWebView fallback** for JS-heavy sites
- `AIResponseParser` — JSON recovery (truncation, markdown fences, field-name variants, salary formats)
- `AIServicePrompts` — standardized prompts across providers
- Model catalog fetched live per provider, cached 24h
- AI parse = URL → extracted text → JSON → form fields

### Other services

- `KeychainService` — API keys via `kSecClassGenericPassword`
- `NotificationService` — follow-up reminders via `UNUserNotification`
- `PlatformDetectionService` — job-board URL detection + job ID extraction

### Sync / security

- SwiftData + CloudKit sync
- iCloud, CloudKit, Keychain, Network entitlements
- Custom values (statuses, sources, interview stages) user-addable

---

## 6. Feature comparison matrix

Legend: ✅ present · ❌ missing · 🟡 partial

| Capability | Pipeline | Career-Ops | Notes |
|---|---|---|---|
| **Intake: manual entry** | ✅ Full form with all fields | ✅ Tracker row edit | — |
| **Intake: AI parse from URL** | ✅ URLSession + WKWebView fallback, 3 providers, JSON recovery | ✅ Playwright-first for SPAs, WebFetch fallback, WebSearch last-resort | Career-ops' Playwright handles Workday, Ashby GraphQL, auth-walled SPAs that Pipeline's WKWebView will fail on |
| **Intake: URL inbox / batch paste** | ❌ | ✅ `pipeline.md` Pendientes → Procesadas flow | — |
| **Intake: portal scanner** | ❌ | ✅ 45+ companies, 3-tier (Playwright + ATS APIs + WebSearch), Greenhouse/Ashby/Lever/BambooHR/Teamtailor/Workday | Huge gap |
| **Intake: scan dedup** | N/A | ✅ Against scan-history + applications + pipeline | — |
| **Intake: batch / parallel eval** | ❌ | ✅ `claude -p` workers, resumable, lock-protected | — |
| **Scoring: priority** | 🟡 Manual high/med/low | — | Pipeline's priority is user-set, not derived |
| **Scoring: structured rubric** | ❌ | ✅ 1–5 across 6 weighted dims | **Core value prop gap** |
| **Scoring: thresholded automation** | ❌ | ✅ 4.5 → auto-draft answers, 3.0 → auto-PDF, <3.5 → skip | — |
| **Archetype detection** | ❌ | ✅ 6 archetypes from JD | — |
| **Legitimacy / ghost-job detection** | ❌ | ✅ Posting age, apply-button state, reposting count, layoff searches | — |
| **CV-to-JD gap analysis** | ❌ | ✅ Row-per-requirement table + 4-step mitigation per gap | Requires CV-as-model first |
| **Level strategy advice** | ❌ | ✅ Senior vs downleveled framings | — |
| **Compensation research** | 🟡 Free-text salary range | ✅ Glassdoor / Levels.fyi / Blind WebSearch with citations | Pipeline has the field, no research |
| **Personalization suggestions** | ❌ | ✅ Top-5 CV + top-5 LinkedIn edits | — |
| **CV as first-class model** | ❌ | ✅ `cv.md` + `article-digest.md` + `profile.yml` | Structural requirement for ~6 other features |
| **Tailored PDF generation** | ❌ | ✅ ATS-safe, keyword-injected, A4/letter by country, Canva MCP variant | On macOS `WKWebView.printOperation` + `UIGraphicsPDFRenderer` on iOS is the native path |
| **STAR+R story bank (cumulative)** | ❌ | ✅ `interview-prep/story-bank.md` — 5–10 master stories accumulate | — |
| **Interview prep dossier (per company)** | ❌ | ✅ Process / rounds / questions / signals from WebSearch | — |
| **Interview logging (post-hoc)** | ✅ `InterviewLog` entries | 🟡 Indirect via status transitions | **Pipeline wins** |
| **Interview stage enum** | ✅ First-class field | 🟡 Implicit in status | — |
| **Negotiation scripts** | ❌ | ✅ Salary framework, geo-discount pushback, competing-offer leverage | — |
| **Outreach: LinkedIn drafts** | ❌ | ✅ 3-sentence ≤300-char templates per target type | — |
| **Application form fill assist** | ❌ | ✅ Live Playwright detects active tab, drafts copy-pasteable answers | Hard for a native app — needs browser integration |
| **Follow-up: reminders** | ✅ Local `UNUserNotification` | ✅ Cadence engine with tiers | Roughly comparable on reminder |
| **Follow-up: email drafting** | ❌ | ✅ 3–4 sentences, quantified proof, new-angle-on-2nd-try, banned-phrase list | **Pipeline notifies; career-ops writes** — clear gap |
| **Follow-up: send log** | ❌ | ✅ `follow-ups.md` table | — |
| **Pattern / rejection analysis** | ❌ | ✅ Funnel, score-vs-outcome, archetype conversion, blocker analysis, auto-apply recommendations | Gated at ≥5 apps |
| **Deep company research prompt** | ❌ | ✅ 6-axis prompt generator | — |
| **Course / cert evaluator** | ❌ | ✅ `training.md` | — |
| **Project evaluator** | ❌ | ✅ `project.md` | — |
| **Canonical status list** | 🟡 User-extensible enum | ✅ 8 states with multi-language aliases | Pipeline more flexible; career-ops more normalized |
| **Custom sources / stages** | ✅ UserDefaults-backed | 🟡 Via prompt edits | Pipeline wins |
| **Dashboard / list UI** | ✅ Rich SwiftUI 3-column split | ✅ Go TUI with 6 tabs, 4 sorts, grouped/flat | Pipeline wins on visuals |
| **Dashboard filtering** | ✅ Sidebar filters | ✅ 6 tabs | Parity |
| **Progress analytics** | 🟡 Cycle stats bar (recent refactor) | ✅ Full screen: funnel, score dist, conversion, weekly activity | Career-ops deeper |
| **Cross-device sync** | ✅ CloudKit | ❌ (user BYO git) | Pipeline wins |
| **Secure secret storage** | ✅ Keychain | Via CLI env | Pipeline wins |
| **Multi-language UI** | ❌ English only | ✅ 8 language READMEs + mode translations (de/fr/ja/pt/ru/zh-cn/zh-tw/ko) | — |
| **Data portability** | 🟡 SwiftData container | ✅ Plain markdown/TSV/YAML in git | Career-ops wins |
| **Model catalog (live provider fetch)** | ✅ 24h-cached from each provider's API | 🟡 User picks model at CLI level | Pipeline wins |
| **Settings / preferences sync** | ✅ iCloud (recent commit `421e8fb`) | N/A | — |
| **LinkedIn CSV export import** | ✅ Recent pipelinekit support (`02063c5`) | ❌ | Pipeline wins |

---

## 7. What career-ops does *fundamentally differently*

These are architectural / philosophical differences, not just feature gaps.

### 7.1 It's a filter, not a tracker

Career-ops is tracker-on-the-side. The primary loop is **URL → evaluation → PDF → (maybe) apply**. The tracker is a side-effect for record-keeping.

Pipeline is **tracker-first**: the primary loop is add-row → watch-status. AI parse just populates fields.

**Implication**: to add career-ops-style value, Pipeline needs an explicit "evaluation" entity — either an extension to `JobApplication` or a sibling model — and a UI that makes the evaluation the focal point, not the row.

### 7.2 Scoring is load-bearing

Every downstream action in career-ops is gated on the 1–5 score:
- Auto-PDF at ≥ 3.0
- "Worth it" at ≥ 4.0
- Auto-draft form answers at ≥ 4.5
- Skip at < 3.5

Pipeline has no comparable signal. `priority` is user-declared, not derived.

### 7.3 CV is the system of record

`cv.md` + `article-digest.md` + `profile.yml` are read on **every** evaluation. They drive gap analysis, personalization, PDF keyword injection, and story-bank mapping.

Pipeline has **no CV concept at all**. This is the single biggest structural gap — it blocks ~6 downstream features.

### 7.4 Human-in-the-loop is enforced, not implied

The system drafts but never submits:
- PDFs (drafts, user reviews)
- Outreach messages (drafts, user sends)
- Follow-up emails (drafts, user sends)
- Form answers (drafts, user pastes)

Follow-ups are not marked "sent" until the user confirms. Canva commits only after user approves the thumbnail.

This is a **product principle** worth adopting even without the features — right now Pipeline's AI parse is a one-shot black-box populate; there's no preview/diff/approval surface.

### 7.5 Context compounds across applications

- STAR stories accumulate in `story-bank.md`
- Scan history compounds into ghost-job detection
- Patterns analysis improves with more data
- Story-bank mapping improves interview prep over time

Pipeline's data is **static per-row**. There's no cross-application intelligence — rejecting 10 Google interviews doesn't make the 11th evaluation smarter.

### 7.6 It's self-customizable by the same agent that runs it

README explicitly says: "The system is designed to be customized by Claude itself. Modes, archetypes, scoring weights, negotiation scripts — just ask Claude to change them."

This is cheap for career-ops because the "config" IS prose. For Pipeline (compiled Swift), equivalent flexibility requires either (a) a richer preferences UI or (b) a prompt/rubric-editing screen that users can tweak.

---

## 8. Opportunity ranking for Pipeline

Ordered by **leverage** (impact / effort):

### Tier 1 — structural, high-leverage

1. **CV as a first-class model** — blocks everything downstream. Add a `Resume` / `Profile` model with sections, bullets, tags, proof-points. One-time investment, unlocks: gap analysis, personalization, tailored PDF, story bank.
2. **Offer scoring + archetype detection** — the core "should I apply?" signal. Runs through existing AI providers. Natural UI: a new detail-panel card on `JobDetailView` showing 6 dims + global score + threshold recommendation.
3. **Structured evaluation report** (Blocks A–G) — persist per-application. Reuse existing `JobApplication` via a child `EvaluationReport` entity. Render as rich detail-view sections.

### Tier 2 — differentiation, moderate effort

4. **Tailored CV / PDF generation** — requires CV model + template + keyword extraction. Native path: `WKWebView.printOperation` (macOS) / `UIGraphicsPDFRenderer` (iOS) with an HTML template. **Don't need Playwright.**
5. **Interview prep dossier + story bank** — append-only store next to `InterviewLog`. Dossier is per-company; story bank is global to the user.
6. **Follow-up drafting (not just reminding)** — Pipeline already has the date trigger via `nextFollowUpDate` + `NotificationService`. Add a "Draft follow-up" button that calls existing AI services with a structured prompt; show draft, let user copy/send/mark-sent.

### Tier 3 — platform features, larger scope

7. **Portal scanner (Greenhouse / Ashby / Lever)** — all three have public JSON APIs, no Playwright needed for those three. Runnable as a background `URLSession` task on macOS (BGTaskScheduler on iOS is limited). Dedup against existing `JobApplication` rows by normalized company+role.
8. **Pattern analysis** — only useful once enough data exists. Implement server-side style aggregation in SwiftData once ≥ N applications have post-Applied statuses.
9. **LinkedIn outreach drafts** — small scope, high utility. Just a prompt that takes `JobApplication` + target-type → 300-char output. Add a share-sheet action.

### Tier 4 — nice-to-have / high effort

10. **Application form fill assist** — hard on native. Would require a browser extension companion or a macOS Accessibility-API integration. Not a short-term bet.
11. **Batch evaluation** — a GUI doesn't need this as much as a CLI does. Users evaluate interactively.
12. **Multi-language UI** — Localize once the feature set stabilizes.
13. **Negotiation scripts** — pure prompt, small scope, but lower-frequency use than the core loop.

---

## 9. Specific implementation notes (Pipeline-side)

### 9.1 Where the CV model would fit

- New file: `Pipeline/Models/Resume.swift` with `@Model final class Resume` (CloudKit-synced; single-instance per user)
- Sections: `summary`, `experience[]` (with bullets that have `tags[]`), `projects[]`, `skills[]`, `education[]`
- Companion: `ProofPoint` entity with `{name, url, heroMetric}` — populate once, reuse per evaluation
- Add `ResumeEditView` under `Views/Settings/` (CV is profile-level, not per-application)

### 9.2 Where scoring would live

- New `@Model final class EvaluationReport` with relationship to `JobApplication` (1:1, cascade-delete with app)
- Fields: `overallScore`, `matchScore`, `northStarScore`, `compScore`, `culturalScore`, `redFlagsScore`, `archetype`, `legitimacy`, `blockA_summary` … `blockG_legitimacy` (rich text or structured)
- UI: new detail-panel section in `JobDetailView`, behind a "Run evaluation" button that requires a `Resume` to exist
- Threshold chip coloring (4.5+ green → <3.5 red) on `JobCardView`

### 9.3 PDF generation path

- `Pipeline/Services/PDFService/` — new directory
- HTML template bundled as resource (single-column, Space Grotesk/DM Sans)
- Template placeholders filled with `Resume` + `JobApplication` + extracted keywords
- macOS: `WKWebView.printOperation(withPrintInfo:)`
- iOS: `UIGraphicsPDFRenderer` rendering a `UIView` built from the HTML

### 9.4 Where the story bank lives

- `@Model final class InterviewStory` with fields: `situation`, `task`, `action`, `result`, `reflection`, `tags[]`, `linkedApplications[]` (back-ref)
- User-level, not per-application
- New view under `Views/InterviewPrep/`
- Auto-populate on evaluation — each `EvaluationReport.blockF` extracts/drafts stories and offers to add them to the bank

### 9.5 Follow-up drafting

- `nextFollowUpDate` already exists on `JobApplication`
- `NotificationService` already schedules the ping
- Add: `FollowUpDraftService` that takes a `JobApplication` + its latest `EvaluationReport` + follow-up count → drafts an email via existing AI providers
- UI: new button on `JobDetailView` → sheet with draft, "Copy", "Open in Mail", "Mark as sent"
- Persist send history as `@Model FollowUpLogEntry` with `{date, channel, contact, notes}` — mirrors career-ops' `follow-ups.md`

---

## 10. What *not* to copy from career-ops

- **File-based persistence** — career-ops is a CLI on a dev's laptop. Pipeline has SwiftData + CloudKit. That's a better substrate for a GUI app; don't regress to plain files.
- **Multi-language prompt copies** — `modes/de/`, `modes/fr/` etc. are copy-pasted markdown. A native app should localize with `String Catalog`, not duplicate prompt files.
- **Go TUI screens** — Pipeline already has richer SwiftUI equivalents. The *analytics content* is worth copying; the TUI implementation is not.
- **14 separate "modes"** — the mode structure exists because Claude Code loads one prompt at a time. Pipeline's UI can compose evaluation + PDF + tracker in one flow without artificial boundaries.
- **Playwright form-fill** — hard on native, and the legal / ToS surface is murkier when shipped in a consumer app than when run locally on a dev's machine. Defer.

---

## 11. Open questions / unknowns

1. **Is the CV modeled per-version or as a living doc?** Career-ops uses a single `cv.md` that gets tailored at PDF-render time. Pipeline users may want CV versioning (esp. if they have multiple archetypes). TBD on whether `Resume` should be a single instance or many.
2. **How much of the evaluation rubric should be user-editable?** Career-ops expects users to ask Claude to change scoring weights. In Pipeline, do we ship a fixed rubric or expose weight sliders?
3. **What's the analogue of `modes/_shared.md`?** It encodes global behavior (banned words, rules). In Pipeline, is this a `PromptConfiguration` model? Hardcoded constants? A Settings screen?
4. **Where does batch/parallel fit in a GUI?** A user doing 10 URLs at once would want queue visibility. Reuse the existing sidebar filter ("Evaluating…") or new surface?
5. **Does Pipeline want outbound send (Mail / LinkedIn)?** Or is "copy to clipboard + open native composer" sufficient? Career-ops chooses the latter, explicitly.

---

## 12. TL;DR

**Career-ops is a scoring-first job-search filter that happens to keep a tracker.** Its highest-value features — 1–5 weighted rubric, CV-vs-JD gap analysis, tailored PDFs, STAR+R story bank, draft-then-approve follow-up emails — all depend on one structural prerequisite Pipeline doesn't have: **a CV as a first-class modeled entity**.

**Pipeline is a tracker-first GUI app** with richer UX, sync, and secrets management. Its AI parse is a one-shot populate — there's no evaluation, no scoring, no accumulated context across applications.

The shortest path to closing the gap:

1. Add a `Resume` / `Profile` model
2. Add an `EvaluationReport` entity with a 6-dimension rubric
3. Surface the score prominently on `JobCardView`
4. Generate tailored PDFs via native `WKWebView.printOperation` / `UIGraphicsPDFRenderer`
5. Build the story bank once evaluations start producing stories
6. Turn follow-up notifications into drafted emails

Everything else (portal scanner, pattern analysis, outreach drafts, negotiation scripts, interview dossiers) becomes incremental once those six are in place.
