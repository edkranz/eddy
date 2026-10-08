# Eddy visual redesign: Grey Ledger

- **Status:** final design, ready to implement · 2026-10-07. Default theme: **Book**.
- **Visual reference:** the "Eddy Monochrome Directions" artifact, https://claude.ai/artifact/CG4ZMcCPMJGiiYXv95pwSy.
  Its **Final · Grey Ledger** tab shows:
  - Today, a workout mid-rest and Recovery, in Light, Dark and Book;
  - the checkbox states;
  - the Appearance setting;
  - the token and type tables.
  The other tabs are the history of how the design was chosen.
- **How it was chosen:**
  - Round 1 compared A · Plain Ink, B · Night Chart and C · Logbook.
  - Round 2 compared four hybrids of A and C.
  - The user picked **H3 · Grey Ledger**: C's parts (JetBrains Mono, cool grey paper, inverse controls, 20-cell gauges)
    with A's air (spacing, hairlines, light sentence-case headings).
  - This spec adds the final rules: intensity-only colour, green checkboxes, and three themes.
- **Depends on:** the notifications work on `claude/notifications` (PR #2), which adds the Today GTG card, the
  workout and GTG Live Activities, and the set tick's sound and haptic. This redesign restyles those as well (§10).

## 1. Principles

1. **Ink on paper.** Every screen is ink on paper, with no shadows, rounded cards or tinted section fills. Rules and
   whitespace do the grouping.
2. **Colour means intensity.** Hue appears only where it shows an intensity scale: recovery (body map, recovery gauges
   and dots) and activity intensity (§4). The single exception is the **checked checkbox green** (§7.3).
3. **Inverse for action and state.** The primary action, the active tab or segment, the current set and status tags are
   ink blocks with paper text.
4. **Mono numerals.** JetBrains Mono everywhere. Numbers the user compares sit in tabular columns.
5. **Hairline first.** One device pixel is the default line. Dotted rules divide summary grids only. Heavier strokes
   mean interaction.

## 2. Themes

Settings → **Appearance** offers four choices, in this order. **Book is the default** for new and existing users. The
choice is stored on this iPhone only and is not synced to the server. On the paid team build it is also shared with
this iPhone's widget extension through the App Group, so the Live Activities draw the same paper (§7.12).

| Choice | Paper | iOS colour scheme forced | Notes |
|---|---|---|---|
| **Book** (default) | warm off-white, brown-black ink | `.light` | Stays warm and light even when iOS is in dark mode. System sheets, alerts and keyboards render light. |
| **Light** | cool grey | `.light` | |
| **Dark** | near-black | `.dark` | |
| **System** | Light or Dark, following iOS | none (`nil`) | Changes with the system setting. |

**Storage.**
- `@AppStorage("eddy.appearance")`, with values `book | light | dark | system` and default `book`. An existing install has no stored value, so it gets Book.
- This is the same "on this iPhone only" pattern as the Sounds and Haptics toggles on the notifications branch.
- The root also writes the choice to the App Group's defaults (`group.au.eddy.app`, key `eddy.appearance`) whenever it
  changes (`EddySharedAppearance.publish`). Free (Personal Team) builds have no App Group: `groupDefaults()` is nil and
  nothing is written. A Live Activity reads the paper only when it is drawn, so after a new choice is shared the app
  updates the running workout and GTG activities with their current content to redraw them. UI-test runs (`-eddy-ui-testing`) write nothing either, so their throwaway themes never reach
  the real App Group.
- The Appearance section goes next to "Sounds and haptics" in `Features/Settings/SettingsView.swift`.
- Each row shows the theme name and a one-line description; the selected row gets an ink ✓.
- Footer, paid build: "Saved on this iPhone only. Live Activities use the same paper; with System they follow the lock
  screen's light or dark look." Free build (`FREE_SIGNING`): "Saved on this iPhone only. Live Activities follow the lock
  screen's light or dark look."

**Mechanics.**
- The asset catalog has only Any and Dark appearances, so it cannot hold a third palette. Tokens therefore live in
  Swift: `EddyPalette.light`, `.dark` and `.book`.
- The root view resolves the palette and injects it with `.environment(\.eddyPalette, palette)`. `System` resolves
  from `@Environment(\.colorScheme)`.
- The root also applies `.preferredColorScheme(...)` from the table above and `.tint(palette.ink)`, and sets every
  window's `overrideUserInterfaceStyle` to match (`.unspecified` for System), so leaving a forced Book or Dark for
  System always clears the override.
- `AccentColor.colorset` is set to Book's ink (Any) and Dark's ink (Dark) as a fallback for anything outside the environment.
- UIKit appearances (navigation bar titles, bar buttons, toolbars and the segmented control) are re-applied whenever
  the palette or the Dynamic Type size changes, to new bars and to the bars already on screen. Their fonts scale with
  Dynamic Type up to a cap: inline title 22 pt, large title 40 pt, bar buttons 22 pt, segments 17 pt.

## 3. Tokens

All values are sRGB hex. Contrast is measured against the theme's paper. AA text needs 4.5:1; graphics and UI parts
need 3:1. Token names are the Swift property names on `EddyPalette`.

| Token | Role | Book (default) | Light | Dark |
|---|---|---|---|---|
| `paper` | Screen background; text on inverse blocks | `#F3ECDD` | `#EBECEC` | `#101112` |
| `ink` | Primary text and icons, inverse block fill, section rules (Light, Book) | `#2A2018` · 13.5:1 | `#111213` · 15.8:1 | `#E4E6E6` · 15.1:1 |
| `ink2` | Secondary text; unchecked checkbox border | `#65584A` · 5.9:1 | `#4F5356` · 6.6:1 | `#9DA2A5` · 7.3:1 |
| `muted` | Disabled and decorative marks only, **never text** | `#A39684` | `#8E9294` | `#5A5F62` |
| `rule` | Section hairline, full bleed | `#2A2018` | `#111213` | `#9DA2A5` · 7.3:1 |
| `hairline` | Row hairline inside a section; body map inactive parts | `#DDD2BE` | `#CDD0D1` | `#2B2E31` |
| `dotted` | Dotted dividers inside summary grids | `#8F806D` · 3.3:1 | `#7C8083` · 3.4:1 | `#6B7074` · 3.8:1 |
| `cell` | Empty gauge cell; pressed checkbox fill; body map silhouette | `#E4D9C5` | `#D6D8D9` | `#26292C` |
| `inverseBg` | Primary button, active tab and segment, current set, status tag (= `ink`) | `#2A2018` | `#111213` | `#E4E6E6` |
| `inverseFg` | Text on inverse (= `paper`) | `#F3ECDD` · 13.5:1 | `#EBECEC` · 15.8:1 | `#101112` · 15.1:1 |
| `recoveryLow` | Recovery ramp stop at 0% (Fatigued) | `#A9452F` · 5.0:1 | `#B03F35` · 4.9:1 | `#E0715F` · 6.0:1 |
| `recoveryMid` | Recovery ramp stop at 60% (Recovering) | `#8F650D` · 4.4:1 | `#946A0B` · 4.1:1 | `#D6A548` · 8.4:1 |
| `recoveryHigh` | Recovery ramp stop at 90%+ (Ready) | `#3F7444` · 4.7:1 | `#2F7650` · 4.6:1 | `#5DB386` · 7.4:1 |
| `check` | Checked checkbox fill | `#357A42` · 4.4:1 | `#2A7D4B` · 4.3:1 | `#288853` · 4.3:1 |
| `checkMark` | The check glyph on `check` | `#FFFDF7` · 5.1:1 on check | `#FFFFFF` · 5.1:1 on check | `#FFFFFF` · 4.4:1 on check |

**Notes.**
- The recovery colours also clear 3:1 against `cell` (Book 3.7–4.2, Light 3.4–4.1, Dark 4.7–6.5), so filled and empty
  gauge cells stay distinct.
- The hues are muted versions of `RecoveryColor`'s red, amber and green (§8). They are never used for text.
- Dark's `rule` is `ink2` rather than `ink`, so full-bleed hairlines don't glare on near-black.

```swift
struct EddyPalette: Sendable, Equatable {
    var paper, ink, ink2, muted, rule, hairline, dotted, cell: Color
    var inverseBg: Color { ink }
    var inverseFg: Color { paper }
    var recovery: RecoveryStops          // low, mid, high as RecoveryColor.RGB (the ramp math needs RGB)
    var check, checkMark: Color
    static let light = EddyPalette(paper: Color(hex: 0xEBECEC), ink: Color(hex: 0x111213), /* … per the table … */)
    static let dark = …
    static let book = …
}
```

## 4. The colour rule

**Hue is allowed only in these places:**

| Where | What | Files |
|---|---|---|
| Body map regions (Recovery, the Today mini map, the muscle detail sheet) | Recovery ramp | `Core/BodyMap/BodyMapScrollView.swift`, `RecoveryView.swift`, `MiniHeatmapCard.swift`, `MuscleDetailSheet.swift` |
| Recovery list gauges | Filled cells take the ramp colour of that muscle's % | `Features/Body/Recovery/RecoveryView.swift` |
| Recovery counts and the "Lowest" summary | An 8 pt square in the ramp colour before the number | Today summary, Recovery summary |
| Recovery legend | A ramp strip labelled Fatigued … Ready | `RecoveryView.legend` |
| Imported activity intensity | Light / Moderate / Hard become a chip with an 8 pt square in `recoveryHigh` / `recoveryMid` / `recoveryLow`, with the text in ink (today it is orange text) | `Features/History/Views/ActivitiesListView.swift:65`, `ActivityDetailView.swift` |
| Checked checkbox | `check` + `checkMark` | §7.3 |

**Everything else is ink.** That covers:
- protein, grease-the-groove and skill progress (ink gauges);
- PRs;
- plan status;
- warnings (ink with a `!` glyph and text);
- superset markers (letter plus bracket rule);
- every chart (ink marks, dashed targets, hollow points for approximate values).

The only system-coloured element left is the destructive role in system alerts. Swipe actions, destructive ones
included, are tinted with the palette (`.eddySwipeTint()`): `ink`, or `muted` in Dark so the white label stays readable.

Hard-coded hues to remove: `.red` ×16, `.orange` ×9, `.green` ×8, `.blue` (StatusBadge), `.yellow` ×1, and the superset palette
`[.blue, .orange, .purple, .green, .pink, .teal]` (`Features/Workout/SupersetViews.swift`). The other sites are in
`PlanCardView.swift`, `SetRowView.swift`, `ProteinRingView.swift`, `ProteinWeekChart.swift`, `ProgressRing.swift`,
`ProgressChart.swift`, `RecoveryView.swift`, `MiniHeatmapCard.swift` and `SignInView.swift`. A CI grep in Phase 8 keeps
them out.

## 5. Typography: JetBrains Mono

Bundle the six static weights of JetBrains Mono (OFL 1.1): Light 300, Regular 400, Medium 500, SemiBold 600, Bold 700,
ExtraBold 800.
- Put them in `ios/Eddy/Resources/Fonts/` and list them under `UIAppFonts` for both the `Eddy` and `EddyWidgets` targets in
  `ios/project.yml`.
- Add the licence to `Resources/Licenses/` and `AcknowledgementsView`.
- Static files avoid relying on variable-font instance names. If the variable TTF turns out to resolve its weights
  through `Font.custom(…).weight(…)` on iOS 26, it can replace them.

Every role is `Font.custom(face, size:, relativeTo:)`, so Dynamic Type scales it. No italic face is bundled, so
nothing is set in italics (notes are `caption` `ink2`). Labels use `.textCase(.uppercase)` and
`.tracking`, never uppercase strings.

| Role (`EddyTextStyle`) | Replaces | Weight | Size / leading (pt) | Tracking | Use |
|---|---|---|---|---|---|
| `display` | `.largeTitle` | Light 300 | 34 / 38 | −3% | Screen titles (Today, Recovery) |
| `title` | `.title`, `.title2`, `.title3` | Medium 500 | 22 / 27 | −2% | Plan name |
| `headline` | `.headline` | SemiBold 600 | 16 / 21 | 0 | Exercise names, GTG program name |
| `body` | `.body`, `.callout`, `.subheadline` | Regular 400 | 15 / 22 | 0 | Rationale, list text |
| `caption` | `.footnote`, `.caption`, `.caption2` | Regular 400 | 12 / 16 | 0 | Meta lines in `ink2` |
| `label` | section headers, field labels | SemiBold 600 | 11 / 14 | +14%, uppercase | "TODAY'S PLAN", "REST" |
| `micro` | table headers, summary keys, tab labels | SemiBold 600 | 9 / 12 | +12%, uppercase | "SET  PREVIOUS  KG" |
| `button` | button labels | ExtraBold 800 | 12 / 16 | +10%, uppercase | `[ START ]` |
| `data` | `monospacedDigit()` sites, set inputs, stats | Bold 700 | 17 / 22 | 0, tabular | 62.5, 8, @2 |
| `stat` | summary values | Bold 700 | 17 / 20 | −1% | 08/22, Quads 52% |
| `countdown` | GTG next prompt | Bold 700 | 28 / 28 | −2% | 0:43:51 |
| `timer` | rest timer, guided player, Live Activity countdown | Light 300 | 46 / 46 | −4% | 01:24 (zero-padded mm:ss) |

No Light weight below 20 pt. In Dark, text below 30 pt is Regular or heavier.

## 6. Layout, rules and lines

- **Gutter:** 20 pt side padding everywhere, the logger included.
- **Section:** 16 pt top, 18 pt bottom, 10 pt gap between children.
- **Row:** 9 pt top and bottom.
- **Section rule:** a hairline (`1 / displayScale`) in `rule`, full bleed, above every section. There are no cards (§7.5).
- **Row rule:** a hairline in `hairline` between rows inside a section.
- **Dotted rule:** 1 pt dots (dash `[1, 2]`) in `dotted`, used only for the internal dividers of summary grids.
- **Frame:** 1 pt `ink` above the rest panel. There are no other heavy rules.
- **Corner radius:** 0 on everything Eddy draws. Only system sheets and alerts keep their radius.
- **Increase Contrast** (`colorSchemeContrast == .increased`):
  - hairlines become 1 pt `ink2`;
  - dotted rules become solid;
  - `ink2` text moves to `ink`;
  - the unchecked checkbox border becomes `ink`.

## 7. Components (`ios/Eddy/Core/Design/EddyComponents.swift`)

### 7.1 Inverse button (primary)
- Fill `inverseBg`, label `inverseFg` in the `button` style, written `[ START ]`.
- Minimum height 44 pt, no radius.
- Pressed: fill `ink2`. Disabled: fill `muted`.
- `accessibilityLabel` is the bare word ("Start"), so VoiceOver doesn't read the brackets.
- One per screen region. Used for Start, Finish, Skip rest, `[+]` GTG on the Live Activity, and Save in sheets.
- Replaces `.borderedProminent` ×10.

### 7.2 Outline button (secondary)
- 1 pt `ink` border, transparent fill, `ink` label in the same style (`[ SKIP ]`, `[−15]`, the live workout's `[⌄]`).
- Pressed: fill `cell`.
- Paired with an inverse button in a 1.5fr / 1fr grid with a 6 pt gap (`EddyButtonPair`). The row is as tall as the
  taller button; at accessibility sizes the two stack, full width, and a label may take two lines.
- Replaces `.bordered` ×8.
- **Small variant** (top bar): label 11 pt with 6 × 10 padding, keeping a 44 pt hit area.

### 7.3 Checkbox (`EddyCheckbox`)

**Shape.** A square, drawn 20 pt with a 44 pt hit area (`.contentShape(Rectangle().inset(by: -12))`), no radius.

| State | Border | Fill | Glyph | Motion |
|---|---|---|---|---|
| Unchecked | 1.25 pt `ink2` | none | none | none |
| Pressed | 2 pt `ink` | `cell` | none | scale 0.90 |
| Checked | `check` | `check` | ✓ in `checkMark`, 2.6 pt square-cap stroke | fill pops (0.86 → 1.09 → 1.0, 300 ms); check stroke draws in 220 ms |
| Unchecked on an inverse row | 1.25 pt `inverseFg` | none | none | none |

- **On check:** the existing `.loggedHaptic` and `SoundEffects.play(.setLogged)` from the notifications branch fire.
  Unchecking reverses the animation, silently.
- **Reduce Motion:** the colour changes instantly; there is no press shrink, pop or draw.
- **VoiceOver:** "Set 2, not done", button. The state is the value only (no Selected trait, which would read it
  twice). The GTG tick reads "logged" while it is green and no value otherwise: it is a repeatable action, not a state.
- **Replaces** the `circle` / `checkmark.circle.fill` button in `SetRowView.doneButton`.
- **GTG tick variant** (46 pt, 1.5 pt border, 26 pt check, "+4" `micro` caption underneath):
  - each tap logs one set at the program's reps;
  - the box fills green for 1.2 s, then returns to unchecked, ready for the next set;
  - a second tap during that window is ignored (`justLogged` on the branch).
  - It replaces the inverse tick block in `GTGTodayCard`.

### 7.4 Gauge (`EddyGauge`)
- 20 cells with 1 pt gaps, 9 pt tall. Filled cells = `round(pct / 5)`.
- Empty cells are `cell`.
- Filled cells are `ink` (protein, GTG prompts answered, skill progress), or the recovery ramp colour of the value for
  recovery.
- Optional 90% tick: 1 pt `ink`, running 3 pt above and below the bar. It is on for recovery and off for the others.
- Always paired with the printed number. `accessibilityValue` is "52 percent".

### 7.5 Section (what used to be a card)
- No container. A full-bleed `rule` hairline on top, then a label row: `label` on the left, and on the right `micro`
  meta or a status tag.
- Body content follows with a 10 pt gap.
- The GTG card, Today's plan, Recovery and Protein are sections.
- Replaces `insetGrouped` List cards: `List` uses `.listStyle(.plain)`, `.listRowSeparatorTint(hairline)`,
  `.scrollContentBackground(.hidden)` and the `paper` background.
- Plain lists pin section headers while rows scroll under them, so headers (`EddyListHeader`, `EddyListSection`
  headers, "SUPERSET A") sit on `paper`, full width.

### 7.6 Summary grid
- A 2×2 grid (Today) or 4-up row (Recovery counts, workout telemetry), with hairline `rule` above and below and dotted
  internal dividers.
- Key in `micro` `ink2`; value in `stat`; unit in `caption` `ink2`.
- Recovery values may carry an 8 pt ramp square.

### 7.7 List row
- `body` text, `caption` meta in `ink2`, an optional 18 pt index column in `ink2`, and a 9 pt vertical pad.
- The exercise row in Today: index, name, then "3 × 6–8 · 62.5 kg · RIR 2".
- The recovery row: name in `headline`, % in `data`, gauge, then "+34h" or "now" in `ink2`.

### 7.8 Set table (live workout)
- **Columns:** Set (32 pt), Previous (flex, at least 64, `ink2`), kg (52, `data`), Reps (52), RIR (30), Done (44), 6 pt
  apart. A `data` figure is 10.2 pt wide, so 52 pt holds "102.5". The widest row (bodyweight with an added load,
  BW menu 22 + field 52, and RIR on) is 328 pt, inside the 335 pt a 375 pt phone leaves.
- **Accessibility sizes:** each set takes two lines: Set, Previous and Done, then the inputs and RIR, which grow with
  their text instead of clipping it.
- **Header:** `micro` `ink2`.
- **Current set:** the whole row is inverse. Editable values sit in the row; previous values are 70% `inverseFg`. A
  superset's leading bracket turns `inverseFg` on it.
- **Future sets:** `ink2` placeholders.
- **Done sets:** the green checkbox.
- **After a tick:** the list scrolls the next set (the Live Activity's cursor: round-robin in a superset, per-side rows
  together) to the middle of the screen, animated unless Reduce Motion is on. Unticking doesn't scroll.
- **Number fields:** focus puts the cursor after the value, wherever the tap landed (`NumericField`, every row,
  the inverse one included), so the next digit extends it.
- **Swipe-to-delete:** stays as it is.
- **Add set:** `[+] ADD SET` in `label` `ink`.

### 7.9 Tab bar
- Text-only labels in `micro`: TODAY, TRAIN, BODY, HISTORY, FUEL.
- The active tab is an inverse block.
- A `rule` hairline on top and the `paper` background.
- Built per decision 1a (§13): a `TabView(selection:)` keeps each tab's state with the system bar hidden
  (`.toolbar(.hidden, for: .tabBar)`), and `EddyTabBar` sits in each tab's bottom safe area (hidden while the keyboard
  is up), under the minimised live workout's resume bar. Only the selected tab is on screen, so a tab's `.task` and `.onAppear` run again when it comes back.
- Re-tapping the selected tab pops it to its root, or scrolls it to the top when it is already there. The tab's own
  state (Train's segment, History's month) is kept.
- Accessibility: the bar has the tab bar trait, the active tab the selected trait; labels stop growing at xxxLarge and
  show the large content viewer on a long press.
- Also restyle the Body segmented control as chips: inactive chips have a
  1 pt `hairline` border and `ink2` text; the active chip is inverse.

### 7.10 Rest panel
- A `paper` panel with a 1 pt `ink` top rule.
- Top line: "REST" and the detail ("Dips - Chest Version · set 1 of 3") in `label`.
- `timer` mm:ss followed by "/ 02:00" in `caption`.
- The tick ruler:
  - a tick every 10 s, longer every 30 s, with `micro` labels;
  - a 3 pt `ink` elapsed bar and a triangle marker.
- Buttons: `[−15]` and `[+15]` outline, `[SKIP]` inverse.
- Replaces `RestTimerBar`'s `.bar` material and `.bordered` buttons.
- **Keyboard:** the panel never rides up on the keyboard. While a set is being typed it stays at the bottom, under the
  keyboard, and the set list keeps the whole space above the keyboard. The first scroll puts the keyboard away
  (`.scrollDismissesKeyboard(.immediately)`, also in the routine editor), and so does ticking a set, so the rest it
  starts shows.

### 7.11 Status tag and warnings
- Status tag: inverse, `micro`, 2 × 6 padding: PLANNED, IN PROGRESS, DONE, SKIPPED. Skipped uses an outline instead of
  inverse; Done takes the ticked checkbox's `check` fill with `checkMark` text (§7.3), so a finished plan reads green.
- Warnings: `body` `ink` with a leading `!` in a 1 pt square (14 pt, growing with Dynamic Type). No orange.

### 7.12 Live Activities (`ios/EddyWidgets`, from the notifications branch)
- **Paper (decision 3, resolved):** the lock screen uses the paper chosen in the app. The widget extension reads it
  from the App Group (`EddySharedAppearance.read`), so Book stays warm even on a dark lock screen, and Light and Dark
  stay as chosen. With System, with nothing shared yet, and on free builds (no App Group), it follows the lock screen's
  light or dark look. Increase Contrast applies as in the app (§6).
- **Colours:** `LiveActivityLockScreen` injects the palette, sets `activityBackgroundTint(paper)` and
  `activitySystemActionForegroundColor(ink)`. Widget views use the palette's concrete `Color`s (e.g.
  `activitySecondary()` for `ink2`) rather than the environment-resolved `EddyToken` style.
- **Dynamic Island:** always the Dark tokens on the island's black (`islandStyle()`).
- **Restyle:**
  - JetBrains Mono roles (fonts bundled in the widget target);
  - `ActivityEyebrow` uses `micro`;
  - `TickBlock` and `OutlineBlock` lose their 6 pt radius (radius 0);
  - `TickBlock` stays the inverse primary action (**Done set**, **+5 Pull-ups**);
  - the finished state's static check becomes the green checked box (§7.3);
  - the rest countdown uses `timer`, with a linear `ink` progress bar instead of a ring;
  - no recovery colours.
- **Fitting the 160 pt lock screen.** A lock screen Live Activity gets at most 160 pt; anything taller is cut off.
  - The lock screen caps Dynamic Type at xLarge and pads 16 pt across, 12 pt down.
  - Every line is one line (`lineLimit(1)`; the title and detail may shrink to 80%).
  - Workout: the rest countdown is `timer` Light at a fixed 34 pt, not 46. While resting, the workout line
    ("PUSH A · 10/18 sets · 12:04") is hidden, and `+30s` and Pause sit on the progress bar's line. Otherwise Skip set
    (40 pt) sits beside the 60 pt tick.
  - GTG: the status line sits under the eyebrow, beside the countdown. One program gets a 56 pt tick; two get 40 pt
    ticks and the countdown in `headline`; three, or a finished day with two, go side by side in columns.
  - `EddyWidgetsTests/LiveActivityLayoutTests` lays out the real views at 343 and 370 pt wide, from Large to AX5, and
    fails above 160 pt. Measured at Large / xLarge (and above): workout ready 125 / 137, resting 141 / 146, finished
    108 / 118; GTG with one program 125 / 128, two 142 / 157, three 144 / 156.
  - Still check on a device: the system may add its own margins.

## 8. Body map

**The shapes do not change.** These all stay as they are:
- `BodyMapArtwork.swift` and its source `ios/scripts/bodymap/{front,back}.svg`;
- region ids, hit-testing, zoom, pan, labels and selection.

**Strokes and fills become theme tokens.** `BodyMapScrollView.Palette(dark:)` becomes `Palette(palette: EddyPalette)`:

| Layer | Today | Grey Ledger |
|---|---|---|
| Silhouette fill | grey 0.925 / 0.16 | `cell` |
| Outline | grey 0.74 / 0.34 @ 1 pt | `ink` @ 0.9 pt |
| Details (head, hands, feet) | grey @ 0.6 pt | `ink2` @ 0.6 pt |
| Inactive parts (knees, tibialis) | grey 0.86 / 0.21 | `hairline` |
| Region seam | white 55% / black 35% @ 0.5 pt | `paper` @ 0.6 pt |
| Selection | grey 0.08 / white @ 2.5 pt | `ink` @ 2.5 pt |
| No data | grey 0.78 / 0.30 | `muted` |

- **Widths.** They move from `applyLineWidths()` into `EddyStroke.bodyMap` and stay constant on screen (still divided
  by `pointsPerUnit`).
- **Recovery fill.** Keep `RecoveryColor`'s ramp math: OKLab/OKLCH mixing, red to amber over 0–60%, amber to green over
  60–90% with eased lightness, green at 90% and up. Only the three stop colours change, to the theme's `recoveryLow`,
  `recoveryMid` and `recoveryHigh`:
  - `RecoveryColor.rgb(for:)` gains a `stops:` parameter, defaulting to the Light stops;
  - `cgColor(for:alpha:)` passes the palette's stops;
  - the dimmed alpha (0.45) for unselected regions stays.
- **Labels.** `RecoveryColor.label` thresholds stay: Ready 90+, Recovering 70+, Fatigued below 70.
- **Tests.** `RecoveryColorTests` in `EddyTests/BodyMapTests.swift` gain per-theme stop checks.
  `BodyMapScrollViewTests` (shapes, hit-testing) are untouched.

## 9. Screens

### Today (`Features/Today/TodayView.swift`)
Top to bottom:
1. The `display` title "Today", with the date and Settings in `label` above it.
2. The **GTG section**, first, as on the notifications branch: "NEXT PROMPT 10:00", the live `countdown`, then a row
   per program with the name (`headline`), "3 sets · 12 reps today · 4 per set" (`caption`), an `ink` gauge of prompts
   answered ("3 of 15"), and the 46 pt GTG tick checkbox.
3. The **summary grid**: Ready 08/22 (ramp square), Lowest Quads 52% (ramp square), Protein 78/131 g, This week 3
   workouts.
4. **Today's plan**: title, meta, the `›` reasoning lines, then `[ START ]` and `[ SKIP ]`.
5. **Exercises**, as list rows.
6. **Recovery**: the mini body map and a recovering line.
7. **Protein**: a `stat`-sized number with an `ink` gauge.

### Live workout (`Features/Workout/LiveWorkoutView.swift`, `SetRowView.swift`)
- **Top bar:** `[⌄]` outline ("Minimise workout") and the workout's `···` menu (Add exercise, Reorder exercises, and
  Discard workout behind its confirmation), "PUSH A" `label`, `[FINISH]` inverse.
- **Minimised:** `[⌄]` takes the full-screen workout down while it keeps running (the clock, the rest timer and the
  Live Activity carry on). Every tab then shows a resume bar above the tab bar, hidden with it while the keyboard is
  up: `paper` under a 1 pt `ink` rule, the name in `label`, the workout clock in `caption` `ink2`, "REST" and the
  countdown in `data` while resting, and a `⌃`. Both clocks are system timer texts, so nothing redraws per second.
  Tapping the bar brings the workout back; so do Start on a routine or an empty workout while one runs, and the
  rest-over notification (`AppRoute.liveWorkout`). A workout that starts is never minimised (`AppModel.minimisedWorkoutId`
  names the one that was).
- **Telemetry strip:** Time, Vol kg, Sets, Ex.
- **Per exercise:** an exercise block with the name in `headline` and "Next target 65 kg × 6 · rest 2:00" in
  `caption`, then the set table (§7.8).
- **Rest panel** (§7.10) at the bottom.
- **Finish:** finishes at once when every set is ticked. Otherwise it asks, counting what would be dropped ("2 sets
  aren't ticked. Unticked sets are discarded."); a workout with no sets asks too (`FinishCheck`).

### Body → Recovery (`Features/Body/Recovery/RecoveryView.swift`)
- `display` "Recovery": the Body tab's large title names the chosen segment (Recovery, Measurements, Photos).
- Chips: Recovery, Measurements, Photos.
- 4-up counts: Ready, Recovering, Fatigued (each with a ramp square) and As of.
- The full body map and the legend strip.
- The recovery table (§7.7), sorted from least recovered.

## 10. What the notifications branch adds, and how it is restyled

| From PR #2 | File(s) | Redesign |
|---|---|---|
| GTG card at the top of Today, countdown, tick, holds and pauses | `Features/GTG/GTGTodayCard.swift`, `TodayView.swift` | Section (§7.5), `countdown` style, the GTG checkbox variant (§7.3), `ink` gauge. Hold and pause lines in `caption`. |
| Set tick sound and haptic | `SetRowView.swift`, `SoundEffects` | Kept. They fire on the checkbox's checked transition. |
| Workout and GTG Live Activities | `EddyWidgets/WorkoutLiveActivity.swift`, `GTGDayLiveActivity.swift`, `LiveActivityStyle.swift` | §7.12 |
| Notification settings, primer, plan time sheet | `NotificationSettingsView.swift`, `NotificationPrimerView.swift`, `PlanTimeSheet.swift` | Token and type pass; forms keep their grouped structure. |
| Sounds and Haptics toggles | `SettingsView.swift` | The Appearance section sits next to them. |

Land the redesign after PR #2 merges, or rebase onto it. Phases 3–5 touch the same files.

## 11. Migration plan (PR-sized)

Re-run `EddyUITests/ScreenshotTour.swift` after each phase, in all three themes, and refresh `docs/screenshots/`.

1. **Foundation.**
   - `Core/Design/`: `EddyPalette`, `EddyTextStyle`, `EddyStroke` and the environment key.
   - The Appearance setting and root wiring (`App/RootView.swift`, `SettingsView.swift`).
   - Bundled fonts (both targets), OFL acknowledgements, UIKit appearance, and `AccentColor` = ink.
2. **Primitives.** Inverse and outline buttons, `EddyCheckbox`, `EddyGauge`, section header, summary grid, list style,
   status tag, chips, and the `NumericField` restyle. Each gets SwiftUI previews in all three themes.
3. **Today.** `TodayView`, `PlanCardView` (status tag, actions, warnings), `PlanRationaleView`, `GTGTodayCard`,
   `ProteinRingCard` (number plus gauge), `MiniHeatmapCard`, `MobilitySuggestionCard`, `UpcomingPlansView`.
4. **Live workout.** `LiveWorkoutView` (top bar, telemetry, rest panel), `SetRowView` (set table, checkbox),
   `SupersetViews` (palette removed), `WorkoutToolsViews`, `WorkoutSummary`.
5. **Body map and recovery.** `Palette(palette:)`, stroke tokens, `RecoveryColor` stops, legend, recovery table,
   `MuscleDetailSheet`, and the tests.
6. **Live Activities.** `LiveActivityStyle`, `WorkoutLiveActivity`, `GTGDayLiveActivity` (§7.12).
7. **Everything else.**
   - Train, skills (`ProgressRing` becomes a gauge), GTG screens, measurements, photos;
   - History (charts in ink, the activity intensity chip), Fuel;
   - Settings forms, sign-in, the guided player, the exercise library.
8. **Lock-in.**
   - A CI grep rejecting hard-coded hues, `.font(.system(` and `cornerRadius` outside `Core/Design/`.
   - Final screenshots in all three themes.

## 12. Accessibility

- **Text contrast.** Text uses only `ink`, `ink2` and `inverseFg`. All are at least 5.9:1 in every theme (§3).
  `muted`, `hairline` and `cell` are never text.
- **Controls** (checkbox borders, button frames, gauge fills, field underlines) are at least 3:1 against paper.
- **Colour is never alone.** Every recovery colour sits next to a printed % or label. The checkbox's states also
  differ by fill and glyph, and VoiceOver reads the state.
- **Tap targets** are at least 44 × 44 pt (checkbox, small top-bar buttons, chips).
- **Dynamic Type.** Mono text is about 15% wider than SF Pro. At accessibility sizes:
  - the set table reflows each set to two lines (§7.8);
  - button pairs stack, and button labels may wrap to two lines;
  - the live workout's top bar puts the workout name on its own line above `[⌄]`, `···` and `[FINISH]`;
  - the rest panel puts `[SKIP]` on its own line under `[−15]` `[+15]`.
  - A button pair whose labels don't fit side by side (the stretch dose's "Start <routine>") stacks at any size.
- **Reduce Motion** removes the checkbox pop and draw, the timer animations and the gauge fills.
- **Increase Contrast:** see §6.

## 13. Open decisions for the user

1. **Tab bar.**
   - (a) A custom flat bar exactly as mocked, with text labels and an inverse active tab. This hides the system bar
     with `.toolbar(.hidden, for: .tabBar)` and keeps `TabView` for state.
   - (b) The iOS 26 Liquid Glass bar, tinted ink, with text labels, but no inverse block and a rounded glass capsule.
   - Recommendation: (a).
2. **RIR colour.** Colour the RIR value as an effort scale (0–1 red, 2–3 amber, 4+ green)? The colour rule allows it.
   Proposed: off, to keep the logger calm.
3. **Live Activities in Book.** *Resolved:* the app shares the theme through the App Group on the paid team, and free
   builds fall back to the lock screen's light or dark look (§2, §7.12).
4. **Exercise thumbnails.** Full-colour GIF frames sit in exercise rows. Options: grayscale in lists and colour on the
   exercise page; hide them in lists; or leave them as they are.
5. **The bright current-set row in Dark.** It is an ink (near-white) block. Keep it, or use `ink2` for a softer block
   in Dark only?
6. **App icon and sign-in wordmark** in Grey Ledger: in scope or later?

## 14. Ledger depth (2026-10-07)

The user keeps Grey Ledger (mono, papers, ink, uppercase micro labels, the inverse current set) but found it flat and
cluttered. Approved direction: mockup v2 ("more cards, same Book look").

**Depth tokens** (`EddyPalette.Depth`, every theme): the paper goes one step deeper and sections sit on a lighter
`card` with a 1 pt `cardEdge`, a 1 pt `cardPrint` edge under it and one soft shadow (`shadow` × `shadowOpacity`, 5 pt
blur, 3 pt down). Keys print a hard 2 pt offset shadow: `keyShadow` under ink (primary) keys, `keyEdge` (border and
shadow) for secondary keys and the checkbox, `checkShadow` under a ticked box. On inverse blocks keys and fields use
`inverseRaised` faces with `inverseKeyShadow`; text on inverse is `inverseText` (the card on Book and Light, the paper on
Dark). Inputs get a `field` face. Increase Contrast draws `cardEdge` and `cardPrint` in `ink2`.

| | Book | Light | Dark |
|---|---|---|---|
| paper | `#E8DFCC` | `#E1E3E3` | `#0C0D0E` |
| card | `#F8F3E7` | `#F6F7F7` | `#18191B` |
| cardEdge / cardPrint | `#DCD0BA` / `#CDBFA6` | `#D3D6D7` / `#C3C7C9` | `#2E3134` / `#000000` |
| shadow | ink at 9% | ink at 8% | black at 45% |
| keyShadow / keyEdge | `#8F806D` / ink | `#7C8083` / ink | `#6B7074` / `#9DA2A5` |
| field / inverseRaised | `#EFE6D4` / `#3A2F25` | `#ECEDEE` / `#2A2C2E` | `#202225` / `#C9CCCD` |

**Shapes.** Pieces of card (2026-10-08): cards, tiles, List card groups and keys 2 pt corners, tags 1 pt, the floating
rest card and PR toast 3 pt (`EddyRadius`); radii and shadows stay in `Core/Design` and `Shared/Design` (the design
check still bans them elsewhere).

**Components.** `EddySection` is a card (`EddyCard`); `EddySummaryGrid` draws stat tiles; List and Form sections
(`EddyListSection`) are the same card drawn across the List's rows (2026-10-08), so Lists keep swipe actions,
reordering and lazy rows: one card surface (`EddyCardSurface`) drawn whole or in pieces (`EddyCardPiece`: top, middle,
bottom). The section's title sits inside the card's top row like `EddyCard`'s title row, rows are middle pieces with
`cardPad` insets and row hairlines between them, and a thin closing row (its own section, so the last row draws no
separator) closes the card with the print edge and shadow. The List itself is narrowed to the card column, so every
edge spans exactly the card; Forms are plain Lists because iOS 26 rounds every Form section. Buttons, chips, the checkbox (26 pt; GTG 44 pt with its reps inside), top-bar items (`EddyBarKeyStyle`,
no glass) and `[+ ADD SET]` (dashed) are keys; pressed, the face drops onto its shadow, or darkens under Reduce Motion.
`EddyStatusTag` gains a green DONE tone. The live workout draws one card per exercise across its rows (`EddyCardPiece`;
supersets carry a 3 pt ink rule) and the rest timer is a floating inverse card with a thin progress bar (no ruler). Live
Activities sit on the card colour with key blocks; their sizes are unchanged.

**Copy cut.** Today: the plan's rationale (now on the plan's page, opened from its name), "Recovering: …", "As of …",
"7-day avg", "Log your weight to set a target", GTG's "· N per set", "reps today" and "3 of 15"; Recovery: the As-of
tile and line, "Tap a muscle · pinch to zoom · double-tap to reset" (now the map's VoiceOver hint); the rest card's long
"Next: …" line (now "next Bench Press · set 2/3"); long Settings and Notifications footers. Stale recovery data still
shows its warning; VoiceOver keeps the full counts.
