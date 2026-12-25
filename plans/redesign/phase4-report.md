# Phase 4 report: Discover and Insights

## What changed

- **Discover, iPhone** (PhoneDiscover):
  - The header has a caption ("Checked 20 minutes ago · 14 boards"), the large title on one line (it no longer wraps to "Discov-er"), and two round buttons: Watchlist, and Check for new postings, which shows a spinner while a check runs.
  - Under it: "N new postings, best match first." with the Jobs by Adzuna mark on the right whenever an Adzuna posting is listed.
  - Warning and notice lines from the last check follow, as amber or grey state lines. They are the same lines as before: failed boards, feed errors and notices, boards that seem gone, storage errors.
  - When the search profile is empty, a line explains that ranking is by recency and links to the search profile.
  - Each posting is a card with title, company, place and age, a score ring, a three-line excerpt, Save (ink) and Dismiss, the eligibility on the right, and an underlined "via Remotive ↗" line. That line opens the posting at its source: the feed's attribution page for feeds, Adzuna's page for Adzuna, the company board for board postings.
  - Empty states keep their text and actions: "No watched companies" with Add companies, and "No new postings".
- **Discover, Mac** (MacDiscover):
  - The list column has the title with the posting count, Watchlist and Refresh, the "Checked … across N boards. Best match first." line with the Adzuna mark, the warnings, and rows with title and meta, eligibility and the ring. The selected row is inset.
  - A footer explains where scores come from and links to the search profile. Rows also have a context menu with Save, Dismiss and Open posting.
  - The selected posting shows on the right: title, meta with "posted …", a large ring, the eligibility with one line on what was checked, "From the posting" with the full description (selectable), the pay text if the posting has one, the via link, and Save, Dismiss and Open posting.
- **Discover, kept as before:** the Saved and Possible Duplicate alerts with their buttons, the save error alert, and the reload rules. Dismiss and Save behave as before.
- **Watchlist** (no board) keeps its form and sections. Headings are sentence case, Check board and Check are quiet buttons, Approve is ink, Unwatch and Reject are red text, warnings are amber, and the background is the ground colour. The example link in the field no longer renders as a blue link.
- **Insights screen** (`InsightsView`):
  - The whole page is one scroll view, as on the boards. The header, tabs and window chips scroll with the content.
  - iPhone: the active cycle's name as the caption, the large title, a round Cycles and goals button, then the Search / This week / AI spend control.
  - Mac: title and "cycle, since 1 October", the window chips (Search only), the tab control at 280pt, and a Cycles and goals button.
  - Insights owns the Cycles and goals sheet, so it opens from the header on every tab.
- **Search** (old Dashboard; PhoneInsights and MacInsights):
  - **From the board:**
    - Window chips: This week, This month, This cycle.
    - The response rate is the one large figure. Its digits roll when the window changes (`contentTransition(.numericText)`); under Reduce Motion they cross-fade. Below it: "of applications got a reply." and the change against the previous window ("Up 8 points on last month.", or "Since 1 October." for a first cycle).
    - Submitted, interviews and offers as three figures between hairlines.
    - Where applications stand: one stage-coloured bar per stage. Under it, reply, interview and offer rates as a line on iPhone and as three figures on Mac.
    - Goals, with an empty state that opens Cycles and goals. On Mac, checklist tasks done is a third row, as on the board.
    - When you applied: 12 weeks by 7 days in ink at four strengths.
    - Average time in a stage, with stage-coloured bars.
    - This week's read: an ink panel with the latest digest's insight and "Open this week".
    - Pay: average asked and offered, plus the posted-pay histogram. It is on the Mac board; on iPhone it is the first section after the board's content.
  - **Then every other Dashboard section, in the same language:**
    - Pay: the base currency, and the exchange-rate status as an amber line when cached rates were used or amounts couldn't be converted.
    - Referrals: the interview line, plus referred applications, interviews from referrals, referrals received and conversion. This includes the old "Referral wins" card.
    - Rejection learnings: logged against rejected, the missing-log and stale-analysis messages, and Pattern and Recovery once there are fresh learnings.
    - Checklist: done of total with a bar, open, overdue and the change line.
    - Match scores: average match with a ring, and how many scores are out of date (the old "Avg Match" card).
    - Search cycle: the active cycle's counts by stage (the old cycle bar), and a Cycles and goals button.
  - The loading and empty states remain, and the empty state still has the onboarding checklist, Add application and Cycles and goals.
  - **Layout:**
    - iPhone: sections on the page between hairlines, sentence-case headings, no gradients and no uppercase eyebrows.
    - Mac: the board's card grid. The other sections continue as cards in rows of three and two, and rows stack when the window is narrow.
    - Every section is its own small view, built through `DeferredSection` (moved to `InsightsParts.swift`).
- **This week** (old Weekly Digest; PhoneDigest; Mac uses the same structure at Mac density, up to 760pt wide):
  - The week's range and when it was generated. A stale digest says so in amber, and Generate now shows when the latest week is missing (as before).
  - Then the insight with its evidence, and the six figures as a two-column list with hairlines.
  - Supporting signals as rows, and Next week's actions in a card. Each action has an icon, its line ("Overdue" in amber when late) and Open.
  - The next digest time, and Digest alerts On/Off, which opens Settings.
  - Earlier digests are rows that expand in place to the full digest.
  - Opening from a notification still highlights the digest with an ink outline. For an earlier digest it also expands it.
- **AI spend** (old Cost Center; PhoneSpend; Mac uses the same structure at Mac density):
  - Period chips: 7, 14 and 30 days, and All time. The old Clear button is gone; All time is what it did.
  - The total cost as the one large figure, with tokens and calls beside it.
  - By provider as ink bars, by feature as labelled progress rows, and by model as rows with calls, tokens and cost, or "No price".
  - Recent calls: the newest five as stacked rows (feature · company, time · model, cost, tokens). "See all N calls" opens the full log for the period in a sheet; before, the log showed 20.
  - The missing-price line: amber lead, which models and how many calls.
  - A row opens the price table editor in its own sheet. It keeps the same behaviour: add or update a model with provider, model and input and output rates, edit any rate in place (saved as you type), remove one, reset to defaults. Default rates are still seeded on first open.
- **Cycles and goals sheet** (no board) keeps its structure: the active-cycle card, New cycle, Goals and All cycles, plus the import picker.
  - Restyled with sentence-case headings and tags, ink instead of green for the active cycle, amber for the warning banner, and Phosphor icons.
  - The import picker uses the round check.
  - On iPhone each cycle's state and count sit under its name, so the name no longer breaks mid-word.
- **iPhone shell:** Discover and Insights hide the system bar and get the ground strip behind the status bar, like Today and Pipeline.
- **Tour:**
  - `UITestSupport` (DEBUG only) adds three Discover postings to an in-memory discovery store. They are a feed posting, an Adzuna posting and a job alert, one for each eligibility. The tour therefore no longer reads the device's own Discover store.
  - It also seeds two more applications (one interviewing from three weeks ago, one applied today, both with pay) so the windows differ, and five AI calls, one of them on a model with no price.
  - Tour steps follow the new labels (`cycles-goals`, "Generate now"). They also capture the response rate rolling to This cycle, and the price table.
- CHANGELOG redesign bullet extended; `plans/redesign.md` Status updated.

## How I checked

- **Builds.** macOS and the iOS simulator both build (`build-for-testing`), with no warnings from the files I changed.
- **PipelineKit tests.** `swift test` passes all 331 tests in five of six runs. In one run, two Google Calendar tests failed (`googleCalendarDeleteEventUsesDeleteMethod`, `googleCalendarCreateEventEncodesMutationPayloadAndParsesResponse`, "invalidResponse"). They look like two tests racing on a shared mock request handler. This phase doesn't touch PipelineKit, so I left them; worth a look separately.
- **iPhone tour, light, full run:** 20 of 20 passed, 314 shots. That run showed the issues below, which I fixed:
  - the Discover caption truncated to "Nothing watched…";
  - the watchlist's example link drew as a blue link;
  - zero counts drew a stub bar;
  - empty Match scores and Checklist read oddly;
  - digest ranges read "22 to November 28" in US English (they now use the locale's interval format, "November 22–28");
  - the cycle row in Cycles and goals broke the name mid-word;
  - the missing-price line said "1 call that are".
- **iPhone tour, light, full run again** after adding the seed applications: 20 of 20 passed, 308 shots. Today and Pipeline show the extra rows normally.
- **iPhone tour, dark** (sections, workspaces and the long tour): 3 of 3 passed. Ink, surfaces, stage bars, the read panel and the score rings read correctly.
- **Compared with the boards:**
  - Discover with PhoneDiscover; Search with PhoneInsights; This week with PhoneDigest; AI spend with PhoneSpend.
  - Also seen: the price table, Cycles and goals, the import picker and the watchlist.
  - Switching to This cycle moves the response rate from 0% to 50% with the figures and bars updating. The tour's screenshot came after the roll had settled, so the roll itself isn't captured in a frame.
- **Mac tour and the Command-N test:** both passed (about 4 minutes; the run takes over the screen). I looked at:
  - Discover (list, selected posting panel, footer) against MacDiscover;
  - Search against MacInsights, with the remaining sections as cards below;
  - This week and AI spend at Mac density;
  - Cycles and goals.
  - A dark rectangle sits over the same spot of the screen in every Mac shot. It's a system overlay on the display, not part of the app.
  - The Mac run reads real UserDefaults, so pay shows in INR there.

## Differences from the boards, and why

- **Mac response-rate line.** MacInsights draws a 12-week response-rate line under the figure. The analytics have no weekly series, and adding one is a service change, so it isn't drawn.
- **Mac "Replies take about six days. Follow-ups are scheduled for day seven."** The data behind time in a stage is days since applying for applications still in each stage, not reply time. The caption says that instead.
- **"See referral openings"** on the read panel is "Open this week": the panel shows the digest's insight, which isn't always about referrals.
- **Mac Search continues as cards.** The brief says the remaining sections follow "in the same language"; on Mac that language is the board's cards, so they continue the grid. iPhone uses sections between hairlines.
- **Goals heading.** It reads "Goals this week" only when every goal is weekly ("this month" when all are monthly). With mixed goals it is "Goals", and each row shows its period.
- **Generate now** shows only when the latest week has no digest, as before; on the board it is always there. Generating again for a week that has a digest does nothing.
- **Digest alerts** opens the Settings list rather than the Notifications pane: there is no entry point for that pane yet (Phase 5).
- **Discover iPhone has no Open posting button**, as on the board. The via line opens the posting.
- **Adzuna rows** show "via Adzuna" like the board, and the Jobs by Adzuna mark is in the header whenever an Adzuna posting is listed. Before, each Adzuna row also carried the mark.
- **Feature names in AI spend** keep the app's stored titles ("Resume Tailoring"), which are title case.
- **The Discover badge** in the dock is still the dot with the count as its VoiceOver value (deferred since Phase 2; the board has no badge).

## Owed

- One run of Insights > Search on the physical iPhone. Its sections are small views built through `DeferredSection`, and the page uses a plain stack, but only a device shows the smaller main-thread stack. The application screen's device check from Phase 3 is still owed too.

## Screens with no board in this phase

The watchlist and its board confirmation sheet, the company suggestions section, Cycles and goals with the import picker, the price table editor and the full call log. Each keeps its structure with the new type, colour and components.

## Files

- New: `Pipeline/Views/Shell/InsightsParts.swift` (shared Insights pieces and `DeferredSection`), `InsightsSearchView.swift` (Search), `DiscoverParts.swift` (Discover card, row, panel, Adzuna mark). All three are registered with prefix `D650…`. Also new: this report.
- Rewritten: `Views/Shell/InsightsView.swift`, `Views/Main/DiscoverView.swift`, `WeeklyDigestView.swift`, `CostCenterView.swift`.
- `Views/Main/DashboardView.swift` is now `CyclesAndGoalsSheet.swift`: the old Dashboard body is gone, and the sheet and import picker remain (renamed in `project.pbxproj`). A copy of the old file is in the session scratchpad.
- Restyled: `DiscoveryWatchlistView.swift`, `DiscoverySuggestionsSection.swift`.
- Wiring: `ContentView.swift` (Insights and Discover without the system bar, status-bar strip, digest settings link), `MainView.swift`.
- Tour support: `Services/DiscoveryCoordinator.swift` (DEBUG-only in-memory store under the tour), `Utilities/UITestSupport.swift`, `PipelineUITests/PipelineTourUITests.swift`.
- Docs: `CHANGELOG.md`, `plans/redesign.md`.

## Phase 4 follow-up (after review)

- **Pay histogram.** Each bar is capped at 56pt wide on iPhone and 96pt on Mac, with its label under it on the same column, and the row starts at the leading edge. A single pay band is now one modest bar instead of a block the width of the section. Seen in a light iPhone run of the sections test (passed).
- **Mac window toolbar removed.** The appearance toggle and the plus button are gone, along with the toolbar's helper code (`MainView`).
  - New application is in the sidebar and on ⌘N, and appearance is in Settings.
  - The plus button also added a contact when Contacts was showing, and on Mac that was the only way to add one once the list had any contacts. The Mac Contacts header now has a "New contact" button. It uses the label the Mac tour already clicks, so the tour step still works. Phase 5 should fold it into the Contacts redesign.
  - Built, but not seen on screen: I didn't run the Mac tour a second time this phase.
- Both platforms build. `swift test` passes all 331. The Google Calendar flake is noted and left for the owner.
