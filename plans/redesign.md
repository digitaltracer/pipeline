# Redesign: "Ink & Signal"

The owner approved a full visual and navigation redesign of Pipeline for iPhone and Mac. This file is the brief for building it in SwiftUI. Work in phases; each phase ends with a report and waits for a go-ahead.

## Status

- Design: done, 41 boards. Canvas: https://claude.ai/artifact/FQonweFnQT5iZjZfRbcTzy
- Build: Phases 1, 2 and 3 accepted; Phase 3b done and appended to `plans/redesign/phase3-report.md`. Phase 4 (Discover and Insights) accepted, with a follow-up appended to `plans/redesign/phase4-report.md`. Phase 5 (Toolkit and Settings) accepted: `plans/redesign/phase5-report.md`. Phase 6 (first run, lock and motion) built and checked: guided tour, lock screen, the motion moments, pinned tabs, the consistency pass and the sweep, with the checks in `plans/redesign/phase6-report.md`. iPhone light batch, iPhone dark and the Mac tour pass; the Phase 6 device pass on the iPhone 11 passed 3 of 3 (isolated store). The report ends with the one not-done list for the whole redesign.
- Phase 1: tokens, components, Phosphor icons in the asset catalog, accent swapped to ink. Six non-default theme styles: retuned in Phase 5.
- Phase 2: iPhone dock and five sections, Today on both platforms, Toolkit hub, Insights hosting the old three screens, Mac sidebar. Mac seen in the Phase 3 Mac tour.
- Phase 3: lists, flow bar, sort-and-filter sheet, Mac list and board; application header and five tabs with Match, People and Docs rebuilt to their boards; one-form New application; Log activity; Command-N on Mac. 3b: on iPhone the application is pushed in the current tab. iPhone tour passes light and dark. Mac tour and Command-N test pass with the rebuilt sections. Owed: one run of the application screen on the physical iPhone.
- Phase 5: Resume, Prep, Contacts and Compare offers to their boards on both platforms; five-segment scores replace stars; six Settings panes from Toolkit on iPhone and one Settings window on Mac; Integrations hub moved into the app; the six other theme styles retuned and unused palette fields dropped; a DEBUG-only notification seam in PipelineKit (authorised) keeps the tour off a real device's notifications. iPhone tour light and dark, the physical iPhone pass and the Mac tour pass; one intermittent hang in the edit sheet in a full light run is noted.
- Phase 4: Discover on both platforms (cards on iPhone; list and selected-posting panel on Mac), Insights as one page with Search (board content first, then every other Dashboard section), This week and AI spend (price table in its own sheet). Watchlist and Cycles and goals keep their structure. iPhone tour passes light and dark; Mac tour passes. Tour seeds Discover postings, two more applications and AI calls (DEBUG only).

## Where the design lives

- `plans/redesign/boards/` — one `.dc.html` file per screen plus `pipeline.css`. The CSS is the source of truth for every colour, size, radius, spacing and timing. Read it in full first.
- Renders are not kept in the repo. See each board on the canvas (link under Status), or open its `.dc.html` in a browser; compare with that for each screen you build.
- `plans/redesign/boards/System.dc.html` and `Motion.dc.html` — the design system sheet and the six motion moments with their SwiftUI APIs.
- `plans/redesign/icons.md` — the Phosphor icons used, as SVG snippets (names are the Phosphor names).
- Eight boards build their lists with template loops, so opened in a browser they show `{{ placeholders }}` in those areas: Main, PhonePipeline, PhoneDiscover, PhoneInsights, Motion, MacPipeline, MacBoard, MacInsights. For those, read the markup and the data arrays in the `<script>` at the bottom of the file.
- Sample names and numbers in the boards are mock data. Build the real screens against the real models.

## Decisions already made (do not reopen)

- Ink replaces blue as the accent. Buttons, selection, progress bars and rings are ink (near-black in light mode, near-white in dark). Colour appears only to show an application's stage (saved, applied, interviewing, offered, rejected), plus amber for a warning line and red for a destructive action.
- Navigation is five sections: Today, Pipeline, Discover, Insights, Toolkit.
  - iPhone: one floating dock at the bottom, aligned to the 20pt content margins. Only the current tab shows its name; the other four are icons with accessibility labels. The add button is an ink circle inside the dock's trailing end.
  - Mac: sidebar with Today, Pipeline, Discover, Insights, then a "Toolkit" group (Resume, Prep, Contacts, Compare offers), then Settings at the bottom.
- Today replaces Upcoming as the launch screen on both platforms.
- Insights holds the old Dashboard ("Search" tab), Weekly Digest ("This week") and Cost Center ("AI spend").
- Integrations moves into Settings. Settings is reached from Toolkit on iPhone and from the sidebar on Mac.
- The application screen has five tabs: Overview, Activity, Match, People, Docs. The header shows the stage track; tapping the track changes stage.
- New application is one form: paste a link and the fields fill themselves, or type. The separate Manual and AI tabs go away.
- "Which statuses show under All" moves from Settings into the Pipeline sort-and-filter sheet. iPhone gains sort and score filter there (today only the Mac has them).
- Icons are the Phosphor set: regular weight at rest, bold when small, fill for the current section. Use the official Phosphor Swift package if it builds for iOS 17 and macOS 14; check its API before relying on it. If it cannot be used, stop and report rather than substituting another set.
- The eight theme styles stay. See Phase 1 for how the new tokens fit them.

## Rules for the build

- No feature may be lost. Anything the app does today must still be reachable. Sections that have no board (watchlist, cycles and goals, resume tailoring, interview prep, follow-up drafter, cover letter, price table, company research, rejection log and analysis, most empty and error states, Mac settings panes other than AI provider, Mac versions of the application tabs) keep their current structure and get the new components, type and colour. Do not redesign them from imagination; list them in your report.
- No model, schema, service or sync changes. This is a view-layer change. `PipelineKit` is touched only where a view or a palette lives there.
- Read `AGENTS.md` "Panel Layout Guardrails" before touching `MainView`. Those rules stand: explicit two-column and three-column switching, no forced `doubleColumn`, no `withAnimation` around selection changes.
- A real iPhone has a small main-thread stack. `DashboardView` wraps sections in `DeferredSection` for that reason. Keep view bodies shallow; split big screens into small subviews.
- Deployment targets are iOS 17 and macOS 14. Anything newer (zoom navigation transition, glass materials) needs an availability check and a plain fallback.
- Respect Reduce Motion: every animation falls back to a cross-fade.
- Touch targets at least 44pt on iPhone. Dynamic Type must not clip the dock or the tab control.
- Keep comments to one line. Do not add settings, flags or abstractions the design does not need.
- Do not commit, branch, push or revert. The tree already holds a lot of uncommitted feature work from the owner; leave everything you are not changing exactly as it is.
- Update `CHANGELOG.md` under `## [Unreleased]` as one feature bullet for the redesign, refined as phases land.

## How to check your work

1. Build both platforms (commands in `CLAUDE.md`).
2. `cd PipelineKit && swift test`.
3. Run the UI tour (`Pipeline/PipelineUITests`, command in `CLAUDE.md`) on the iPhone simulator, export the screenshots and look at them next to the matching board. The tour taps `main-menu`, `add-item` and `open-settings` and several labels; the new navigation breaks those steps, so update the tour in the same phase as the navigation. The tour also has a Mac walk (`testMacTour`); it takes over the screen while it runs, so run it once per phase at most and say so in your report.
4. Do not report a screen as done until you have looked at its screenshot.

## Phases

Each phase ends with: both platforms building, PipelineKit tests passing, the tour updated and run, a short report (what changed, files, what you looked at, what differs from the board and why, anything you could not do), then stop and wait.

1. **Foundations.** Design tokens and components, no screen changes yet beyond what restyling the shared pieces causes.
   - Tokens from `pipeline.css`: ground, surface, inset, ink, ink 2, ink 3, hairlines, the five stage colours (fill and text-safe variants), radii (22 card, 14 control, 10 small, pill), spacing steps, type scale, Mac density step.
   - Theme styles: propose in your report how the new tokens map onto the existing light and dark palettes (simplest: the default light and default dark styles take the new values, the other six keep theirs, and the accent becomes ink for all of them). Build the default pair; wait for agreement before changing the other six.
   - Components: card and row, hairline, buttons (ink, quiet, ghost, small), icon button, chip, segmented control, field, check with its drawn tick, switch tint, avatar, match ring, progress bar, and the three sizes of the stage track (rail, full track, flow bar).
   - Icons: add the Phosphor dependency and a small typed wrapper so views name icons by meaning.
   - Put the design system where both platforms can use it, replacing the current `DesignSystem` constants in `Pipeline/Utilities/Constants.swift` rather than living beside them.
2. **Shell.** iPhone dock and five sections, Mac sidebar regrouping, Today on both platforms, Toolkit hub on iPhone. Tour updated for the new navigation.
3. **Pipeline and the application.** List rows, flow bar filter, sort-and-filter sheet, Mac list and board, the application screen with its five tabs, log activity, new application.
4. **Discover and Insights.** Discover on both platforms; Insights with its three tabs.
5. **Toolkit and Settings.** Resume, Prep, Contacts, Compare offers, the Settings panes on iPhone, the Settings window on Mac.
6. **First run, lock and motion.** Tour screens, lock screen, the six motion moments, then a pass over every screen that had no board.

## Old screen to new home

| Today | After |
|---|---|
| Upcoming | Today |
| All Applications and the status filters | Pipeline (flow bar filters by stage) |
| Kanban (Mac) | Pipeline, Board view |
| Dashboard | Insights, Search |
| Weekly Digest | Insights, This week |
| Cost Center | Insights, AI spend |
| Discover, Watchlist | Discover |
| Resume, Prep, Contacts, Compare Offers | Toolkit |
| Integrations | Settings, Integrations |
| Settings: All Applications pane | Pipeline sort-and-filter sheet |
| Settings: Analytics pane | Settings, Search profile |
| Settings: Security, iCloud Sync, About | Settings, Privacy and sync |
