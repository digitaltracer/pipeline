# Plan: share a job to Pipeline from any iPhone app

22 December 2026. Approved by the owner. Status, 23 December 2026: everything in this plan is built, tested on the simulator and running on the owner's phone. Both phases and the follow-up on AI requests and search cycles are committed and pushed. The work since then is not committed: outages, LinkedIn pages, screenshots and 'Save to Pipeline'. What nobody has tried is listed under 'Not checked yet'.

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
- No LinkedIn crawling: one look at a link the user shared, in a web view where a site refuses a plain download, and no sign-in workarounds.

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

## On the owner's phone

23 December 2026: the first run worked with their own key and custom domain. The saved key survives a relaunch, and a page shared from Safari was scored in 27 seconds. An outage of their AI service then showed that the app gave up on a waiting job after three tries. It now keeps waiting, and jobs stuck by that version recover.

Later the same day, on the final code:
- Both jobs stuck by the outage filled in and were scored within seconds of opening the app.
- The LinkedIn job saved as 'Needs details' filled in from the real page within 12 seconds, and a new LinkedIn job was read in under 5 seconds.
- 'Save to Pipeline' was on by itself and visible in LinkedIn's list without scrolling. A new LinkedIn job through it was scored in 15 seconds, and the same link through both ways stayed one job.
- Five overlapping LinkedIn screenshots shared from Files, newest first, gave one text in the right order without repeats, in 13 seconds. iOS did not end the panel.

## Found, not fixed

- Google Calendar's saved sign-in uses the same keychain lookup that failed for AI keys.

## Not checked yet

On a phone:
- Ten screenshots at once. The simulator peaked at 135 MB, and iOS may end the panel near 120 MB; the pictures are saved first, so the app would read them.
- Sharing from Photos (works in the simulator) and from the screenshot editor (can't be opened there).
- App lock (works in the simulator).
- What Naukri and WhatsApp hand over.

Anywhere:
- A live model through an OpenAI or Anthropic key. The phone runs used a custom domain.
- The web view's own user agent on the Mac against real sites.
- The real Chrome and Safari extensions joining the active search cycle.
- Selected text through 'Save to Pipeline', and its panel at large text sizes.

## Follow-up: AI requests and search cycles

Approved by the owner on 22 December 2026. Status: built, tested with a stub, committed and pushed. Reading and scoring also work with a live model on the owner's phone, through a custom domain; an OpenAI or Anthropic key has not been tried.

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

## Follow-up: LinkedIn and screenshots

Approved by the owner on 23 December 2026. Work on top of report 8, uncommitted.

Status, 23 December 2026: both parts built, tested on the simulator and confirmed on the owner's phone, not committed. Found while building part 2:
- The phone's text recognition doesn't know ₹ and reads it as a 2. It is put back where the digits prove it; otherwise no salary is taken from a screenshot unless it names a currency.
- Text recognition needs around 100 MB by itself. In the simulator the panel peaked at 135 MB with 10 screenshots, and iOS may end it near 120 MB on a phone. The pictures are saved first, so the app reads them then. On the owner's phone five screenshots were read and iOS did not end the panel; ten are untried.
- Files hands pictures over newest first, so their order is worked out from what they share, then from the time taken, the file date and the order shared.

### Measured on the owner's iPhone (iOS 27, LinkedIn 9.32), not assumed
- LinkedIn's Share hands over one `public.url`, of the form https://www.linkedin.com/jobs/view/<id>/. No title, no text.
- A plain URLSession request for it gets HTTP 429 with an empty page, with or without the browser user agent. The panel then says 'Saved, needs details'.
- A WKWebView in the share extension, non-persistent data store, default user agent, no sign-in, gets the public page: a title of the form '<role> at <company> — <place> | LinkedIn Jobs', 10,755 characters of text, the whole 5,591-character description in `.show-more-less-html__markup`. 2.6 seconds, extension memory 18 MB (web content runs in its own process).
- LPMetadataProvider also works there but only gives the title, so it isn't needed.
- Outside Safari the share sheet can be full height; the panel looked right over it.

### 1. Read blocked pages with a web view, in the panel and in the app
- When the plain download is refused (403, 429, 999) or has no usable text, load the link once in a web view and read it. Same code in the panel and in the app's pass. This replaces the plan's 'no web view' line.
- One load per try, non-persistent store, the web view's own user agent (don't claim to be another browser), no sign-in, no cookies kept, no clicking through walls. If the page is a sign-in or challenge page, it is unreadable, as now.
- For known hosts that always refuse the plain request, going straight to the web view saves a refused request. LinkedIn is one.
- Prefer the posting's own block when the page has one, else the page text, so 'similar jobs' and sign-in prompts don't reach the AI. The full text rule from Phase A still holds.
- The web view must be torn down before scoring starts and when the panel closes. Limit the wait. Measure memory again on a heavy page.
- Jobs already saved as 'Needs details' because LinkedIn refused should get this once at the next opening. The owner has one.
- The app's existing web view fallback claims to be Chrome on a Mac. Use the web view's own user agent there too, unless a test shows that breaks a site it was added for.

### 2. Share screenshots
- The share sheet offers Pipeline for images: one or several, up to 10. Text is read on the device with Vision. The images are not sent anywhere and not kept after reading.
- Several screenshots of one posting become one text: in the order shared, with the overlap between neighbours removed.
- The text then goes the same way as shared text: saved first, read, scored, Undo.
- Nothing links a screenshot to a link shared before. If company and role match a job saved in the last day that has no description, fill that job instead of adding a second one, and say so. When unsure, save separately.
- Too little text or not a job: 'Saved, needs details' as now, never an invented company or role.
- Large images: scale down before reading and keep one in memory at a time. Measure with 10 full-size screenshots.
- Photos and the screenshot editor both share images; the activation rule must cover both and must not hide Pipeline for links, text or pages.

### Checks
Package tests for both, with canned pages and generated images. Share walks for: a page that refuses the plain request but loads in a web view, a sign-in page, one screenshot, three overlapping screenshots, and a screenshot completing a job saved without text. All earlier walks, package tests and builds. Don't contact LinkedIn from tests. I do the runs on the owner's phone.
Report 9 after part 1, so I can try it on the phone while you build part 2. Report 10 after part 2.

### 3. 'Save to Pipeline' in the share sheet's action list

Status, 23 December 2026: built, tested on the simulator and confirmed on the owner's phone, not committed.

Asked for by the owner on 23 December 2026. On their phone Pipeline sits behind More in the row of apps, while entries such as 'Find on District', 'Ask ChatGPT' and 'Find products on Amazon' are in the list of actions, visible in LinkedIn without scrolling.

- An iOS action extension called 'Save to Pipeline', with a template icon, that opens the same panel and does exactly what the share extension does: links, text, Safari pages and images. One shared implementation, no second copy of the panel or of the input reading. The share extension stays.
- Same app group and keychain group, same rule that only the app writes to the store, embedded on iOS only, in the existing scheme.
- Sharing the same job through both is still one job.
- Say what iOS does with a newly installed action: whether it shows by itself, where, and whether the owner has to turn it on under Edit Actions.
- Share walks: the action from Safari on a page and on a link. Check that Pipeline still appears in the row of apps.
