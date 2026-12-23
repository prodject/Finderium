#!/bin/bash
# Builds the injected code: Finderium.bundle and Finderium.osax.
# arm64e is required for Finder injection.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$ROOT/scripts/generate-palettes.py"
source "$ROOT/version.env"
BUILD="$ROOT/build"
CC="$(xcrun -find clang)"
SDK="$(xcrun --show-sdk-path)"

rm -rf "$BUILD"
mkdir -p "$BUILD/Finderium.bundle/Contents/MacOS" "$BUILD/Finderium.osax/Contents/MacOS"
mkdir -p "$BUILD/Finderium.bundle/Contents/Resources"
cp -X "$ROOT/icon/icon.png" "$BUILD/Finderium.bundle/Contents/Resources/Finderium.png"

FLAGS=(-arch arm64e -isysroot "$SDK" -fobjc-arc -fmodules -O2 -Wall -Wextra
       "-DFINDERIUM_RELEASE_VERSION=\"$FINDERIUM_VERSION\""
       "-DFINDERIUM_RELEASE_BUILD=\"$FINDERIUM_BUILD\""
       -Wno-unused-parameter -mmacosx-version-min="$FINDERIUM_MIN_MACOS" -I"$ROOT/Tweak")

echo "Building Finderium.bundle"
"$CC" "${FLAGS[@]}" -bundle \
    "$ROOT/Tweak/FinderiumTweak.m" "$ROOT/Tweak/FinderiumDiskImages.m" "$ROOT/Tweak/FinderiumAlternativeDesign.m" \
    "$ROOT/Tweak/FinderiumCutPaste.m" "$ROOT/Tweak/FinderiumTabStrip.m" \
    "$ROOT/Tweak/FinderiumChrome.m" \
    "$ROOT/Tweak/FinderiumDualMode.m" \
    -o "$BUILD/Finderium.bundle/Contents/MacOS/Finderium" \
    -framework Cocoa -framework CoreImage -framework ApplicationServices -framework UniformTypeIdentifiers -framework DiskArbitration -framework IOKit

echo "Building Finderium.osax"
"$CC" "${FLAGS[@]}" -bundle \
    "$ROOT/Tweak/FinderiumInjector.m" \
    -o "$BUILD/Finderium.osax/Contents/MacOS/FinderiumInjector" \
    -framework Cocoa

cp "$ROOT/Tweak/Info-bundle.plist" "$BUILD/Finderium.bundle/Contents/Info.plist"
cp "$ROOT/Tweak/Info-osax.plist" "$BUILD/Finderium.osax/Contents/Info.plist"

# Stamp the exact same release identity into both Finder components.
for component in Finderium.bundle Finderium.osax; do
    plist="$BUILD/$component/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $FINDERIUM_VERSION" "$plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $FINDERIUM_BUILD" "$plist"
    /usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $FINDERIUM_MIN_MACOS" "$plist"
done

# OSAX resolves a C export by this name, not a method on NSPrincipalClass.
HANDLER="$(/usr/libexec/PlistBuddy -c 'Print :OSAXHandlers:Events:FINIinit:Handler' "$BUILD/Finderium.osax/Contents/Info.plist")"
if ! xcrun nm -gU "$BUILD/Finderium.osax/Contents/MacOS/FinderiumInjector" \
    | awk -v symbol="_$HANDLER" '$NF == symbol { found = 1 } END { exit !found }'; then
    echo "ERROR: OSAX handler $HANDLER is not exported" >&2
    exit 1
fi

echo "Signing (adhoc, hardened runtime)"
codesign --force --sign - --entitlements "$ROOT/Tweak/Finderium.entitlements" --options runtime \
    "$BUILD/Finderium.bundle"
codesign --force --sign - --entitlements "$ROOT/Tweak/Finderium.entitlements" --options runtime \
    "$BUILD/Finderium.osax"

lipo -info "$BUILD/Finderium.bundle/Contents/MacOS/Finderium"
lipo -info "$BUILD/Finderium.osax/Contents/MacOS/FinderiumInjector"
echo "Built: $BUILD/Finderium.bundle and $BUILD/Finderium.osax"
