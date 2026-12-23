#!/bin/bash
# Builds Abraclaudabra and packages it as a disk image in dist/.
#
#   ./build.sh                       for yourself and people who trust you (macOS warns on first open)
#   SIGN_ID="Developer ID Application: Name (TEAMID)" NOTARY=profile ./build.sh
#                                    for everyone (signed and checked by Apple, no warning)
#
# NOTARY is a profile saved once with: xcrun notarytool store-credentials
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(plutil -extract CFBundleShortVersionString raw resources/Info.plist)
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT      # built outside Documents, whose file tags break signing
APP="$WORK/dmg/Abraclaudabra.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist

xcrun swiftc -O -D TOOLS main.swift Settings.swift Phrase.swift MenuHat.swift -o "$WORK/tools" 2> "$WORK/tools.log" || { grep error: "$WORK/tools.log"; exit 1; } &
for arch in arm64 x86_64; do
  xcrun swiftc -O -target $arch-apple-macosx14.0 main.swift Settings.swift Phrase.swift MenuHat.swift -o "$WORK/$arch" 2> "$WORK/$arch.log" || { grep error: "$WORK/$arch.log"; exit 1; } &
done
wait %1; wait %2; wait %3
"$WORK/tools" --selftest
lipo -create "$WORK/arm64" "$WORK/x86_64" -output "$APP/Contents/MacOS/abraclaudabra"

xcrun swiftc icon.swift -o "$WORK/icon" 2>/dev/null
"$WORK/icon" "$WORK"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp resources/Info.plist "$APP/Contents/"
cp "resources/Start Duet Call.shortcut" resources/Magic.wav "$APP/Contents/Resources/"
xattr -cr "$APP"

if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --options runtime --timestamp --entitlements resources/entitlements.plist --sign "$SIGN_ID" "$APP"
else
  codesign --force --options runtime --entitlements resources/entitlements.plist --sign - "$APP"
fi
codesign --verify --strict "$APP"
# "runtime" stops other programs from loading code into an app that may use the mic
FLAGS=$(codesign -dv "$APP" 2>&1); [[ "$FLAGS" == *runtime* ]] || { echo "error: not protected: $FLAGS"; exit 1; }

ln -s /Applications "$WORK/dmg/Applications"
[ -n "${SIGN_ID:-}" ] || cp "resources/Read Me First.txt" "$WORK/dmg/"
DMG="dist/Abraclaudabra $VERSION.dmg"
hdiutil create -quiet -ov -volname "Abraclaudabra" -srcfolder "$WORK/dmg" -format UDZO "$DMG"
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
  if [ -n "${NOTARY:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY" --wait
    xcrun stapler staple "$DMG"
  fi
fi
echo "Built: $PWD/$DMG"
