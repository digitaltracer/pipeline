# Phase 1 report: Foundations

## What changed

- **Design system** in `Pipeline/DesignSystem/` (app target, both platforms). It replaces the old `DesignSystem` enum in `Constants.swift`, which is gone.
  - `DesignSystem.swift`: colour tokens (ground, surface, inset, sidebar, ink, ink 2, ink 3, on-ink, line, line 2, glass, pill, warning, destructive, shadow), the five stages with fill and text-safe colours, radii (card 22, control 14, field 12, small 10, pill), spacing (4, 8, 12, 16, 20, 24, 32, plus the 20pt margin), the type scale as `.typography(_:)` (scales with Dynamic Type), the easing curve with a Reduce Motion fallback, and `dense(_:mac:)` for the Mac density step.
  - `DesignComponents.swift`: `appCard`-compatible card, `CardRow`, `Hairline`, button styles `.ink` / `.quiet` / `.ghost` (control size small, regular and large, plus the disabled state), `IconButton`, `Chip`, `SegmentedControl`, `InsetField`, `CheckCircle` with the drawn tick and a `.check` toggle style, `.inkSwitch` toggle style, `Avatar`, `MatchRing`, `ProgressBar`, and `.inverseSurface()` (the ink panel; buttons inside it flip).
  - `StageViews.swift`: `StageDot`, `StageRail` (row size), `StageTrack` (header size, staggered fill, partial current stage), `FlowBar` (proportional, dims unselected, 44pt tap height on iPhone when it filters).
  - `AppIcon.swift`: `AppIcon` names the 97 icons by meaning (`.today`, `.pipeline`, `.sortFilter` …), raw value is the Phosphor name. `Icon(_:size:filled:)` picks bold at 16pt and under, fill when current, and scales with Dynamic Type.
- **Icons**: no package. `Pipeline/Resources/Assets.xcassets/Phosphor/` holds 291 template SVG image sets (97 names x regular, bold, fill), namespaced as `Phosphor/<name>`, 2.3 MB. They are generated from `plans/redesign/icons.md`, and every path was checked against the Phosphor 2.x originals: all 291 match. Licence at `Pipeline/Resources/Phosphor-LICENSE.txt`.
- **Old token call sites** (about 600) were renamed mechanically: accent to ink, surfaceElevated and inputBackground to inset, stroke and divider to line, contentBackground to ground, placeholder to ink3, sidebarBackground to sidebar; `Radius.input` to `control`, `cardSmall` and `badge` to `small`.
- **Shared modifiers** restyled: `appWindowBackground` is flat ground; `appCard` uses surface (or inset when elevated), a line hairline and the design shadow (iPhone only; Mac cards keep the hairline); `appInput` is an inset field with no stroke; `appGlass` uses the glass token.
- **Accent sweep**:
  - All 72 `.borderedProminent` buttons are now `.buttonStyle(.ink)`, and the 63 accent tints in the same modifier chain were dropped.
  - White on the accent now uses on-ink: Mac sidebar selected rows and their count capsules, the sidebar logo tile, the Dashboard scope capsule and Cycles & Goals button, the heatmap counts, the Cost Center window capsules, the date grid's selected day, the Smart Parse tile and the onboarding guidance tile.
  - Toggles: the 5 explicit `.switch` toggles are `.inkSwitch`, and the other 29 plain toggles take `.inkSwitchOnPhone()` (ink switch on iPhone, Mac checkbox unchanged), because sheets don't inherit a root toggle style. It's also set at the root.
  - Progress views keep their ink tint.
  - The app's AccentColor asset is now ink (light #0E1116, dark #F3F4F6), so system controls follow.
- **Default theme pair**: Classic (light) and Cool Blue (dark) palettes now hold the new values. Stage colours in `ApplicationStatus.color` now match the design fills exactly (they were within a few values already).
- **Root view id** now includes the light theme style as well as the dark one, so tokens re-resolve when either changes.
- CHANGELOG has one "Redesign" bullet under Changed; `plans/redesign.md` Status updated.

## Accent uses left alone, and why

- Accent as text colour, outlines and selection strokes (now ink) and low-opacity ink fills behind ink text: readable in both modes.
- `InterviewStageIndicator` keeps white on the stage colour and green: that's a stage colour, not the accent.
- The four remaining `.tint(ink)` calls are on progress views: no label sits on them.
- Gradients that run from ink to another colour (Smart Parse tile, onboarding guidance tile): the icon on them is now on-ink. Phase 6 should drop the gradients (they aren't in the design).
- `Color.pipelineGreen/Orange/Red` (star ratings, a settings status colour) are untouched until the settings and rating screens are redone.

## Theme styles: proposal (not applied to the other six)

Surfaces (ground, surface, inset, sidebar) come from the selected style. Ink, ink 2, ink 3, on-ink, lines, glass and the stage colours are fixed per appearance. So today the six other styles already get ink as accent and the new lines on top of their own surfaces. Proposal: keep that, and for each style only retune `surfaceElevated` toward the "inset" role (one step darker than ground in light, one step lighter than surface in dark). Then drop the now-unused palette fields (`primary`, `stroke`, `divider`, `placeholder`, `destructive`, the window gradient pair) in Phase 5, when the Appearance pane is redone. Style descriptions "Cool neutral gray" and "Blue-tinted dark" are now loose for the defaults. I didn't rename them, since the names are user-visible settings.

## How I checked

- Built for macOS and the iOS simulator: both succeed, with no warnings from the new files.
- `cd PipelineKit && swift test`: 331 tests pass.
- iPhone tour (iPhone 17 Pro simulator, light): all 20 tests pass, 309 screenshots, and I looked at all of them. The run is the full tour except `testMacTour`. It showed that toggles inside sheets were still system green, because a root toggle style doesn't reach sheets; fixed as described above.
- iPhone dark pass (simulator in dark mode): settings, forms, sections, onboarding pages and application; 5 tests pass, and I looked at all 50 screens. Ink switches, ink buttons with dark labels, the Dashboard scope capsule and Cycles & Goals all read correctly.
- Light re-run of the sections test after the last two fixes (toggles in sheets, button wrapping): passes, and I checked the screens.
- Component sheet: the new components are not on any screen yet, so I rendered them standalone (scratch build, nothing added to the app) in light, dark and Mac density, and compared with `renders/System.png`. They match the board on sizes, radii, colours, the track, rail, flow bar, ring and switch.
- Compared suspicious screens with the earlier capture of the current design (`current-design/` from the design session).
- Mac tour not run this phase: Phase 1 only restyles shared pieces and the Mac build passes. I'll run it once in Phase 2 with the sidebar.

## What differs, and open items

- Pre-existing, not caused by this phase (checked against the earlier capture): on the filter screens with setup guidance, the "Build Your Pipeline" card overlaps the large title, and the Discover header wraps to "Discov-er".
- Prominent buttons used to wrap long labels in tight spaces ("Open AI Settings" in the guidance card). My first ink style kept labels to one line, which truncated that one to "Ope…" and pushed `ContentUnavailableView` empty states (Contacts, Discover) into their compact layout with smaller text. Fixed: the ink style now wraps like the system button did, and a light re-run shows Discover matching the earlier capture again. Contacts uses the same pattern but wasn't in that re-run.
- Phosphor icons are wired up but no screen uses them yet (Phase 2 onward).
- The track's rejection state paints the stages reached in the reject colour, matching the rail on the System board. There is no board for a rejected track header, so check this in Phase 3.
- Mac system checkboxes and default buttons under an ink accent in dark mode: not seen yet. They follow the system accent unless it is set to Multicolor. I'll look in the Phase 2 Mac tour.

## PipelineKit views (Phase 5 note)

The integrations hub views in PipelineKit can't see the app's `DesignSystem` or the asset catalog. Two options:

- **(a)** Move the token and component files (not the icons) into a small `PipelineDesign` target inside the PipelineKit package. The app and PipelineKit's views both import it, and the extension and native host never link it.
- **(b)** Have the hub take its colours and icon images through SwiftUI environment values that the app sets.

I'd do (a). It is one move of four files and keeps one source of truth. The icons would stay in the app's catalog, with `AppIcon` passed in as `Image` where a PipelineKit view needs one.

## Files

New: `Pipeline/DesignSystem/{DesignSystem,DesignComponents,StageViews,AppIcon}.swift`, `Pipeline/Resources/Assets.xcassets/Phosphor/`, `Pipeline/Resources/Phosphor-LICENSE.txt`, this report.
Changed: `Pipeline/Utilities/Constants.swift`, `Pipeline.xcodeproj/project.pbxproj` (four files and a group), `AccentColor.colorset`, `PipelineApp.swift`, `ContentView.swift` (root id), `LightThemePalette.swift` and `DarkThemePalette.swift` (Classic and Cool Blue only), `ApplicationStatus.swift` (colour values only), CHANGELOG, `plans/redesign.md`, and about 45 view files with mechanical token renames, button style swaps and on-ink labels.
