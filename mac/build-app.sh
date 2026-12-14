#!/bin/sh
# Builds "MacHands.app" (double-click to run) into mac/dist/.
#
# Version and minimum macOS come from Sources/AndMacApp/Info.plist, the only place they are written.
# ARCHS="arm64 x86_64" builds a universal app (default: this Mac's processor).
# SIGN_IDENTITY picks the signature: default is the first "Developer ID Application" identity in the
# keychain, else an "Apple Development" one, else "-" (ad hoc: runs here, but Gatekeeper warns on other Macs, and
# macOS refuses system notification banners, so the app shows its own window instead).
set -eu
cd "$(dirname "$0")"

plist=Sources/AndMacApp/Info.plist
min=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")
archs=${ARCHS:-$(uname -m)}
identity=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning |
    sed -n 's/.*"\(\(Developer ID Application\|Apple Development\): [^"]*\)".*/\1/p' | sort -r | head -1)}
identity=${identity:--}

app='dist/MacHands.app'
rm -rf "$app" dist/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# One architecture at a time. The newer SwiftPM build system writes every architecture to the same folder,
# so each binary is set aside before the next build overwrites it.
slices=$(mktemp -d)
trap 'rm -rf "$slices"' EXIT
for arch in $archs; do
    triple="$arch-apple-macosx$min"
    swift build -c release --product AndMacApp --triple "$triple"
    swift build -c release --product MacDropShare --triple "$triple"
    bin=$(swift build -c release --triple "$triple" --show-bin-path)
    cp "$bin/AndMacApp" "$slices/$arch"
    cp "$bin/MacDropShare" "$slices/$arch.share"
done
lipo -create $(for arch in $archs; do echo "$slices/$arch"; done) -output "$app/Contents/MacOS/AndMacApp"

# The Share menu entry (macDrop, docs/decisions/009-macdrop.md): an app extension is a bundle in Contents/PlugIns whose
# executable starts at NSExtensionMain (set at link time in Package.swift).
appex="$app/Contents/PlugIns/MacDropShare.appex"
mkdir -p "$appex/Contents/MacOS"
lipo -create $(for arch in $archs; do echo "$slices/$arch.share"; done) -output "$appex/Contents/MacOS/MacDropShare"
cp Sources/MacDropShare/Info.plist "$appex/Contents/Info.plist"

cp "$plist" "$app/Contents/"
# Bricolage Grotesque and Inter (SIL OFL, licences beside them), registered at launch from Contents/Resources/Fonts.
mkdir -p "$app/Contents/Resources/Fonts"
cp Resources/Fonts/*.ttf Resources/Fonts/*.txt "$app/Contents/Resources/Fonts/"
swift make-icon.swift dist/AppIcon.iconset
iconutil -c icns dist/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
rm -rf dist/AppIcon.iconset

# Inside out: the extension (sandboxed, as the system requires) first, then the app that contains it.
if [ "$identity" = - ]; then
    codesign --force --sign - --entitlements MacDropShare.entitlements "$appex"
    codesign --force --sign - "$app"
else
    codesign --force --options runtime --timestamp --sign "$identity" --entitlements MacDropShare.entitlements "$appex"
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
codesign --verify --strict "$app"
echo "Built $PWD/$app ($archs, signed: $identity)"
