#!/usr/bin/env bash
# Builds Eddy and uploads it to TestFlight from this Mac, without Xcode Cloud.
# The internal group "Me" has access to all builds, so the build reaches the TestFlight app once processing finishes.
#
# Usage: ios/scripts/release-testflight.sh
# Needs: Xcode, xcodegen, pnpm, and an authenticated asc (`asc auth status`).
set -euo pipefail
cd "$(dirname "$0")/.."

APP_ID=6819150910
GROUP_ID=42215dab-847a-407d-8647-115312a72621
OUT=build/release
rm -rf "$OUT" && mkdir -p "$OUT"

build_number=$(asc builds next-build-number --app "$APP_ID" --platform IOS --output json \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["nextBuildNumber"])')
echo "Build number: $build_number"

# CHANGELOG.md drives the version: [Unreleased] becomes the next version (BUMP=auto by default: patch for fixes only,
# minor otherwise; or major, minor, patch), and Resources/changelog.json and Config/Version.xcconfig are rebuilt from it.
# Commit all three afterwards. On main, .github/workflows/release.yml does this for you and Xcode Cloud builds it.
version=$(pnpm --silent -C ../data changelog release "${BUMP:-auto}")
echo "Version: $version"

xcodegen generate --spec project.yml

# A command-line build setting overrides Local.xcconfig, so the next App Store Connect build number always wins.
xcodebuild archive \
  -project Eddy.xcodeproj -scheme Eddy -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$OUT/Eddy.xcarchive" \
  -allowProvisioningUpdates \
  EDDY_BUILD_NUMBER="$build_number" MARKETING_VERSION="$version" EDDY_FREE_SIGNING=NO \
  -quiet

asc xcode export \
  --archive-path "$OUT/Eddy.xcarchive" \
  --ipa-path "$OUT/Eddy.ipa" \
  --xcodebuild-flag=-allowProvisioningUpdates \
  --output json >/dev/null

asc publish testflight --app "$APP_ID" --ipa "$OUT/Eddy.ipa" --group "$GROUP_ID" --wait
echo "Build $build_number is on TestFlight."
