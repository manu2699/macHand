#!/bin/sh
# Builds a universal release of MacHands.app and wraps it in mac/dist/MacHands.dmg with an Applications shortcut.
# The file name carries no version, so releases/latest/download/MacHands.dmg always works.
#
# Signing: see build-app.sh. With a Developer ID identity the .dmg is also notarized and stapled, if
# credentials are available without typing anything:
#   NOTARY_PROFILE (default "macHand-notary"), made once with
#       xcrun notarytool store-credentials macHand-notary --apple-id <id> --team-id <team>
#   or NOTARY_APPLE_ID, NOTARY_TEAM_ID and NOTARY_PASSWORD (app-specific password), for CI.
set -eu
cd "$(dirname "$0")/.."

ARCHS=${ARCHS:-"arm64 x86_64"} ./build-app.sh

app=dist/MacHands.app
dmg=dist/MacHands.dmg
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/MacHands.app"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -quiet -volname MacHands -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg"

authority=$(codesign -dv --verbose=2 "$app" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)/\1/p')
if [ -z "$authority" ]; then
    echo "NOT signed with a Developer ID and NOT notarized: other Macs will need 'Open Anyway'."
else
    codesign --force --timestamp --sign "$authority" "$dmg"
    profile=${NOTARY_PROFILE:-macHand-notary}
    if [ -n "${NOTARY_APPLE_ID:-}" ]; then
        set -- --apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD"
    elif xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
        set -- --keychain-profile "$profile"
    else
        set --
    fi
    if [ $# -gt 0 ]; then
        xcrun notarytool submit "$dmg" "$@" --wait
        xcrun stapler staple "$dmg"   # fails unless Apple accepted it
        echo "Signed and notarized."
    else
        echo "Signed with $authority, NOT notarized: no notarytool credentials."
    fi
fi
echo "Built $PWD/$dmg (version $version)"
