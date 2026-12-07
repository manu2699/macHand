#!/bin/sh
# Builds "Phone Files.app" (double-click to run) into mac/dist/. Signed ad hoc: for this Mac, not for distribution.
set -e
cd "$(dirname "$0")"
swift build -c release --product AndMacApp
app='dist/Phone Files.app'
rm -rf "$app" dist/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/AndMacApp "$app/Contents/MacOS/"
cp Sources/AndMacApp/Info.plist "$app/Contents/"
swift make-icon.swift dist/AppIcon.iconset
iconutil -c icns dist/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
rm -rf dist/AppIcon.iconset
codesign --force --sign - "$app"
echo "Built $PWD/$app"
