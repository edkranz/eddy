#!/usr/bin/env bash
# Grey Ledger lock-in (docs/superpowers/specs/2026-10-06-redesign-design.md §11, phase 8): hue only where it means
# intensity, JetBrains Mono roles instead of system text styles, and no rounded corners. Tokens, type and components
# live in Core/Design and Shared/Design, which are exempt. Shared chrome (bar keys, "···" menus, add keys, inputs,
# error alerts, sheet paper) goes through its Core/Design component, never a hand-built copy. Runs in scripts/test.sh
# and in Xcode Cloud (ci_scripts/ci_post_clone.sh), where a violation fails the build.
# Usage: ios/scripts/check-design.sh   (exits non-zero and lists each offending line)
set -uo pipefail
cd "$(dirname "$0")/.."

paths=(Eddy EddyWidgets Shared)
# grep prints paths relative to ios/ ("Shared/Design/…", "Eddy/Core/Design/…"), so anchor at the start or a slash.
exclude='^([^:]*/)?(Core/Design|Shared/Design)/|^[^:]*BodyMapArtwork\.swift:'
styles='largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2'
patterns=(
  # Hard-coded hues and system greys.
  '\.(red|orange|green|blue|yellow|purple|pink|teal|mint|cyan|indigo|brown|gray|grey)\b'
  'Color\.(red|orange|green|blue|yellow|purple|pink|teal|gray|accentColor|secondary|primary)\b'
  'foregroundStyle\(\.(secondary|tertiary|quaternary|primary)\)'
  '\.(tertiary|quaternary)\b'
  'accentColor'
  # systemBackground, secondarySystemGroupedBackground, …
  '[Ss]ystem(Grouped)?Background'
  # Literal colours and UIKit system colours: every colour comes from EddyPalette.
  '(Color|UIColor)\((red|hue|white|hex|cgColor):'
  'Color\(\.(sRGB|sRGBLinear|displayP3)\b'
  '\.system(Red|Orange|Green|Blue|Yellow|Purple|Pink|Teal|Mint|Cyan|Indigo|Brown|Gray[0-9]?)\b'
  '(Color|UIColor)\.(black|white|gray|lightGray|darkGray)\b'
  '(foregroundStyle|foregroundColor|tint|fill|stroke|strokeBorder|background|border|listRowBackground|listRowSeparatorTint|presentationBackground)\(\.(primary|secondary|black|white|gray)\b'
  # UIKit's semantic colours (label, separator, fills) resolve outside the palette.
  '(uiColor:[[:space:]]*\.|UIColor\.)(label|secondaryLabel|tertiaryLabel|quaternaryLabel|separator|opaqueSeparator|placeholderText|link|systemFill|secondarySystemFill|tertiarySystemFill|quaternarySystemFill)\b'
  # System text styles and fonts: use Font.eddy / .eddyText.
  "\\.font\\(\\.($styles)\\b"
  "Font\\.($styles)\\b"
  # …also as either branch of a ternary: .font(big ? .headline : .body)
  "\\.font\\([^()]*[?:][[:space:]]*\\.($styles)\\b"
  '\.font\(\.system\('
  # Icons size through Font.eddyIcon (Shared/Design), not Font.system.
  'Font\.system\('
  'UIFont\.systemFont'
  # Only upright JetBrains Mono faces are bundled: no synthesised italics.
  '\.italic\('
  # Eddy draws no radius, cards or materials.
  'cornerRadius'
  'RoundedRectangle'
  'Capsule\('
  'Material\b'
  '\.shadow\('
  'roundedBorder'
  'insetGrouped'
  'ContentUnavailableView'
  '\.borderedProminent'
  '\.buttonStyle\(\.bordered\)'
  # iOS 26 Liquid Glass: Eddy is ink on paper.
  'glassEffect'
  '\.glass(Prominent)?\b'
)

listing=$(mktemp)
trap 'rm -f "$listing"' EXIT
# "file:line:code" for every Swift line outside the exempt files, with comments removed: comments may name the old
# styles ("// was .red"). A comment is a line starting with //, or // after whitespace (so "https://" survives).
grep -rn --include='*.swift' '' "${paths[@]}" | grep -vE "$exclude" |
  sed -E 's#^([^:]+:[0-9]+:)[[:space:]]*//.*$#\1#; s#[[:space:]]+//.*$##' >"$listing"

failures=0
report() {
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    echo "$hit"
    failures=$((failures + 1))
  done
}

for pattern in "${patterns[@]}"; do
  report < <(grep -E "$pattern" "$listing")
done

# A system text style on the line after an open `.font(` (a call split over two lines).
report < <(awk -v styles="$styles" '
  {
    file = $0; sub(/:.*/, "", file)
    code = $0; sub(/^[^:]+:[0-9]+:/, "", code)
    if (file == prevFile && prevCode ~ /\.font\([[:space:]]*$/ && code ~ ("^[[:space:]]*\\.(" styles ")([^A-Za-z0-9]|$)")) print
    prevFile = file; prevCode = code
  }' "$listing")

# Top bars (Core/Design/EddyTopBar.swift): a sheet's Cancel and Save / Done are EddyCancelItem and EddyConfirmItem, a
# screen's other keys EddyBarItem (a button, or a link, picker or key of its own) and EddyBarMenu (a choice of things),
# so every bar draws its keys, labels and placement the same way and nothing on it is a glass pill. The key face itself
# is private to that file. No ToolbarItem or ToolbarItemGroup outside Core/Design, whatever it holds (a Button, a Menu,
# a picker)…
report < <(grep -E '\bToolbarItem(Group)?\b' "$listing")
# …no sheet placement…
report < <(grep -E 'placement:[[:space:]]*\.(cancellationAction|confirmationAction)\b' "$listing")
# …and no bare Button straight in a `.toolbar {`, on its line or as the block's first line.
report < <(grep -E '\.toolbar[[:space:]]*\{[[:space:]]*Button[[:space:](\{]' "$listing")
report < <(awk '
  {
    file = $0; sub(/:.*/, "", file)
    code = $0; sub(/^[^:]+:[0-9]+:/, "", code)
    if (file == prevFile && prevCode ~ /\.toolbar[[:space:]]*\{[[:space:]]*$/ && code ~ /^[[:space:]]*Button[[:space:](\{]/) print
    prevFile = file; prevCode = code
  }' "$listing")

# Shared chrome (Core/Design/EddyChrome.swift): each piece is drawn one way.
# "···" menus: `EddyMoreMenu` in a card or row, `EddyBarMenu` in the top bar; as an Image, a Label or a Button's symbol.
report < <(grep -E '(Image\(systemName|systemImage):[[:space:]]*"ellipsis' "$listing")
# Adding a row to a card: `EddyAddButton` ("[+] ADD SET", the dashed key).
report < <(grep -E '"(\[\+\]|\+ Add)' "$listing")
# The underlined input: `.eddyLedgerField()`.
report < <(grep -E 'overlay\(alignment:[[:space:]]*\.bottom\)[[:space:]]*\{[[:space:]]*Rectangle\(\)' "$listing")
# An error alert is `.eddyErrorAlert(_:message:)`, with its OK: no hand-built OK inside an `.alert(` (counted by braces
# from the `.alert(` line). An OK elsewhere (a sheet's form) is fine.
report < <(awk '
  {
    file = $0; sub(/:.*/, "", file)
    code = $0; sub(/^[^:]+:[0-9]+:/, "", code)
    if (active && file != startFile) active = 0
    if (!active && code ~ /\.alert\(/) { active = 1; startFile = file; depth = 0; opened = 0 }
    if (active) {
      if (code ~ /Button\("OK"/) print
      line = code
      opens = gsub(/\{/, "", line)
      closes = gsub(/\}/, "", line)
      depth += opens - closes
      if (opens > 0) opened = 1
      if (opened && depth <= 0) active = 0
    }
  }' "$listing")
# Sheets, covers and popovers draw on paper, never the system's glass: `eddySheet`, `eddyFullScreenCover` and
# `eddyPopover` (Core/Design/EddyPresentations.swift), never the bare modifier. Allowed bare, by file: a system view
# controller that draws its own background, and a file still to move over.
bare_presentations=(
  'Eddy/Features/History/Views/ExportCSVButton.swift'   # the share sheet (ActivityView)
  'Eddy/Features/Agent/AgentSetupLink.swift'            # SafariView
  'Eddy/Features/Settings/AccountSection.swift'         # its share sheet, and its delete sheet until it moves over
)
report < <(grep -E '\.(sheet|fullScreenCover|popover)\(' "$listing" | grep -vF -f <(printf '%s:\n' "${bare_presentations[@]}"))

# Rows (Core/Design/EddyRows.swift): rows in a card are divided by EddyRowStack's hairline, the one a List draws
# between its rows, never by a dotted rule (dotted rules divide summary grids only)…
report < <(grep -E 'EddyRule\(\.dotted\)' "$listing")
# …and a link row ends in EddyChevron (`.buttonStyle(.eddyLink())`), not a hand-drawn "›".
report < <(grep -E 'Text\("›"\)' "$listing")

# Font.custom must scale with a text style (relativeTo:) or say that it doesn't (fixedSize:).
report < <(grep -E '(Font)?\.custom\(' "$listing" | grep -vE 'relativeTo:|fixedSize:')

if [[ $failures -gt 0 ]]; then
  echo "$failures Grey Ledger design check(s) failed: use EddyPalette tokens, Font.eddy roles and Eddy components."
  exit 1
fi
echo "design checks passed"
