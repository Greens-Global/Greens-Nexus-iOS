#!/bin/zsh
# Archive Nexus with Neil's team and upload it to TestFlight, signing through
# the App Store Connect API key (no Apple ID sign-in needed).
#
#   scripts/testflight.sh
#
# Needs the key file at ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
# (never commit it). Command-line settings below win over Local.xcconfig, so
# your own iPhone setup can stay switched on.
set -euo pipefail

KEY_ID="${ASC_KEY_ID:-258388F2LP}"
ISSUER_ID="${ASC_ISSUER_ID:-5fea565c-029d-42bd-ac9b-3f287f2b5456}"
KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8}"
TEAM_ID="MGJ8LV72F5"
BUNDLE_ID="com.greensglobal.nexus"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build/testflight"
# A new, always-increasing build number for every upload (TestFlight requires it).
BUILD_NUMBER="$(date -u +%Y%m%d%H%M)"

[[ -f "$KEY_PATH" ]] || { echo "Missing API key: $KEY_PATH"; exit 1; }
AUTH=(-allowProvisioningUpdates
      -authenticationKeyPath "$KEY_PATH"
      -authenticationKeyID "$KEY_ID"
      -authenticationKeyIssuerID "$ISSUER_ID")

rm -rf "$BUILD_DIR"
# Archived unsigned: a signed archive needs a development profile, which
# Apple only issues once a device is registered. The export below signs it
# with the Apple Distribution certificate and an App Store profile instead.
echo "==> Archiving build $BUILD_NUMBER"
xcodebuild archive \
  -project "$ROOT/NexusiOS.xcodeproj" -scheme NexusiOS -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$BUILD_DIR/Nexus.xcarchive" \
  DEVELOPMENT_TEAM="$TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO

echo "==> Signing and uploading to App Store Connect"
xcodebuild -exportArchive \
  -archivePath "$BUILD_DIR/Nexus.xcarchive" \
  -exportOptionsPlist "$ROOT/scripts/ExportOptions.plist" \
  -exportPath "$BUILD_DIR/export" \
  "${AUTH[@]}"

echo "==> Done. Build $BUILD_NUMBER appears in App Store Connect > TestFlight after processing (5-15 min)."
