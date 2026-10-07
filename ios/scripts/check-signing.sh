#!/usr/bin/env bash
# Checks the signing configuration (bundle IDs, entitlements, Swift conditions) of a device build, in the default
# mode and in free (Personal Team) mode, whatever ios/Config/Local.xcconfig sets.
# Usage: ios/scripts/check-signing.sh
# Exits non-zero and lists each mismatch. Changes nothing except regenerating Eddy.xcodeproj.
set -uo pipefail
cd "$(dirname "$0")/.."
xcodegen generate --spec project.yml --quiet || exit 1

failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }

# setting <target> <name> [extra xcodebuild args...]
setting() {
  local target=$1 name=$2
  shift 2
  xcodebuild -project Eddy.xcodeproj -target "$target" -configuration Debug -sdk iphoneos -showBuildSettings "$@" 2>/dev/null |
    awk -v k="$name" '$1 == k && $2 == "=" { sub(/^[^=]*= ?/, ""); print; exit }'
}

# has_key <entitlements file> <key>
has_key() { [[ -n "$1" && -f "$1" ]] && /usr/libexec/PlistBuddy -c "Print :$2" "$1" >/dev/null 2>&1; }

expect_eq() { [[ "$2" == "$3" ]] || fail "$1: expected '$3', got '$2'"; }
expect_key() { has_key "$2" "$3" || fail "$1: $2 lacks $3"; }
expect_no_key() { has_key "$2" "$3" && fail "$1: $2 must not contain $3"; }

echo "== default signing"
mode=(EDDY_FREE_SIGNING=NO)
app_ent=$(setting Eddy CODE_SIGN_ENTITLEMENTS "${mode[@]}")
widget_ent=$(setting EddyWidgets CODE_SIGN_ENTITLEMENTS "${mode[@]}")
expect_eq "app bundle ID" "$(setting Eddy PRODUCT_BUNDLE_IDENTIFIER "${mode[@]}")" "au.eddy.app"
expect_eq "widget bundle ID" "$(setting EddyWidgets PRODUCT_BUNDLE_IDENTIFIER "${mode[@]}")" "au.eddy.app.widgets"
[[ " $(setting Eddy SWIFT_ACTIVE_COMPILATION_CONDITIONS "${mode[@]}") " == *" FREE_SIGNING "* ]] &&
  fail "default build must not define FREE_SIGNING"
expect_key "app" "$app_ent" com.apple.developer.applesignin
expect_key "app" "$app_ent" com.apple.security.application-groups
expect_key "app" "$app_ent" com.apple.developer.healthkit
expect_key "app" "$app_ent" com.apple.developer.healthkit.background-delivery
# Health Records (clinical data) is unused, and Personal Teams reject it.
expect_no_key "app" "$app_ent" com.apple.developer.healthkit.access
# Notifications §10.1: the rest-over alert can break through Focus.
expect_key "app" "$app_ent" com.apple.developer.usernotifications.time-sensitive
expect_key "widget" "$widget_ent" com.apple.security.application-groups

echo "== free signing (EDDY_FREE_SIGNING = YES)"
mode=(EDDY_FREE_SIGNING=YES)
app_ent=$(setting Eddy CODE_SIGN_ENTITLEMENTS "${mode[@]}")
widget_ent=$(setting EddyWidgets CODE_SIGN_ENTITLEMENTS "${mode[@]}")
expect_eq "app bundle ID" "$(setting Eddy PRODUCT_BUNDLE_IDENTIFIER "${mode[@]}")" "au.eddy.app.dev"
expect_eq "widget bundle ID" "$(setting EddyWidgets PRODUCT_BUNDLE_IDENTIFIER "${mode[@]}")" "au.eddy.app.dev.widgets"
conditions=$(setting Eddy SWIFT_ACTIVE_COMPILATION_CONDITIONS "${mode[@]}")
[[ " $conditions " == *" FREE_SIGNING "* ]] || fail "free build must define FREE_SIGNING (got '$conditions')"
[[ " $conditions " == *" DEBUG "* ]] || fail "free Debug build must keep DEBUG (got '$conditions')"
[[ -n "$app_ent" && -f "$app_ent" ]] || fail "free app entitlements file missing ('$app_ent')"
expect_key "app" "$app_ent" com.apple.developer.healthkit
# Time Sensitive is left out until a Personal Team is confirmed to sign it; the app then falls back to .active.
for key in com.apple.developer.applesignin com.apple.security.application-groups \
  com.apple.developer.healthkit.access com.apple.developer.healthkit.background-delivery \
  com.apple.developer.usernotifications.time-sensitive; do
  expect_no_key "app" "$app_ent" "$key"
done
expect_no_key "widget" "$widget_ent" com.apple.security.application-groups

if [[ $failures -gt 0 ]]; then
  echo "$failures signing check(s) failed"
  exit 1
fi
echo "signing checks passed"
