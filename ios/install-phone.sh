#!/bin/sh
# Build one app and put it on the phone: `sh ios/install-phone.sh [ClawdHarness|ClawdDictate]`.
# Signs with the App Store Connect API key (ASC_KEY_ID + ASC_ISSUER_ID in
# ~/.config/clawd-dictate/env, the .p8 in ~/.appstoreconnect/private_keys), so
# Xcode never has to be signed in. The phone must be unlocked, on USB or this Wi-Fi.
set -e
cd "$(dirname "$0")"
APP="${1:-ClawdHarness}"
PHONE="${PHONE:-00008150-001205C63A04401C}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
val() { sed -n "s/^$1=//p" "$HOME/.config/clawd-dictate/env"; }
ID=$(val ASC_KEY_ID); ISSUER=$(val ASC_ISSUER_ID)
sh gen-secrets.sh
xcodegen generate -q
LOG=$(mktemp)
if ! xcodebuild -project ClawdDictate.xcodeproj -scheme "$APP" -derivedDataPath build \
    -destination "id=$PHONE" -allowProvisioningUpdates \
    -authenticationKeyPath "$HOME/.appstoreconnect/private_keys/AuthKey_$ID.p8" \
    -authenticationKeyID "$ID" -authenticationKeyIssuerID "$ISSUER" build > "$LOG" 2>&1; then
  grep -E 'error:' "$LOG" | sort -u | cut -c1-400; echo "log: $LOG"; exit 1
fi
echo built
xcrun devicectl device install app --device "$PHONE" "build/Build/Products/Debug-iphoneos/$APP.app"
