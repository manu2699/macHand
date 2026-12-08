#!/bin/sh
# Builds "macHand.app" (double-click to run) into mac/dist/.
#
# Version and minimum macOS come from Sources/AndMacApp/Info.plist, the only place they are written.
# ARCHS="arm64 x86_64" builds a universal app (default: this Mac's processor).
# SIGN_IDENTITY picks the signature: default is the first "Developer ID Application" identity in the
# keychain, else "-" (ad hoc: runs here, but Gatekeeper warns on other Macs).
set -eu
cd "$(dirname "$0")"

plist=Sources/AndMacApp/Info.plist
min=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")
archs=${ARCHS:-$(uname -m)}
identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning |
    sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}
identity=${identity:--}

app='dist/macHand.app'
rm -rf "$app" dist/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# One architecture at a time. The newer SwiftPM build system writes every architecture to the same folder,
# so each binary is set aside before the next build overwrites it.
slices=$(mktemp -d)
trap 'rm -rf "$slices"' EXIT
for arch in $archs; do
    triple="$arch-apple-macosx$min"
    swift build -c release --product AndMacApp --triple "$triple"
    cp "$(swift build -c release --triple "$triple" --show-bin-path)/AndMacApp" "$slices/$arch"
done
lipo -create "$slices"/* -output "$app/Contents/MacOS/AndMacApp"

cp "$plist" "$app/Contents/"
swift make-icon.swift dist/AppIcon.iconset
iconutil -c icns dist/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
rm -rf dist/AppIcon.iconset

if [ "$identity" = - ]; then
    codesign --force --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict "$app"
echo "Built $PWD/$app ($archs, signed: $identity)"
