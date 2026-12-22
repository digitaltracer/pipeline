# Plan: share a job to Pipeline from any iPhone app

22 December 2026. Approved by the owner. Status: both phases built and tested on the simulator on 22 December 2026, not committed. Still to do by the owner: build once from Xcode for the phone, which registers the new bundle id `io.github.digitaltracer.pipeline.share`, and the checks at the end of this plan.

## What the owner gets

In LinkedIn, Safari, WhatsApp or any other app: tap Share, tap Pipeline. A small panel slides up over that app. Pipeline itself does not open.

1. The panel says the job is saved and that Pipeline is reading it.
2. If the user waits, it shows company, role and match score, with the main gaps.
3. The user closes it and is still in the app they came from.

If the panel is closed before the score is ready, nothing is lost: the job is already saved and Pipeline finishes it the next time it opens.

## Decisions already made

- A panel in the share sheet, not a jump into the app. No unofficial tricks to open the app.
- A shared job is saved straight away, with an Undo in the panel. No form to confirm.
- Save first. The shared content is on disk before any network or AI call starts.
- Only the app writes to the SwiftData store. The panel puts captures in a queue in the app group and may read, never write, the store. The app turns finished captures into Saved applications, once each, even if it is stopped halfway.
- A job that can't be read (a blocked LinkedIn page, a link with no text) is still saved, marked as needing details, with a clear way to add the text later. Never invent a company, role or score.
- A job already tracked shows as already in Pipeline instead of being added twice. DiscoveryURLCanonicalizer already normalises LinkedIn, Indeed and Naukri links.
- With app lock on, the panel saves but shows no score and nothing about existing applications, as the App Intents already do.
- No LinkedIn crawling: one ordinary fetch of a link the user shared, as the app does today, and no sign-in workarounds.

## Phase A: scoring that works on the phone

1. Pasted links keep the full job text. Today the parsing prompt asks for at most 1,500 characters and that summary is what gets scored (AIServicePrompts.swift, AIParsingViewModel.applyToViewModel). Page text is separately capped at 15,000 characters.
2. A new job gets its match score on iPhone without a tap. Today only the Mac's MainView calls JobMatchScoringCoordinator.processEligibleApplications. Move the trigger to where both platforms share it.
   - It must not run up a bill. On iPhone, score only jobs that have a description and have never been assessed; leave re-scoring of old ones as it is. Avoid the Mac and iPhone both paying for the same job where practical, and say what remains.
   - Launch work has crashed before from SwiftData use off the main actor, and views below ContentView run their tasks twice. Read the comments in ContentView and the crash fix notes in .agents/tasks/pipeline.md.
3. The Shortcuts recipe's prompt allows the job description (integrations/shortcuts/README.md).

## Phase B: the share panel

- A new iOS share extension target, embedded on iOS only, in the existing Pipeline scheme. Its deployment target matches the app.
- Accepts a link, selected text, and a Safari page (with the page's text through JavaScript preprocessing).
- Shared logic (queue, state, turning a capture into an application) goes in PipelineKit with tests.
- The panel uses the app's design tokens and matches the look of the app in light and dark, with large text and VoiceOver labels.
- To settle early, by checking and not by assuming: whether the extension can read the API key (keychain access group), which provider, model and preferences it should use (they are in the app's own UserDefaults today), how it reads the resume, and its memory use.

## Not in this run

Screenshots, PDFs, match scores for assistants, sending assistant-found jobs to Discover, a hosted inbox, the Action Button, Mac sharing.

## Checks

- PipelineKit tests: full text kept; queue survives being stopped at each step; the same capture is never saved twice; duplicates; undo before and after the app has picked it up; unreadable link; app lock.
- All existing tests pass. Mac and iPhone simulator builds succeed.
- UI tour additions: the real share sheet driven from Safari on the simulator with a local test page, for the scored, needs-details, already-saved and app-lock cases, plus the job appearing in Pipeline with its score. Light and dark. Screenshots opened and looked at.
- AI replies in tests are canned. No real API key is read or used.

## Waiting for the owner's phone

- Saved AI keys: in the simulator, the code a phone runs could save a key and then not read it back. That is fixed, but nobody has seen the problem or the fix on a phone. Once the owner's phone confirms it, add to the changelog under Fixed: "Fixed saved AI provider keys not being readable on a real iPhone, which left AI features unavailable there."

## Found, not fixed

- Google Calendar's saved sign-in uses the same keychain lookup that failed for AI keys.

## Can't be checked here

What LinkedIn, Naukri and WhatsApp hand over, how long a real score takes, and running on a physical iPhone. The owner does these.

## Follow-up: AI requests and search cycles

Approved by the owner on 22 December 2026. Status: built and tested with a stub on 22 December 2026, not committed. No live model has been called.

The owner may use an OpenAI key, an Anthropic key, or a custom domain that passes requests to either. AI features must work with all three without the owner having to know which model accepts what.

### What the provider docs say (read 22 December 2026)

- OpenAI: `max_tokens` is deprecated, and o-series "and some other reasoning models reject it"; use `max_completion_tokens`, which covers reasoning and visible output. `temperature` must be left out when a model requires the default. OpenAI suggests reserving at least 25,000 tokens for reasoning and output. https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create and https://developers.openai.com/api/docs/guides/reasoning
- OpenAI model pages: gpt-5, gpt-5-mini and o4-mini are shut down; gpt-4.1 (32,768 output) and gpt-4o (16,384 output) are deprecated.
- Anthropic: `max_tokens` covers thinking and text together. Current models (Opus 5.6, Sonnet 5.6, Fable 5.2 and others) always think and refuse to have it turned off, so a small limit can be used up before any answer. From Claude 4.7 on, only a temperature of 1 is accepted. https://platform.claude.com/docs/en/build-with-claude/thinking/reference/configuration
- Anthropic: every model in the app's built-in list (Sonnet 4.5, Opus 4.1, Sonnet 4, 3.7 Sonnet, 3.5 Haiku) is retired on Anthropic's own API. https://platform.claude.com/docs/en/about-claude/model-deprecations

### AI requests

1. A request a model refuses only because of a parameter (the output limit's name, its size, or temperature) is corrected and sent again, for OpenAI, Custom and Anthropic, and for Gemini's output limit. What was learnt is remembered per service and model while the app runs, so it isn't refused each time. Any other refusal is still sent once and never repeated.
2. Output limits leave room for thinking. Small ones (job reading at 2,000, web search at 900 and similar) are raised where the answer could be squeezed out. An answer cut off by the limit is reported as that, not as an unreadable reply.
3. The built-in model lists hold only models the providers' docs show as available. They are used until the live list loads. A model the owner has already chosen is never changed for them.

### Search cycles

1. Jobs saved from Discover, by an assistant import, and by the Chrome and Safari extensions join the active search cycle, as jobs added by hand do.
2. The launch step that adopts jobs without a cycle puts them in the active cycle when there is one, instead of creating a second active one.
3. Existing data is not rearranged. Say in the report what an owner who already has two active cycles would see and how they could fix it.
