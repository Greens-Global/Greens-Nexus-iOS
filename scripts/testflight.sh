#!/bin/zsh
# Archive Nexus with Neil's team and upload it to TestFlight, signing through
# the App Store Connect API key (no Apple ID sign-in needed).
#
#   scripts/testflight.sh live   -> "Nexus"      com.greensglobal.nexus       (production server)  from branch main
#   scripts/testflight.sh beta   -> "Nexus Beta" com.greensglobal.nexus.beta  (dev server)         from branch beta
#
# Each needs its own app record in App Store Connect. The server is picked
# in the app from the bundle id (NexusiOS/Core/AppEnvironment.swift).
#
# Needs the key file at ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
# (never commit it). Command-line settings below win over Local.xcconfig, so
# your own iPhone setup can stay switched on.
set -euo pipefail

KEY_ID="${ASC_KEY_ID:-258388F2LP}"
ISSUER_ID="${ASC_ISSUER_ID:-5fea565c-029d-42bd-ac9b-3f287f2b5456}"
KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8}"
TEAM_ID="MGJ8LV72F5"
case "${1:-}" in
  live) BUNDLE_ID="com.greensglobal.nexus";      DISPLAY_NAME="Nexus";      APP_ICON="AppIcon";      BRANCH="main" ;;
  beta) BUNDLE_ID="com.greensglobal.nexus.beta"; DISPLAY_NAME="Nexus Beta"; APP_ICON="AppIcon-Beta"; BRANCH="beta" ;;
  *) echo "Usage: scripts/testflight.sh live|beta"; exit 2 ;;
esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Safety checks: what goes to TestFlight must be exactly what is on the
# matching branch on GitHub (live <- main, beta <- beta). Set
# NEXUS_SKIP_BRANCH_CHECK=1 to bypass in an emergency.
if [[ "${NEXUS_SKIP_BRANCH_CHECK:-}" != "1" ]]; then
  CURRENT="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD)"
  if [[ "$CURRENT" != "$BRANCH" ]]; then
    echo "Stopped: '$1' uploads only from the '$BRANCH' branch (you are on '$CURRENT')."
    echo "  git checkout $BRANCH && git pull && git merge <branch> && git push"
    exit 1
  fi
  if [[ -n "$(git -C "$ROOT" status --porcelain)" ]]; then
    echo "Stopped: '$BRANCH' has uncommitted changes. Commit or stash them first:"
    git -C "$ROOT" status --short
    exit 1
  fi
  git -C "$ROOT" fetch --quiet origin "$BRANCH"
  if [[ "$(git -C "$ROOT" rev-parse HEAD)" != "$(git -C "$ROOT" rev-parse "origin/$BRANCH")" ]]; then
    echo "Stopped: local '$BRANCH' differs from GitHub (origin/$BRANCH)."
    echo "  Push your commits (git push) or pull the latest (git pull) first."
    exit 1
  fi
  echo "==> Branch check passed: '$BRANCH' is clean and matches GitHub."
fi
BUILD_DIR="$ROOT/build/testflight-$1"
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
echo "==> Archiving $DISPLAY_NAME ($BUNDLE_ID) build $BUILD_NUMBER"
xcodebuild archive \
  -project "$ROOT/NexusiOS.xcodeproj" -scheme NexusiOS -configuration Release \
  -destination "generic/platform=iOS" \
  -archivePath "$BUILD_DIR/Nexus.xcarchive" \
  DEVELOPMENT_TEAM="$TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  NEXUS_DISPLAY_NAME="$DISPLAY_NAME" NEXUS_APP_ICON="$APP_ICON" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO

echo "==> Signing and uploading to App Store Connect"
xcodebuild -exportArchive \
  -archivePath "$BUILD_DIR/Nexus.xcarchive" \
  -exportOptionsPlist "$ROOT/scripts/ExportOptions.plist" \
  -exportPath "$BUILD_DIR/export" \
  "${AUTH[@]}"

echo "==> Done. Build $BUILD_NUMBER appears in App Store Connect > TestFlight after processing (5-15 min)."
