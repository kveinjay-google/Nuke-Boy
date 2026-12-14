#!/bin/bash
# Local developer signing only. No archive export or upload.
set -euo pipefail
cd "$(dirname "$0")/.."
usage() {
  echo 'Usage: bash Validation71/local-device.sh check|build|install|launch'
  echo 'build: TEAM QA_ID DERIVED [DEVICE_ID]; install: QA_ID DERIVED DEVICE_ID; launch: QA_ID DEVICE_ID'
}
mode=${1:-help}
case "$mode" in
  help|-h|--help) usage; exit 0 ;;
  check|build|install|launch) ;;
  *) usage >&2; exit 2 ;;
esac
if [[ "$mode" == check || "$mode" == build ]]; then
  python3 Validation71/complete.py
  test -s Arcade/iphoneos.a || { echo "Build FBNeo first" >&2; exit 1; }
  python3 Arcade/pack-source.py Arcade NukeBoyRelease/FJTX4Launcher/Web/legal/FBNeo-source.zip
  if [[ "$mode" == check ]]; then exit 0; fi
fi
: "${QA_ID:?Set a unique bundle identifier}"
if [[ "$QA_ID" == com.nukehour.nukeboy || ! "$QA_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]]; then
  echo 'Use your own valid bundle identifier.' >&2; exit 2
fi
if [[ "$mode" == launch ]]; then
  exec xcrun devicectl device process launch --device "${DEVICE_ID:?Set DEVICE_ID}" "$QA_ID"
fi
: "${DERIVED:?Set a private, absolute build directory}"
[[ "$DERIVED" == /* && "$DERIVED" != / ]] || { echo 'DERIVED must be an absolute build directory' >&2; exit 2; }
app="$DERIVED/Build/Products/Release-iphoneos/FJTX4Launcher.app"
if [[ "$mode" == build ]]; then
  : "${TEAM:?Set your Apple development team ID}"
  dest=generic/platform=iOS
  if [[ -n "${DEVICE_ID:-}" ]]; then dest="platform=iOS,id=$DEVICE_ID"; fi
  xcodebuild -project NukeBoyRelease/FJTX4Launcher.xcodeproj -scheme FJTX4Launcher -configuration Release -destination "$dest" -derivedDataPath "$DERIVED" -xcconfig Arcade/Private.xcconfig -jobs 2 DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="$QA_ID" -allowProvisioningUpdates build
fi
codesign --verify --deep --strict "$app"
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" == "$QA_ID" ]] || { echo 'Bundle ID mismatch' >&2; exit 1; }
python3 Validation71/audit.py "$app"
if [[ "$mode" == install ]]; then
  exec xcrun devicectl device install app --device "${DEVICE_ID:?Set DEVICE_ID}" "$app"
fi
echo "Verified $app"
