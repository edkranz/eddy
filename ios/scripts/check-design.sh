#!/usr/bin/env bash
# Grey Ledger lock-in (docs/superpowers/specs/2026-10-06-redesign-design.md §11, phase 8): hue only where it means
# intensity, JetBrains Mono roles instead of system text styles, and no rounded corners. Tokens, type and components
# live in Core/Design and Shared/Design, which are exempt. Runs in scripts/test.sh and in Xcode Cloud
# (ci_scripts/ci_post_clone.sh), where a violation fails the build.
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

# Sheet top bars (Core/Design/EddySheetToolbar.swift): Cancel and Save / Done go through EddyCancelItem and
# EddyConfirmItem, so every sheet draws them as the same keys.
report < <(grep -E 'placement:[[:space:]]*\.(cancellationAction|confirmationAction)\b' "$listing")
# A bare Button in a toolbar draws as a glass pill: top-bar buttons are keys (`.eddyBarKey()`), on one line…
report < <(grep -E '\.toolbar[[:space:]]*\{[[:space:]]*Button[[:space:](\{]|ToolbarItem\(.*\{[[:space:]]*Button[[:space:](\{]' "$listing" |
  grep -v 'eddyBarKey')
# …or as the first line of a `.toolbar {` block.
report < <(awk '
  {
    file = $0; sub(/:.*/, "", file)
    code = $0; sub(/^[^:]+:[0-9]+:/, "", code)
    if (file == prevFile && prevCode ~ /\.toolbar[[:space:]]*\{[[:space:]]*$/ && code ~ /^[[:space:]]*Button[[:space:](\{]/ && code !~ /eddyBarKey/) print
    prevFile = file; prevCode = code
  }' "$listing")

# Rows (Core/Design/EddyRows.swift): rows in a card are divided by EddyRowStack's row separator, the hairline a List
# draws between its rows, never by a dotted rule (dotted rules divide summary grids only)…
report < <(grep -E 'EddyRule\(\.dotted\)' "$listing")
# …and a link row ends in EddyChevron, not a hand-drawn "›" (PlanRationale's "›" is a bullet, not a link).
report < <(grep -E 'Text\("›"\)' "$listing" | grep -v '/PlanRationale\.swift:')

# Font.custom must scale with a text style (relativeTo:) or say that it doesn't (fixedSize:).
report < <(grep -E '(Font)?\.custom\(' "$listing" | grep -vE 'relativeTo:|fixedSize:')

if [[ $failures -gt 0 ]]; then
  echo "$failures Grey Ledger design check(s) failed: use EddyPalette tokens, Font.eddy roles and Eddy components."
  exit 1
fi
echo "design checks passed"
