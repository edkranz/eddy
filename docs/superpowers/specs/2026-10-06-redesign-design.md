# Eddy visual redesign: monochrome, fine-line, monospaced

Status: proposal, round 2 · 2026-10-06. Round 1 shortlisted **A · Plain Ink** and **C · Logbook** and dropped B · Night
Chart. Round 2 proposes four hybrids of A and C (section 4). A hybrid has not been chosen yet.
Visual comparison (light and dark phone mockups, type, tokens, trade-offs): the "Eddy Monochrome Directions" artifact,
https://claude.ai/artifact/CG4ZMcCPMJGiiYXv95pwSy

## 1. Goal

Restyle the iOS app with a minimal, fine-line, monochrome look in the spirit of Co–Star. That means black and white, hairline
rules, thin line drawings, generous whitespace, small uppercase mono labels, a clear editorial type hierarchy, almost no
color, and no shadows or rounded card chrome. Behaviour, data and navigation do not change. Only the visual layer and a
few presentation components change.

What the user wants from round 1: **A's air** (uncluttered, spacious, light headings) and **C's controls** (inverse
ink-block buttons, inverse active and current states, bracketed labels).

Rules shared by every option:

- **No hue.** State is shown by form: filled or empty, solid or dotted, inverse or plain, with a glyph and text. It is
  never shown by green, amber or red. This includes the body map's recovery fill (section 5).
- **No chrome.** No shadows, no rounded cards, no tinted section fills. Rules and whitespace do the grouping.
- **Mono numerals.** Every number the user compares (kg, reps, RIR, %, timers, grams) is set in a monospaced face.
- **Hairline first.** One device pixel (`1 / displayScale`) is the default line. Heavier strokes mean emphasis or
  interaction.
- **Words over icons.** Labels carry meaning. Any glyph that stays is drawn in the same stroke as the rules.

## 2. Current state (what the redesign has to replace)

The app has no theme layer: every view styles itself with system text styles and semantic or hard-coded colors.

| Area | What exists today | Where |
|---|---|---|
| Typography | System text styles only: `.caption` ×53, `.subheadline` ×30, `.footnote` ×25, `.headline` ×22, `.title*` ×19, `.largeTitle` ×4, plus 5 fixed `.system(size:)` calls. `monospacedDigit()` is applied ad hoc in 23 places. | all of `ios/Eddy/Features/**`; fixed sizes in `App/SignInView.swift`, `Features/Mobility/Guided/GuidedPlayerView.swift`, `Features/Body/Skills/*` |
| Accent | `AccentColor.colorset` is empty, so the app uses system blue. `Color.accentColor` ×12, `.tint` ×4. | `ios/Eddy/Resources/Assets.xcassets/AccentColor.colorset/Contents.json` |
| Hard-coded hues | `.red` ×16, `.orange` ×9, `.green` ×8, `.blue` (StatusBadge), `.yellow` ×1, and the superset palette `[.blue, .orange, .purple, .green, .pink, .teal]`. | `Features/Today/PlanCardView.swift` (StatusBadge, warnings), `Features/Workout/SetRowView.swift` (completed-row green, check), `Features/Workout/SupersetViews.swift`, `Features/Fuel/Views/ProteinRingView.swift`, `Features/Fuel/Views/ProteinWeekChart.swift`, `Features/Body/Skills/ProgressRing.swift`, `Features/History/Views/ProgressChart.swift`, `Features/Body/Recovery/RecoveryView.swift`, `Features/Today/MiniHeatmapCard.swift` |
| Body map shapes | Generated `BodyMapArtwork.swift` (from `ios/scripts/bodymap/{front,back}.svg` via `generate.py`): silhouette, 22 muscle regions, inactive parts (knees, tibialis), and details (head, hands, feet, ankles). | `ios/Eddy/Core/BodyMap/BodyMapArtwork.swift`, `BodyMapArt.swift`, `ios/scripts/bodymap/` |
| Body map strokes | Hard-coded in `applyLineWidths()`: silhouette 1 pt, details 0.6 pt, region seams 0.5 pt, selection 2.5 pt (constant on screen at any zoom). Colors come from the greyscale `Palette(dark:)`: body, outline, details, inactive, seam, selection. | `Core/BodyMap/BodyMapScrollView.swift` (~line 157 `Palette`, ~line 180 `applyColors()`, ~line 209 `applyLineWidths()`) |
| Recovery color | An OKLCH red→amber→green ramp, used by the body map region fills, the list dots and the legend gradient. Labels: Ready ≥ 90, Recovering ≥ 70, Fatigued below that. | `ios/Eddy/Core/BodyMap/RecoveryColor.swift`; consumed in `BodyMapScrollView.applyColors()`, `Features/Body/Recovery/RecoveryView.swift`, `MuscleDetailSheet.swift`; tested in `EddyTests/BodyMapTests.swift` (`RecoveryColorTests`) |
| Containers | Default `List` / `Form` (inset grouped, rounded cards on iOS 26), used in 44 files, including 23 `Form`s. `.listStyle(.insetGrouped)` is explicit in the live workout. | `Features/Today/TodayView.swift`, `Features/Workout/LiveWorkoutView.swift`, `Features/Settings/*` |
| Rounded fills | `.background(.quaternary, in: .rect(cornerRadius: 6))` on set-type, BW and RIR chips; `Capsule` badges; `.thinMaterial` / `.ultraThinMaterial` panels. | `Features/Workout/SetRowView.swift`, `PlanCardView.swift`, `Features/Shared/NumericField.swift` |
| Buttons | `.borderedProminent` ×10, `.bordered` ×8, `.borderless` ×5, `.plain` ×8. | Today plan actions, `RestTimerBar`, GTG `+N` |
| Shadows | None. | |
| Icons | 24 SF Symbol call sites, plus 5 tab icons. | `App/RootView.swift` (`MainTabView`), `LiveWorkoutView.swift` menus |
| Live Activity | Separate target. It uses system fonts and `Color.black.opacity(0.6)`. | `ios/EddyWidgets/RestTimerLiveActivity.swift` |
| Fonts bundled | None. `project.yml` has no `UIAppFonts`. | `ios/project.yml` (targets `Eddy`, `EddyWidgets`) |
| Screenshots | A light and dark set exists for every main screen and is used as the visual baseline. | `docs/screenshots/*.png`, produced by `EddyUITests/ScreenshotTour.swift` |

## 3. The two reference directions

### A · Plain Ink (kept for its air)

- **Type:** DM Mono 300/400/500. Display 34/38 Light −3%; Title 22/27 Regular; Body 15/23; Data 17 Regular (never
  Light under 13 pt); Label 11/14 Medium +14% uppercase; Timer 64 Light.
- **Paper "white":**
  - Light: paper `#FFFFFF`, ink `#0A0A0A`, ink2 `#6B6B6B` (5.3:1), ink3 `#A3A3A3` (non-text), rule = ink, faint `#EDEDED`, gauge cell `#E2E2E2`.
  - Dark: paper `#050505`, ink `#F2F2F2`, ink2 `#9A9A9A`, ink3 `#5C5C5C`, rule `#CFCFCF`, faint `#1E1E1E`, cell `#2C2C2C`.
- **Lines:** a hairline section rule (full bleed); a faint hairline row rule; a 1 pt underline for the editable fields of
  the current set and the active tab; a 3 pt progress bar on a hairline track.
- **Controls:** a full-width ink bar with a trailing → for the primary action, underlined text for the rest. ■/□ for set
  state, → marks the current set.
- **Layout:** sentence summary on Today, exercise list rows, plain recovery list, airy logger (about 2.5 exercises per
  screen).

### C · Logbook (kept for its controls)

- **Type:** JetBrains Mono (variable). Display 26/28 ExtraBold; Title 15/19 ExtraBold; Body 13/19; Data 18 Bold; Label
  10/12 ExtraBold +10% uppercase; Timer 46 ExtraBold, zero-padded mm:ss.
- **Paper "grey":**
  - Light: paper `#EBECEC`, ink `#111213`, ink2 `#535659` (5.9:1), ink3 `#8E9294`, rule = ink, faint and cell `#D3D5D6`.
  - Dark: paper `#101112`, ink `#E4E6E6`, ink2 `#8F9496` (6.5:1), ink3 `#565A5D`, faint `#25282A`, cell `#2C2F32`.
- **Lines:** 1 pt dotted row rules, a 1 pt block rule under section headers, and a 2 pt frame under the screen header and
  above the tab bar and rest panel.
- **Controls:** an inverse ink block with a bracketed label for the primary action (`[ Start ]`), an outlined box for the
  secondary (`[ Skip ]`), and inverse video for the active tab, segment, status tag and current set. `[x]` / `[ ]` mark
  set state.
- **Components:** a 2×2 summary grid on Today; a 20-cell gauge with a tick at 90% for every proportion; a tick-ruler rest
  timer; `›` lines for Claude's reasoning; a dense logger (about 3.5 exercises per screen).

## 4. Round 2: four hybrids

Each hybrid is a deliberate recipe. The artifact shows all four with the same three screens (Today, a workout mid-rest,
and Body → Recovery) in light and dark.

### H1 · Ink Block: "A, with C's controls"

- **From A:** DM Mono only; white paper; hairline rules; airy spacing; large light headings; sentence summary; list rows;
  thin progress bars; big light rest timer with a progress bar.
- **From C:** inverse primary buttons with bracketed labels; outlined secondary buttons; inverse active tab, segment and
  status tag; inverse current-set row; `[x]` / `[ ]` set marks.
- **Body map:** outline 1 pt ink, muscle edges 0.6 pt ink2, recovery as **three ink tones** (Fatigued = ink, Recovering
  = 38% ink, Ready = paper).
- **Effort:** low, about 7 PRs. **Risk:** inverse blocks become the brightest thing on screen in dark mode, so use at
  most one primary block per screen.

### H2 · Two Speeds: "A outside the workout, C inside it"

- **From A:** the layouts of Today, Body, History and Fuel; white paper and hairlines; light sentence-case headings;
  underlined active tab; ink bar and text buttons on the planning screens.
- **From C:** the whole live workout (header bar, telemetry strip, dense column grid, dotted rows, inverse current set,
  `[x]` / `[ ]` marks, bracketed buttons, tick-ruler rest timer), and JetBrains Mono everywhere (Light on calm screens,
  Bold and ExtraBold in the logger).
- **Body map:** outline 1 pt ink, edges 0.6 pt ink, recovery as **hatching density** (dense hatch = Fatigued, open hatch
  = Recovering, empty = Ready).
- **Effort:** medium, about 8 PRs (two density modes; the logger grid is new). **Risk:** a visible change of voice at
  Start. That change is intended, but it may feel like two apps.

### H3 · Grey Ledger: "C's parts, A's air"

- **From A:** airy spacing everywhere, logger included; hairline rules (no dotted rows or 2 pt frames); light
  sentence-case headings; tracked SemiBold labels instead of ExtraBold; exercise list rows.
- **From C:** cool grey paper; JetBrains Mono (Light headings, Bold data); the 2×2 Today summary and 4-up recovery
  counts; inverse buttons, tab, segment, tag and current set; 20-cell gauges for recovery, protein and grease-the-groove;
  the tick-ruler rest timer; `›` reasoning lines.
- **Body map:** outline 0.9 pt ink, edges 0.5 pt ink2, recovery as **dot density**, matching the gauge cells.
- **Effort:** medium, about 8 PRs. **Risk:** grey paper and gauges everywhere can drift back toward C's busyness.

### H4 · Dotted Ink: "A, with two of C's instruments"

- **From A:** white paper; airy spacing; light headings; ink bar and underlined text buttons; underlined active states,
  → for the current set, ■/□ marks; the big light rest timer; a plain recovery list.
- **From C:** dotted row rules (in ink2, not ink); 20-cell gauges for protein and grease-the-groove only; a heavier data
  face. This is a new pairing: **DM Mono Light** for headings and big numbers, **IBM Plex Mono** (Regular, Medium,
  SemiBold) for text, labels and data.
- **Body map:** outline 0.75 pt ink, edges 0.5 pt ink, recovery as a **continuous grey ramp** (more ink = more
  fatigue, capped at 85%), with a gradient key.
- **Effort:** low to medium, about 7 PRs (two fonts to tune for Dynamic Type; one gauge component). **Risk:** two
  monos that look alike can read as a mistake rather than a pairing.

### Trade-offs

| | H1 · Ink Block | H2 · Two Speeds | H3 · Grey Ledger | H4 · Dotted Ink |
|---|---|---|---|---|
| Fonts | DM Mono | JetBrains Mono | JetBrains Mono | DM Mono + IBM Plex Mono |
| Paper · rules | White · hairline | White · hairline, dotted in logger | Grey · hairline | White · dotted rows |
| Logger density | Airy (~2.5 ex/screen) | Dense (~3.5) | Airy (~2.5) | Airy (~2.5) |
| Number legibility | Good | Best | Best | Very good |
| Dark mode | Strong white blocks | A outside, strong inverse row in logger | Most even | Like A |
| Body map fill | Three tones | Hatching | Dots | Grey ramp |
| Effort | ~7 PRs | ~8 PRs | ~8 PRs | ~7 PRs |

## 5. Body map: shapes unchanged, strokes and fill themed

Decision: **the body map stays as currently implemented.** The shapes do not change: `BodyMapArtwork.swift`,
`ios/scripts/bodymap/{front,back}.svg`, region ids, hit-testing, zoom and pan, labels and selection all stay as they are.
The mockups draw these exact paths.

What changes:

1. **Stroke width and color become theme tokens.** Move the constants in `BodyMapScrollView.applyLineWidths()` and the
   greys in `Palette(dark:)` to `EddyStroke.bodyMap` (`silhouette`, `regionEdge`, `details`, `selection`) and palette
   tokens (`bodyOutline`, `regionEdge` = ink or ink2, `details` = ink2, `inactive` = faint, `body` = paper). Widths stay
   on-screen constant (they are still divided by `pointsPerUnit`). Per option:

   | | Silhouette | Region edges | Details | Edge color |
   |---|---|---|---|---|
   | A / H2 | 0.9 / 1.0 pt | 0.5 / 0.6 pt | 0.6 pt | ink |
   | C | 1.25 pt | 0.75 pt | 0.75 pt | ink |
   | H1 | 1.0 pt | 0.6 pt | 0.6 pt | ink2 |
   | H3 | 0.9 pt | 0.5 pt | 0.6 pt | ink2 |
   | H4 | 0.75 pt | 0.5 pt | 0.5 pt | ink |

   The existing seam stroke, which separated colored regions in the paper color, becomes the region-edge stroke in
   ink or ink2, so Ready (paper-filled) muscles still show their outlines.
2. **Recovery fill follows each option's approach.** `RecoveryColor` is replaced by a `RecoveryInk` that returns a
   `CGColor` per recovery % and appearance. It uses the same three bands as `RecoveryColor.label` (Fatigued below 70,
   Recovering 70–89, Ready 90+):
   - tones (H1): ink, 38% ink, paper;
   - hatch (A, H2) and dots (C, H3): pattern colors (`UIColor(patternImage:)` of a small tile per band and appearance);
   - ramp (H4): a continuous mix of ink into paper, capped at 85%.

   `applyColors()` changes one line (`layer.fillColor = …`). `MiniHeatmapCard` gets the same treatment for free because
   it uses the same view.
3. **Legend.** The gradient capsule in `RecoveryView.legend` becomes three swatches labelled Fatigued, Recovering and
   Ready (the ramp keeps a grey gradient strip). Its accessibility label changes from "red is fatigued…" to describe
   the fills.
4. **Tests.** Update `RecoveryColorTests` in `EddyTests/BodyMapTests.swift` to `RecoveryInk` band tests, and keep
   `BodyMapScrollViewTests` (shapes and hit-testing) untouched.

## 6. How the tokens map onto this codebase

Add a small design layer. Nothing like it exists today.

```
ios/Eddy/Core/Design/
  EddyPalette.swift      // Color tokens backed by asset catalog color sets (paper, ink, ink2, ink3, rule, faint, cell)
  EddyType.swift         // EddyTextStyle roles → Font.custom(…, relativeTo:), Dynamic Type aware
  EddyStroke.swift       // hairline / rule / frame widths, dot pattern, body map strokes
  EddyComponents.swift   // button styles, list style, section header, status tag, set mark, gauge, ruler
  RecoveryInk.swift      // body map and list recovery fills (replaces RecoveryColor)
ios/Eddy/Resources/Fonts/  // .ttf files (OFL) for the chosen option
ios/Shared/Design/         // the subset the widget target also needs (fonts, palette)
```

### 6.1 Color

- Add color sets to `ios/Eddy/Resources/Assets.xcassets`: `Paper`, `Ink`, `Ink2`, `Ink3`, `Rule`, `Faint`, `Cell`, each
  with "Any" and "Dark" appearances. Use the white or grey values from section 3, depending on the option chosen.
- **Set `AccentColor.colorset` to Ink.** This makes every `.borderedProminent`, `.tint`, `Color.accentColor`, toggle and
  link monochrome in one change (Phase 1).
- `.foregroundStyle(.secondary)` (112 sites) stays. Map hierarchical styles at the root with
  `.foregroundStyle(Color.eddy.ink, Color.eddy.ink2, Color.eddy.ink3)`.
- Backgrounds: `.scrollContentBackground(.hidden)` + `.background(Color.eddy.paper)`; replace
  `Color(.systemGroupedBackground)` in `Features/Body/BodyView.swift`.
- Inverse state (all hybrids except H4, and H2 in the logger only): `.background(Color.eddy.ink)` +
  `.foregroundStyle(Color.eddy.paper)` via an `EddyInverse` modifier, so the same rule drives buttons, tabs, segments,
  tags and the current set row.

### 6.2 Typography

- Bundle only the chosen option's faces: H1 = DM Mono; H2 / H3 = JetBrains Mono; H4 = DM Mono (Light) + IBM Plex Mono.
  List them in `project.yml` → `targets.Eddy.info.properties.UIAppFonts` (and `EddyWidgets` for the Live Activity). Add
  the OFL licenses to `Resources/Licenses/` and `Features/Settings/AcknowledgementsView.swift`.
- Roles: `display, title, headline, body, data, label, caption, timer`. Each resolves to `Font.custom(face, size:,
  relativeTo:)`. Labels use `.textCase(.uppercase)` + `.tracking`, never uppercase strings.
- H2 needs a second role set for the live workout (`EddyType.logger`), injected with an environment value on
  `LiveWorkoutView`, so the same components render dense there and airy elsewhere.
- Migration mapping: `.largeTitle` → display; `.title*` → title; `.headline` → headline; `.body/.callout/.subheadline` →
  body; `.footnote/.caption*` → caption or label; `monospacedDigit()` sites, inputs, stats → data; `.system(size: 64/72)`,
  `RestTimerBar`, Live Activity → timer.
- Navigation titles and segmented controls are UIKit: set `UINavigationBarAppearance` and `UISegmentedControl.appearance()`
  in `App/EddyApp.swift`.
- Phase 0 shortcut: `.fontDesign(.monospaced)` on `MainTabView` (`App/RootView.swift`) previews SF Mono everywhere in one
  line.

### 6.3 Strokes and containers

- `EddyStroke.hairline = 1 / displayScale`; `rule = 1`; `frame = 2` (H2 logger only); `dot = [1, 2]` (H2 logger, H4 rows).
- `EddyListStyle`: `.listStyle(.plain)`, `.listRowSeparatorTint(Color.eddy.faint)` (or a dotted custom separator for H4),
  and an `EddySectionHeader` (label role, hairline above). This replaces inset-grouped cards on Today, the live workout,
  History and Recovery. Settings `Form`s keep their grouped structure, restyled through tokens, until a late phase.
- Remove rounded fills (about 12 sites). The only radius left is the system's own (sheets, alerts, the iOS 26 tab bar).

## 7. Components that need rework

| Component | File | Change |
|---|---|---|
| `MainTabView` | `App/RootView.swift` | Text-only tab labels. Active = underline (H4, H2 outside the workout) or inverse block (H1, H3). Keep the system `TabView` (open question 1). |
| `StatusBadge` | `Features/Today/PlanCardView.swift` | Capsules become an inverse tag (H1, H3) or a plain label (H2, H4). |
| `PlanSummaryRow` actions, warnings | `Features/Today/PlanCardView.swift` | `EddyButtonStyle.primary/.secondary` (bracket inverse + outline, or ink bar + text). Orange warnings become ink with a `!` glyph and text. |
| `PlanRationaleView` | `Features/Today/PlanRationale.swift` | Body paragraph (H1, H2, H4) or `›` lines (H3). |
| `PlanExerciseRow`, `ExerciseCardHeader`, `ExerciseThumbnailView` | `PlanCardView.swift`, `Features/Library/ExerciseDetailView.swift`, `Core/Media/ExerciseThumbnail.swift` | Order index plus name and set line. Thumbnails in color: open question 4. |
| Today summary | `Features/Today/TodayView.swift` | Sentence (H1, H2, H4) or 2×2 summary grid (H3). |
| `MiniHeatmapCard` | `Features/Today/MiniHeatmapCard.swift` | Layout restyle only. The map inherits section 5. |
| `GTGTodayCard` | `Features/GTG/GTGTodayCard.swift` | `+N` becomes an outlined box (H2, H4) or inverse `[+4]` (H1, H3). Gauge of prompts answered (H3, H4). Warning in ink with a glyph. |
| `ProteinRingView`, `ProteinRingCard` | `Features/Fuel/Views/ProteinRingView.swift` | Ring becomes a big number plus a hairline track with a 3 pt bar (H1, H2) or a 20-cell gauge (H3, H4). "Reached" is shown with a word, not green. |
| `WorkoutStatsBar` | `Features/Workout/LiveWorkoutView.swift` | Three labelled stats (H1, H4) or a four-cell telemetry strip (H2, H3). |
| `RestTimerBar` | `Features/Workout/LiveWorkoutView.swift` | Paper panel with a top rule. Big light timer + progress bar (H1, H4) or mm:ss + tick ruler (H2, H3). Buttons from `EddyButtonStyle`. |
| `SetRowView` | `Features/Workout/SetRowView.swift` | Remove the rounded `.quaternary` chips and the green completed-row fill. A shared column grid (Set, Previous, kg, Reps, RIR, Done). The current set is inverse (H1, H2, H3) or → plus underlined fields (H4). |
| `NumericField` | `Features/Shared/NumericField.swift` | Square field, 1 pt ink underline, placeholder in ink2. |
| `SupersetRowBackground`, `SupersetLabel` | `Features/Workout/SupersetViews.swift` | Drop the six-color palette. Letter label plus a left bracket rule in ink. |
| Body map | `Core/BodyMap/BodyMapScrollView.swift`, `RecoveryColor.swift` | Section 5: shapes unchanged; stroke and fill tokens; `RecoveryInk`. |
| Recovery legend and list | `Features/Body/Recovery/RecoveryView.swift`, `MuscleDetailSheet.swift` | Three-swatch key (or ramp strip). The list becomes name, %, weekly sets (H1, H2, H4) or name, %, gauge, hours until ready (H3). Colored dots are removed. |
| `ProgressRing`, `SkillStepBadge` | `Features/Body/Skills/*` | Ink only. Done is shown by fill or a check glyph. H3 can use the gauge. |
| Charts | `ProgressChart.swift`, `ProteinWeekChart.swift`, `MeasurementChart.swift`, `WeeklyStatsView.swift` | Ink marks. Approximate points become hollow; target days become filled bars; targets use a dashed rule. |
| Month calendar | `Features/History/Views/MonthCalendarView.swift` | Accent fills become ink squares or dots. |
| Guided player, Sign-in | `GuidedPlayerView.swift`, `App/SignInView.swift` | `.system(size:)` becomes the `timer` / `display` roles. Red error text becomes ink with a glyph. |
| Live Activity | `EddyWidgets/RestTimerLiveActivity.swift` | Shared fonts and palette from `ios/Shared/Design`. |
| Settings, API keys, Health onboarding, Hevy import | `Features/Settings/*`, `Features/Import/HevyImportView.swift` | Token pass only. |

## 8. Migration plan (PR-sized)

Each phase ships on its own. Re-run `EddyUITests/ScreenshotTour.swift` after each phase and refresh `docs/screenshots/`.

0. **Spike (not merged).** `.fontDesign(.monospaced)` at the root, plus an Ink `AccentColor`, to check the feel on device.
1. **Foundation.** `Core/Design/` tokens, color sets, AccentColor = Ink, bundled fonts + `UIAppFonts`, OFL
   acknowledgements, and UIKit appearance.
2. **Primitives.** `EddyButtonStyle` (primary, secondary, text, small), `EddyInverse`, `EddySectionHeader`,
   `EddyListStyle`, `EddyStatusTag`, `EddySetMark`, `NumericField` restyle; plus `EddyGauge` and `EddyRestRuler` if the
   chosen hybrid uses them. Each gets a SwiftUI preview.
3. **Today.** `TodayView`, `PlanCardView`, `PlanRationaleView`, `GTGTodayCard`, `ProteinRingCard`,
   `MobilitySuggestionCard`, `UpcomingPlansView`.
4. **Live workout.** `LiveWorkoutView` (stats, rest bar, menus), `SetRowView`, `SupersetViews`, `WorkoutToolsViews`,
   `WorkoutSummary`, Live Activity. For H2, this is where the logger role set lands.
5. **Body map and recovery.** `RecoveryInk`, stroke tokens in `applyLineWidths()` and `Palette`, the one-line fill change
   in `applyColors()`, the legend, the recovery list, `MuscleDetailSheet`. Shapes untouched. Update `BodyMapTests`.
6. **Train and Body.** Routines, skills (`ProgressRing`, `SkillStepRow`, `SkillDetailView`), GTG screens, measurements,
   photos.
7. **Fuel and History.** Food views, `ProteinWeekChart`, the calendar, `WorkoutRow`, `WorkoutDetailView`,
   `ExerciseProgressView`, the charts.
8. **Settings and edges.** Settings forms, sign-in, Health onboarding, Hevy import, the guided player, the exercise library.
9. **Lock-in.** A CI grep check against hard-coded hues and `.font(.system(` outside `Core/Design/`; delete
   `RecoveryColor`; final screenshot refresh.

Estimated size: H1 ≈ 7 PRs, H4 ≈ 7, H2 ≈ 8, H3 ≈ 8.

## 9. Accessibility

- **Contrast.** Text uses only Ink or Ink2. Ink2 is at least 5.3:1 on its paper in both palettes and both modes. Ink3,
  Rule, Faint and Cell are never used for text. Controls (field underlines, button frames, filled gauge cells, set marks,
  body map region edges) are drawn in Ink or Ink2 to meet the 3:1 non-text rule. Empty gauge cells are decorative; the %
  is always printed next to the gauge.
- **No meaning by color alone.** This fixes the current green/amber/red recovery and the green completed row. The body
  map's three fill bands differ in density or tone, the list prints the %, and the legend names the bands.
- **Increase Contrast** (`colorSchemeContrast == .increased`): hairlines become 1 pt, Ink2 moves to Ink, dotted rules
  become solid, and body map region edges move to Ink.
- **Tap targets.** Text buttons, bracketed buttons and set marks keep a 44×44 pt hit area (`.contentShape`,
  `frame(minWidth:minHeight:)`), whatever their drawn size.
- **Mono numerals.** Choose faces with a clearly different 0/O and 1/l/I; enable a slashed or dotted zero where the font
  offers it. Live numbers (timer, elapsed) are tabular.
- **Dynamic Type.** All roles use `relativeTo:`. Mono text is about 15% wider than SF Pro, so long exercise names wrap.
  Check the set grid at AX3: H2's dense logger will reflow each set to two lines.
- **Uppercase labels** use `.textCase(.uppercase)`, so VoiceOver reads words.
- **Thin weights.** No Light/300 weight under 20 pt, and no Light text in dark mode below 30 pt (H4's big numbers are 30 pt
  and up).
- **Inverse blocks in dark mode** are white on near-black. Limit them to one primary action per screen plus the current
  state markers.
- **Motion.** The rest bar, ruler and gauges respect Reduce Motion.

## 10. Open questions

1. **Which hybrid?** H1 is the smallest step from A, H2 splits calm and fast screens, H3 is the softened C, and H4 is A plus
   gauges. Elements can still be mixed (for example H1 with H4's gauges).
2. **Tab bar.** Should we keep the iOS 26 Liquid Glass `TabView`, tinted monochrome, or build a flat custom bar? Recommendation:
   keep the system bar, then decide after Phase 3. The same applies to the glass toolbar buttons (Discard and Finish).
3. **Light or dark default.** Should the app follow the system setting, or offer a manual override in Settings?
4. **Exercise media.** Thumbnails and YouTube are in color. Should they be grayscale in lists, hidden in lists, or kept
   as the one color exception?
5. **Is any color allowed at all?** For example, system red for destructive confirmations. The proposal says no, except
   the system alert's destructive role.
6. **Body map fill at small sizes.** Hatching and dots are tuned for the full-size map. Should the Today mini map use
   the tone fill in every option, for legibility at about 120 pt wide?
7. **Font licensing and size.** All candidates are OFL; one family is about 300–600 KB, and H4 needs two. Should the
   widget extension get its own copy?
8. **Wordmark and app icon.** Does the redesign include a monochrome `AppIcon` and an "Eddy" wordmark for sign-in?
9. **Web pages.** Should the backend's minimal HTML pages (`backend/src/web/pages.ts`, `backend/src/oauth/pages.ts`) adopt
   the same tokens?
