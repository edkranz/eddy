# Eddy visual redesign: monochrome, fine-line, monospaced

Status: proposal, direction not yet chosen · 2026-10-06
Visual comparison (mockups, type, tokens, trade-offs): the "Eddy Monochrome Directions" artifact published with this spec.

## 1. Goal

Restyle the iOS app with a minimal, fine-line, monochrome look in the spirit of Co–Star. That means black and white, hairline
rules, thin line drawings, generous whitespace, small uppercase mono labels, a clear editorial type hierarchy, almost no
color, and no shadows or rounded card chrome. Behaviour, data and navigation do not change. Only the visual layer and a
few presentation components change.

Rules shared by all three directions:

- **No hue.** State is shown by form: filled or empty, solid or dotted, inverse or plain, with a glyph and text. It is
  never shown by green, amber or red.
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
| Recovery color | An OKLCH red→amber→green ramp, used by the body map layers, the list dots and the legend gradient. | `ios/Eddy/Core/BodyMap/RecoveryColor.swift`; consumed in `Core/BodyMap/BodyMapScrollView.swift` `applyColors()` (line ~180), `Features/Body/Recovery/RecoveryView.swift`, `MuscleDetailSheet.swift`; tested in `EddyTests/BodyMapTests.swift` (`RecoveryColorTests`) |
| Body map palette | Already greyscale for the silhouette, outline, details, inactive areas and selection (`Palette(dark:)`). Only the region fills use color. | `Core/BodyMap/BodyMapScrollView.swift` |
| Containers | Default `List` / `Form` (inset grouped, rounded cards on iOS 26), used in 44 files, including 23 `Form`s. `.listStyle(.insetGrouped)` is explicit in the live workout. | `Features/Today/TodayView.swift`, `Features/Workout/LiveWorkoutView.swift`, `Features/Settings/*` |
| Rounded fills | `.background(.quaternary, in: .rect(cornerRadius: 6))` on set-type, BW and RIR chips; `Capsule` badges; `.thinMaterial` / `.ultraThinMaterial` panels. | `Features/Workout/SetRowView.swift`, `PlanCardView.swift`, `Features/Shared/NumericField.swift` |
| Buttons | `.borderedProminent` ×10, `.bordered` ×8, `.borderless` ×5, `.plain` ×8. | Today plan actions, `RestTimerBar`, GTG `+N` |
| Shadows | None. | |
| Icons | 24 SF Symbol call sites, plus 5 tab icons. | `App/RootView.swift` (`MainTabView`), `LiveWorkoutView.swift` menus |
| Live Activity | Separate target. It uses system fonts and `Color.black.opacity(0.6)`. | `ios/EddyWidgets/RestTimerLiveActivity.swift` |
| Fonts bundled | None. `project.yml` has no `UIAppFonts`. | `ios/project.yml` (targets `Eddy`, `EddyWidgets`) |
| Screenshots | A light and dark set exists for every main screen and is used as the visual baseline. | `docs/screenshots/*.png`, produced by `EddyUITests/ScreenshotTour.swift` |

## 3. The three directions

### A · Plain Ink (closest to Co–Star)

- **Feel:** white paper, black ink, one family. Large, light, sentence-case headings; tiny tracked uppercase labels;
  full-bleed hairlines between sections.
- **Type:** DM Mono 300/400/500. Display 34/38 Light −3%; Title 22/27 Regular; Body 15/23; Data 17 Regular (never
  Light under 13 pt); Label 11/14 Medium +14% uppercase; Timer 64 Light.
- **Tokens:**
  - Light: paper `#FFFFFF`, ink `#0A0A0A`, ink2 `#6B6B6B` (5.3:1), ink3 `#A3A3A3` (non-text), rule = ink, faint `#EDEDED`.
  - Dark: paper `#050505`, ink `#F2F2F2`, ink2 `#9A9A9A`, ink3 `#5C5C5C`, rule = ink at 70%, faint `#1C1C1C`.
- **Lines:** hairline section rule (full ink); faint row rule; a 1 pt underline for editable fields and the active tab;
  a 3 pt progress bar on a hairline track.
- **Icons:** none. The tab bar is five words. The glyphs → + ··· remain, with ■/□ for set state.
- **Recovery:** keep the body map and its paths. The fills become three hatch densities (under 60, 60–89, 90 and up = empty).
- **Primary button:** a full-width ink block with paper text and a trailing →. Secondary actions are underlined text.

### B · Night Chart (dark first, serif + mono)

- **Feel:** off-black, a faint four-column grid behind every screen, an editorial serif for titles. Claude's rationale
  becomes an italic pull quote, like Co–Star's daily reading.
- **Type:** Instrument Serif (titles 52/50, quote italic 22/27) with IBM Plex Mono for everything else: Body 14/21; Data
  17 Medium; Label 10/13 +18%; Timer 44 Light. Serif is never used for live or changing numbers.
- **Tokens:**
  - Dark (default): paper `#0D0D0C`, ink `#ECEAE4`, ink2 `#97958F` (6.6:1), ink3 `#5A5955`, rule `#3A3936`, grid `#1F1F1D`.
  - Light: paper `#F6F5F1`, ink `#121211`, ink2 `#64625D`, ink3 `#A9A7A1`, rule `#BEBCB6`, grid `#E6E4DE`.
- **Lines:** the backdrop grid (decorative, very low contrast); a row rule; a dashed line meaning "threshold" (the 90%
  ready ring, chart targets); 1 pt ink for controls and data.
- **Icons:** a custom 1 pt line set on a 24 pt grid (☉ Today, a barbell, a figure, a clock, a bowl, settings), shipped
  as SF Symbols custom symbols. Set state is a hollow or filled circle.
- **Recovery:** a new radial chart. There is one spoke per muscle, and spoke length is recovery %. A dashed ring marks 90%,
  and the ready count sits at the center. The body map moves into `MuscleDetailSheet` and onto a secondary
  "Map" segment.

### C · Logbook (instrument panel)

- **Feel:** one heavy monospaced family on cool grey paper. Dotted row rules, a 2 pt frame under headers, and an inverse
  ink block for selection (current set, active tab, primary button, status tags).
- **Type:** JetBrains Mono (variable). Display 26/28 ExtraBold; Title 15/19 ExtraBold; Body 13/19 (the smallest body
  size); Data 18 Bold; Label 10/12 ExtraBold +10% uppercase; Timer 46 ExtraBold as zero-padded mm:ss.
- **Tokens:**
  - Light (default): paper `#EBECEC`, ink `#111213`, ink2 `#535659` (5.9:1), ink3 `#8E9294`, rule = ink, cell `#D3D5D6`.
  - Dark: paper `#101112`, ink `#E4E6E6`, ink2 `#8F9496`, ink3 `#565A5D`, cell `#25282A`.
- **Lines:** a 1 pt dotted row rule; a 1 pt block rule; a 2 pt frame; inverse blocks for selection.
- **Icons:** bracketed text: `[x]` `[ ]` `[+]` `[−15]` `›`. One shared component is a 20-cell gauge with a tick
  at 90%. It is used for recovery, protein, skill progress and grease-the-groove sets.
- **Recovery:** a sorted gauge table (muscle, %, gauge, hours until ready, from `ready_at`), with a small dot-density
  figure for orientation.

### Trade-offs (summary; the artifact has the full table)

| | A · Plain Ink | B · Night Chart | C · Logbook |
|---|---|---|---|
| Co–Star likeness | High | High (night) | Lower |
| Number legibility | Good | Good for data; serif kept off live values | Best |
| Density in logger | ~2.5 exercises per screen | ~2.5 | ~3.5 |
| Dark mode | Clean inversion | Native | Equal |
| Fonts | 1 family, 3 weights | 2 families | 1 variable family |
| Effort | Low–medium, ~7 PRs | Medium–high, ~10 PRs | Medium, ~8 PRs |

## 4. How the tokens map onto this codebase

Add a small design layer. Nothing like it exists today.

```
ios/Eddy/Core/Design/
  EddyPalette.swift      // Color tokens backed by asset catalog color sets
  EddyType.swift         // EddyTextStyle enum → Font, Dynamic Type aware
  EddyStroke.swift       // hairline / rule / emphasis widths, dash patterns
  EddyComponents.swift   // button styles, list style, section header, status tag, gauge, set mark
ios/Eddy/Resources/Fonts/  // .ttf/.otf files (OFL) for the chosen direction
ios/Shared/Design/         // the subset the widget target also needs (fonts, palette)
```

### 4.1 Color

- Add color sets to `ios/Eddy/Resources/Assets.xcassets`: `Paper`, `Ink`, `Ink2`, `Ink3`, `Rule`, `Faint`, each with an
  "Any" and a "Dark" appearance. Use the hex values from section 3. Expose them as `Color.eddy.ink` and so on in
  `EddyPalette.swift`.
- **Set `AccentColor.colorset` to Ink** (black in light mode, near-white in dark mode). This one change makes every
  `.borderedProminent`, `.tint`, `Color.accentColor`, toggle and link monochrome. It is the cheapest large win and goes in
  Phase 1.
- `.foregroundStyle(.secondary)` (112 sites) can stay. Map hierarchical styles to tokens through `.foregroundStyle(Color.eddy.ink, Color.eddy.ink2, Color.eddy.ink3)` at the root,
  so `.secondary` and `.tertiary` resolve to Ink2 and Ink3.
- Set the screen background with `.scrollContentBackground(.hidden)` + `.background(Color.eddy.paper)` on lists and forms.
  Replace `Color(.systemGroupedBackground)` in `Features/Body/BodyView.swift`.
- Replace the hard-coded hues listed in section 2 one by one (see section 5). Add a CI grep check (Phase 9) that rejects `Color.(red|green|orange|blue|yellow|purple|pink|teal)` and `.foregroundStyle(.(red|green|orange|blue))` outside `Core/Design/`.
  Destructive confirmation alerts can keep the system role (`role: .destructive`); see open question 3.

### 4.2 Typography

- Bundle the chosen faces under `Resources/Fonts/` and list them in `project.yml` → `targets.Eddy.info.properties.UIAppFonts`
  (and `targets.EddyWidgets` if the Live Activity is restyled). Add each OFL license to `Resources/Licenses/` and to
  `Features/Settings/AcknowledgementsView.swift` (covered by `EddyTests/AcknowledgementsTests.swift`).
- `EddyType.swift` defines semantic roles: `display, title, headline, body, data, label, caption, timer`. Each one resolves to
  `Font.custom(face, size: pt, relativeTo: <system style>)`, so Dynamic Type keeps working. Labels apply
  `.textCase(.uppercase)` and `.tracking(…)` in a `ViewModifier`, never uppercase strings, so VoiceOver reads words and
  not letters.
- Migration mapping for existing call sites:

  | Today | New role |
  |---|---|
  | `.largeTitle`, navigation large titles | `display` |
  | `.title`, `.title2`, `.title3` | `title` |
  | `.headline` | `headline` |
  | `.body`, `.callout`, `.subheadline` | `body` |
  | `.footnote`, `.caption`, `.caption2` | `caption` or `label` (label when it names a section or field) |
  | `.monospacedDigit()` sites, set inputs, stats | `data` |
  | `.system(size: 64/72)` (sign-in, guided player), `RestTimerBar`, Live Activity | `timer` |

- Navigation bar titles are UIKit. Set `UINavigationBarAppearance` (`largeTitleTextAttributes`, `titleTextAttributes`)
  in `App/EddyApp.swift` `init`. Do the same for `UISegmentedControl.appearance()`, which `BodyView` and
  `PlanGroupSections` use.
- **Phase 0 shortcut:** `.fontDesign(.monospaced)` on `MainTabView` in `App/RootView.swift` switches every system text style to
  SF Mono in one line. Use it on a throwaway branch to feel mono everywhere before bundling a font. It does not reach
  UIKit navigation titles.

### 4.3 Strokes and containers

- `EddyStroke.hairline = 1 / displayScale` (read from `@Environment(\.displayScale)`); `rule = 1`; `frame = 2` (C);
  `dash = [1.5, 2.5]` (B threshold); `dot = [1, 2]` (C rows).
- `EddyListStyle`: `.listStyle(.plain)` + `.listRowSeparatorTint(Color.eddy.rule)` + zero row background +
  an `EddySectionHeader` (label role, a hairline above). This replaces inset-grouped cards on Today, the live workout,
  History and Recovery lists. Settings `Form`s can keep their grouped structure, restyled through the tokens and
  `.scrollContentBackground(.hidden)`, until a late phase.
- `.cornerRadius` / `RoundedRectangle` / `Capsule` backgrounds (about 12 sites) become square frames or nothing. The only
  allowed radius is the system's own (sheets, alerts, the iOS 26 glass tab bar).

## 5. Components that need rework

| Component | File | Change |
|---|---|---|
| `MainTabView` | `App/RootView.swift` | A: text-only labels (custom `Tab` label views). B: custom line icon set. C: text labels. Keep the system `TabView` (see open question 1). |
| `StatusBadge` | `Features/Today/PlanCardView.swift` | Blue/orange/green capsules become a text tag (A: plain label, B: label in ink, C: inverse block). |
| `PlanSummaryRow` actions, warnings | `Features/Today/PlanCardView.swift` | `.borderedProminent`/`.bordered` become `EddyButtonStyle.primary/.secondary`. The orange warning label becomes ink with a `!` glyph and text. |
| `PlanRationaleView` | `Features/Today/PlanRationale.swift` | A: body ink2. B: italic serif pull quote. C: one `›` log line per paragraph. "More" becomes a label-role text button. |
| `PlanExerciseRow`, `ExerciseCardHeader`, `ExerciseThumbnailView` | `PlanCardView.swift`, `Features/Library/ExerciseDetailView.swift`, `Core/Media/ExerciseThumbnail.swift` | Drop the colored GIF thumbnail from rows, or render it with `.grayscale(1)` (see open question 4). Show the exercise order index. |
| `MiniHeatmapCard` | `Features/Today/MiniHeatmapCard.swift` | A/C: mini body map with pattern fills. B: mini radial chart. |
| `GTGTodayCard` | `Features/GTG/GTGTodayCard.swift` | `+N` becomes a square outlined button. The orange warning goes to ink with a glyph. C: sets gauge. |
| `ProteinRingView`, `ProteinRingCard` | `Features/Fuel/Views/ProteinRingView.swift` | Ring becomes a hairline track with a 3 pt bar (A), a thin bar (B) or a gauge (C). "Reached" is shown by a filled end mark and the word "reached", not green. |
| `WorkoutStatsBar`, `RestTimerBar` | `Features/Workout/LiveWorkoutView.swift` | `.bar` material becomes paper with a top rule. The timer uses the `timer` role. Buttons use Eddy styles. B adds the ring, C the tick ruler. |
| `SetRowView` | `Features/Workout/SetRowView.swift` | Remove the `.quaternary` rounded chips and the green completed-row fill. A completed row is shown by the set mark (■, ●, `[x]`), and the current row by → (A), an underline (B) or inverse video (C). Column widths become a shared grid so kg, reps and RIR align down the exercise. |
| `NumericField` | `Features/Shared/NumericField.swift` | Square field with a 1 pt ink underline. The placeholder (previous or target) is ink2, not ink3. |
| `SupersetRowBackground`, `SupersetLabel` | `Features/Workout/SupersetViews.swift` | Drop the six-color palette. Show the superset with a letter (A, B…) and a left bracket rule in ink. |
| `RecoveryColor` | `Core/BodyMap/RecoveryColor.swift` | Keep it for the API, behind a flag, then replace it with `RecoveryInk`: three levels (`<60`, `60–89`, `≥90`) as greys or pattern colors. Update `EddyTests/BodyMapTests.swift`. |
| Body map fills | `Core/BodyMap/BodyMapScrollView.swift` `applyColors()` | `layer.fillColor` takes a pattern `CGColor` (`UIColor(patternImage:)` of a 4×4 pt hatch or dot tile per level and appearance). Silhouette and selection colors already come from the greyscale `Palette`. |
| Recovery legend, list | `Features/Body/Recovery/RecoveryView.swift`, `MuscleDetailSheet.swift` | The gradient capsule becomes a three-swatch pattern key. List dots become the % in mono plus a gauge (C) or nothing (A/B). |
| `RecoveryWheel` (new, B only) | `Features/Body/Recovery/RecoveryWheel.swift` | A SwiftUI `Canvas` with 22 spokes, the 90% dashed ring and the ready count. VoiceOver exposes each spoke as a "Quads, 52%, ready in 34 h" element. |
| `ProgressRing`, `SkillStepBadge` | `Features/Body/Skills/ProgressRing.swift`, `SkillStepBadge.swift` | Green/accent becomes ink. Done is shown by a filled center or a check glyph. |
| Charts | `Features/History/Views/ProgressChart.swift`, `Features/Fuel/Views/ProteinWeekChart.swift`, `Features/Body/Measurements/MeasurementChart.swift`, `Features/History/Views/WeeklyStatsView.swift` | `foregroundStyle` uses ink. "Approximate" points become hollow symbols instead of orange, and target days get a filled bar instead of green. Targets use the dashed rule. |
| Month calendar | `Features/History/Views/MonthCalendarView.swift` | Accent fills become ink squares or dots. |
| Guided player | `Features/Mobility/Guided/GuidedPlayerView.swift` | `.system(size: 64/72)` becomes the `timer` role. |
| Sign-in | `App/SignInView.swift` | SF Symbol hero becomes a wordmark in the display role. Red error text becomes ink with a glyph. |
| Live Activity | `EddyWidgets/RestTimerLiveActivity.swift` | Fonts and palette from `ios/Shared/Design`. The fonts must also be in the widget target's `UIAppFonts`. |
| Settings, API keys, Health onboarding, Hevy import | `Features/Settings/*`, `Features/Import/HevyImportView.swift` | Token pass only: fonts, background, accent. Structure stays as grouped forms. |

## 6. Migration plan (PR-sized)

Each phase ships on its own and keeps the app releasable. Re-run `EddyUITests/ScreenshotTour.swift` at the end of each phase
and refresh `docs/screenshots/`.

0. **Spike (not merged).** `.fontDesign(.monospaced)` at the root plus an Ink `AccentColor`. Take a screenshot tour in light
   and dark mode to confirm the chosen direction on device.
1. **Foundation.** `Core/Design/` (palette, type roles, strokes), color sets, the AccentColor set to Ink, bundled fonts,
   `UIAppFonts`, OFL acknowledgements, and UIKit appearance for navigation bars and segmented controls. Little visible change
   beyond accent and font. Tests: the font registration test and acknowledgements.
2. **Primitives.** `EddyButtonStyle` (primary, secondary, text), `EddySectionHeader`, `EddyListStyle`, `EddyStatusTag`,
   `EddySetMark`, `EddyGauge` (C), and the restyled `NumericField`. Add SwiftUI previews for each.
3. **Today.** `TodayView`, `PlanCardView` (StatusBadge, summary, exercise rows), `PlanRationaleView`, `GTGTodayCard`,
   `ProteinRingCard`, `MobilitySuggestionCard`, `UpcomingPlansView`.
4. **Live workout.** `LiveWorkoutView` (stats bar, rest bar, menus), `SetRowView`, `SupersetViews`, `WorkoutToolsViews`,
   `WorkoutSummary`, and `RestTimerLiveActivity` with the shared design files.
5. **Recovery.** `RecoveryInk` replaces `RecoveryColor` fills, adds pattern fills in `BodyMapScrollView.applyColors()`,
   restyles the legend and `MuscleDetailSheet`, and updates `MiniHeatmapCard`. B adds `RecoveryWheel` (+1 PR). Update
   `BodyMapTests` and `BodyMapScrollViewTests`.
6. **Train and Body.** `TrainView`, routines, the skills screens (`ProgressRing`, `SkillStepRow`, `SkillDetailView`), GTG
   screens, measurements, and photos.
7. **Fuel and History.** Food views, `ProteinWeekChart`, History calendar, `WorkoutRow`, `WorkoutDetailView`,
   `ExerciseProgressView`, and the charts.
8. **Settings and edges.** Settings forms, sign-in, Health onboarding, Hevy import, the guided player, the exercise library
   and editor.
9. **Lock-in.** The CI grep check against hard-coded hues and `.font(.system(` outside `Core/Design/`, removal of the
   unused `RecoveryColor` ramp, and the final screenshot refresh.

Estimated size: A ≈ 7 PRs (phases 1–5, then 6–9 folded into two), C ≈ 8, B ≈ 10 (the wheel, the icon set, and the
two-role type pass at every call site).

## 7. Accessibility

- **Contrast.** Text uses only Ink or Ink2. Every Ink2 value is at least 4.5:1 on its paper (A 5.3, B 6.6 dark / 5.6
  light, C 5.9 light / 6.5 dark). Ink3, Rule, Faint and Grid are never used for text. Controls (field underlines,
  button frames, gauge cells, set marks) use Ink so they pass the 3:1 non-text contrast rule (WCAG 1.4.11). Hairlines that
  only separate content are exempt.
- **No meaning by color alone.** This is already a goal of the brief, and it fixes a current issue: green/amber/red recovery
  and the green completed row. Each state needs two signals out of shape, fill, position and text.
- **Increase Contrast.** When `colorSchemeContrast == .increased`, hairlines become 1 pt, Ink2 moves to Ink, and the
  grid (B) and dotted rules (C) become solid.
- **Tap targets.** Text buttons (Skip, Finish, Discard, +15) and square marks keep a 44×44 pt hit area with
  `.contentShape(Rectangle())` and a `frame(minWidth:minHeight:)`, whatever they look like. Set marks in the logger
  are 44 pt wide even when drawn at 11 pt.
- **Mono numerals.** Choose faces with a clearly different 0/O and 1/l/I, and enable a slashed or dotted zero where the
  font offers it as an OpenType feature. Live numbers (timer, elapsed time) must be tabular so they don't jitter. In B this
  rules out serif numerals for anything that changes.
- **Dynamic Type.** All roles use `relativeTo:`. Mono text is about 15% wider than SF Pro, so long exercise names (for
  example "Barbell Bench Press - Medium Grip") must wrap, not truncate. Set rows need to be checked at AX3, where the C
  column grid will reflow to two lines per set.
- **Uppercase labels.** Use `.textCase(.uppercase)`, never uppercase source strings, so VoiceOver does not spell
  words out. Keep labels to 1–3 words.
- **Thin weights.** No Light/300 weight under 20 pt. Dark mode text never uses weights below Regular.
- **Motion.** The rest ring and gauge animations respect Reduce Motion. The existing `.contentTransition(.numericText())`
  stays.
- **Charts and the radial chart.** Provide `accessibilityChartDescriptor` or a per-element label, with the sorted list as
  the accessible alternative.

## 8. Open questions

1. **Tab bar.** Should we keep the iOS 26 Liquid Glass `TabView` (free behaviour, but a rounded glass capsule that works
   against the brief) or build a custom flat tab bar (loses system minimize-on-scroll and accessibility defaults)?
   Recommendation: keep the system bar tinted monochrome, then decide after Phase 3. The same applies to the glass
   toolbar buttons (Discard and Finish).
2. **Light or dark default.** A and C are designed light first and B dark first. Should the app follow the system setting or
   offer a manual override in Settings?
3. **Is any color allowed at all?** For example, system red for destructive confirmations, or a single semantic
   "warning" hue for `under_recovered` engine warnings. The proposal says no, except for the system alert's destructive role.
4. **Exercise media.** GIF thumbnails and YouTube are in full color. Options: grayscale them in lists, hide thumbnails in
   lists and show media only on the exercise page, or keep color as the one exception.
5. **Body map vs. radial chart (B).** Is the body map still the primary recovery view, or does the chart replace it?
6. **Font licensing and size.** All candidates are OFL (Google Fonts), and size is small: one family ≈ 300–600 KB.
   Confirm we are fine bundling them, and whether the widget extension gets its own copy.
7. **Wordmark and app icon.** Does the redesign include a new monochrome app icon (`AppIcon.appiconset`) and an
   "Eddy" wordmark for sign-in?
8. **Web pages.** Should the backend's minimal HTML pages (`backend/src/web/pages.ts`, `backend/src/oauth/pages.ts`) adopt
   the same tokens for consistency?
