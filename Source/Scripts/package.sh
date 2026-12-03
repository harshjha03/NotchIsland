#!/bin/sh
# Build a distributable NotchIsland.dmg (release build).
#
#   Local / unsigned:   ./Scripts/package.sh
#       → ad-hoc signed .dmg in .build/dist/ — runs on THIS Mac; other Macs
#         will show Gatekeeper warnings.
#
#   Signed + notarized: SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
#                       NOTARY_PROFILE=notary ./Scripts/package.sh
#       Prereqs (one-time):
#         1. A paid Apple Developer account with a "Developer ID Application"
#            certificate in your keychain (Xcode → Settings → Accounts).
#         2. Store notarization credentials:
#              xcrun notarytool store-credentials notary \
#                --apple-id you@example.com --team-id TEAMID \
#                --password <app-specific-password>
set -e
cd "$(dirname "$0")/.."

swift build -c release

# Vendored MediaRemote adapter (system-wide now-playing).
ADAPTER=Vendor/mediaremote-adapter
FRAMEWORK="$ADAPTER/build/MediaRemoteAdapter.framework"
# Rebuild when missing or when any adapter source is newer than it.
if [ ! -e "$FRAMEWORK/MediaRemoteAdapter" ] || [ -n "$(find "$ADAPTER/src" "$ADAPTER/include" -newer "$FRAMEWORK/MediaRemoteAdapter" \( -name '*.m' -o -name '*.h' \))" ]; then
  mkdir -p "$FRAMEWORK"
  clang -dynamiclib -fobjc-arc -O2 -arch arm64 \
    -I "$ADAPTER/include" -I "$ADAPTER/src" \
    "$ADAPTER"/src/adapter/*.m "$ADAPTER"/src/private/*.m "$ADAPTER"/src/utility/*.m \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -install_name @rpath/MediaRemoteAdapter.framework/MediaRemoteAdapter \
    -o "$FRAMEWORK/MediaRemoteAdapter"
fi

DIST=.build/dist
APP="$DIST/NotchIsland.app"
rm -rf "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp .build/release/NotchIsland "$APP/Contents/MacOS/NotchIsland"
cp "$ADAPTER/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/"
cp -R "$FRAMEWORK" "$APP/Contents/Resources/"
cp Assets/AppIcon.icns "$APP/Contents/Resources/"

if [ -n "$SIGN_ID" ]; then
  # Hardened runtime is required for notarization. Sign nested code first.
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" \
    "$APP/Contents/Resources/MediaRemoteAdapter.framework/MediaRemoteAdapter"
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else
  # Local dev cert (stable TCC identity across builds), ad-hoc fallback —
  # same helper as run-app.sh so the identities can never drift apart.
  . Scripts/lib-sign.sh  # cwd is Source/ after the cd above
  sign_app "$APP"
fi

# The DMG lands at the repo root (one level above the Source package).
DMG="../NotchIsland.dmg"
# Stage the app next to an /Applications symlink plus background art, build
# a writable image, style its Finder window, then compress. This produces
# the classic installer look: dark background, arrow, two big icons.
DMGROOT="$DIST/dmg-root"
mkdir -p "$DMGROOT/.background"
cp -R "$APP" "$DMGROOT/"
ln -s /Applications "$DMGROOT/Applications"
cp Scripts/dmg-background.png "$DMGROOT/.background/background.png"

RW="$DIST/rw.dmg"
# A still-mounted NotchIsland volume would make ours mount as "NotchIsland 1"
# and the Finder styling below would hit the wrong disk.
for volume in "/Volumes/NotchIsland" "/Volumes/NotchIsland 1"; do
  [ -d "$volume" ] && hdiutil detach "$volume" -force >/dev/null 2>&1 || true
done
hdiutil create -volname NotchIsland -srcfolder "$DMGROOT" -ov -format UDRW "$RW" >/dev/null
hdiutil attach "$RW" -noautoopen >/dev/null
# Styling Finder needs Automation consent for your terminal the first time.
osascript <<'EOF'
tell application "Finder"
    tell disk "NotchIsland"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 200, 860, 628}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 104
        set background picture of opts to file ".background:background.png"
        set position of item "NotchIsland.app" of container window to {165, 200}
        set position of item "Applications" of container window to {495, 200}
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF
sync
hdiutil detach /Volumes/NotchIsland >/dev/null
rm -f "$DMG"
hdiutil convert "$RW" -format UDZO -o "$DMG" >/dev/null
rm -f "$RW"

if [ -n "$NOTARY_PROFILE" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

echo "built $DMG"
