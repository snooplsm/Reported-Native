#!/bin/bash
# Run in the Mac's logged-in desktop session when SSH cannot access signing keys.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
version="${VERSION:-3.1.10}"
build="${BUILD_NUMBER:-64}"
output="../build/testflight-desktop-$version-$build"
mkdir -p "$output"
echo running > "$output/status"
echo "Archiving Reported $version ($build) for TestFlight."
echo "If macOS asks to access the signing key, approve codesign."
if ! xcodebuild -project ReportediOS.xcodeproj -scheme ReportediOS \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath ../ios-derived-data -clonedSourcePackagesDirPath ../swift-packages \
  -archivePath "../build/Reported-$version-$build.xcarchive" \
  -allowProvisioningUpdates MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" archive > "$output/archive.log" 2>&1; then
  echo archive_failed > "$output/status"
  tail -20 "$output/archive.log"
  exit 1
fi
if ! /usr/bin/python3 scripts/audit_archive_symbols.py "../build/Reported-$version-$build.xcarchive" \
  --search-root ../shared/build --search-root ../swift-packages \
  --search-root ../ios-derived-data/Build/Products --copy > "$output/symbols.json"; then
  echo symbol_audit_failed > "$output/status"
  exit 1
fi
echo exporting > "$output/status"
echo "Archive succeeded. Uploading to App Store Connect / TestFlight."
if ! xcodebuild -exportArchive -archivePath "../build/Reported-$version-$build.xcarchive" \
  -exportPath "$output/export" -exportOptionsPlist scripts/ExportOptions.appstore.plist \
  -allowProvisioningUpdates > "$output/upload.log" 2>&1; then
  echo upload_failed > "$output/status"
  tail -20 "$output/upload.log"
  exit 1
fi
echo uploaded > "$output/status"
echo "Upload completed. App Store Connect may still be processing the build."
