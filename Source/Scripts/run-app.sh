#!/bin/sh
# Build and run NotchIsland as a minimal .app bundle. Running as a bundle
# (instead of a bare binary from a terminal) gives the app its own TCC
# identity, so permission prompts say "NotchIsland" and stick to it —
# not to Terminal/VS Code.
set -e
cd "$(dirname "$0")/.."

swift build

# Build the vendored MediaRemote adapter framework once (system-wide
# now-playing; see Vendor/mediaremote-adapter/README.md).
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

APP=.build/NotchIsland.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp .build/debug/NotchIsland "$APP/Contents/MacOS/NotchIsland"
cp "$ADAPTER/bin/mediaremote-adapter.pl" "$APP/Contents/Resources/"
cp -R "$FRAMEWORK" "$APP/Contents/Resources/"
cp Assets/AppIcon.icns "$APP/Contents/Resources/"
# Stable signing identity (shared with package.sh): ad-hoc signatures change
# per build, invalidating TCC grants on every rebuild.
. Scripts/lib-sign.sh  # cwd is Source/ after the cd above
sign_app "$APP"

pkill -x NotchIsland 2>/dev/null || true
open "$APP"
echo "launched $APP"
