#!/usr/bin/env bash
# Regenerates the Xcode project and runs tests on the iPhone 17 Pro simulator.
# Usage: ios/scripts/test.sh [TestIdentifier ...]
#   ios/scripts/test.sh                          all unit and UI tests
#   ios/scripts/test.sh EddyTests/UUIDv7Tests    one Swift Testing suite
#   ios/scripts/test.sh EddyTests                all unit tests
# The full log is written to $TMPDIR/eddy-test.log.
set -uo pipefail
cd "$(dirname "$0")/.."
# Grey Ledger lock-in: no hard-coded hues, system text styles or rounded corners outside Core/Design.
bash scripts/check-design.sh || exit 1
xcodegen generate --spec project.yml --quiet || exit 1
args=()
for t in "$@"; do args+=("-only-testing:$t"); done
log="${TMPDIR:-/tmp}/eddy-test.log"
xcodebuild test -project Eddy.xcodeproj -scheme Eddy \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.2' \
  ${args[@]+"${args[@]}"} >"$log" 2>&1
status=$?
grep -E '✘|✔ Test run with|error:|Test Case .*(passed|failed)|\*\* TEST' "$log" | grep -v 'CoreData:' | sort -u
exit $status
