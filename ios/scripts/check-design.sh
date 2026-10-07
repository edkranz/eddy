#!/usr/bin/env bash
# Grey Ledger lock-in (docs/superpowers/specs/2026-10-06-redesign-design.md §11, phase 8): hue only where it means
# intensity, JetBrains Mono roles instead of system text styles, and no rounded corners. Tokens, type and components
# live in Core/Design and Shared/Design, which are exempt.
# Usage: ios/scripts/check-design.sh   (exits non-zero and lists each offending line)
set -uo pipefail
cd "$(dirname "$0")/.."

paths=(Eddy EddyWidgets Shared)
# grep prints paths relative to ios/ ("Shared/Design/…", "Eddy/Core/Design/…"), so anchor at the start or a slash.
exclude='^([^:]*/)?(Core/Design|Shared/Design)/|^[^:]*BodyMapArtwork\.swift:'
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
  # System text styles and fonts: use Font.eddy / .eddyText.
  '\.font\(\.(largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2)\b'
  '\.font\(\.system\('
  # Icons size through Font.eddyIcon (Shared/Design), not Font.system.
  'Font\.system\('
  'UIFont\.systemFont'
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
)

failures=0
for pattern in "${patterns[@]}"; do
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    # Comments may name the old styles.
    [[ "$hit" =~ ^[^:]+:[0-9]+:[[:space:]]*/// ]] && continue
    [[ "$hit" =~ ^[^:]+:[0-9]+:[[:space:]]*// ]] && continue
    echo "$hit"
    failures=$((failures + 1))
  done < <(grep -rnE --include='*.swift' "$pattern" "${paths[@]}" | grep -vE "$exclude")
done

if [[ $failures -gt 0 ]]; then
  echo "$failures Grey Ledger design check(s) failed: use EddyPalette tokens, Font.eddy roles and Eddy components."
  exit 1
fi
echo "design checks passed"
