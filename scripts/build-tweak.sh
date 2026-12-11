#!/bin/bash
# Builds the injected code: Finderium.bundle and Finderium.osax.
# arm64e is required for Finder injection.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
CC="$(xcrun -find clang)"
SDK="$(xcrun --show-sdk-path)"

rm -rf "$BUILD"
mkdir -p "$BUILD/Finderium.bundle/Contents/MacOS" "$BUILD/Finderium.osax/Contents/MacOS"

FLAGS=(-arch arm64e -isysroot "$SDK" -fobjc-arc -fmodules -O2 -Wall -Wextra
       -Wno-unused-parameter -mmacosx-version-min=26.0 -I"$ROOT/Tweak")

echo "Building Finderium.bundle"
"$CC" "${FLAGS[@]}" -bundle \
    "$ROOT/Tweak/FinderiumTweak.m" \
    "$ROOT/Tweak/FinderiumTabStrip.m" \
    "$ROOT/Tweak/FinderiumChrome.m" \
    "$ROOT/Tweak/FinderiumDualMode.m" \
    -o "$BUILD/Finderium.bundle/Contents/MacOS/Finderium" \
    -framework Cocoa -framework ApplicationServices

echo "Building Finderium.osax"
"$CC" "${FLAGS[@]}" -bundle \
    "$ROOT/Tweak/FinderiumInjector.m" \
    -o "$BUILD/Finderium.osax/Contents/MacOS/FinderiumInjector" \
    -framework Cocoa

cp "$ROOT/Tweak/Info-bundle.plist" "$BUILD/Finderium.bundle/Contents/Info.plist"
cp "$ROOT/Tweak/Info-osax.plist" "$BUILD/Finderium.osax/Contents/Info.plist"

echo "Signing (adhoc, hardened runtime)"
codesign --force --sign - --entitlements "$ROOT/Tweak/Finderium.entitlements" --options runtime \
    "$BUILD/Finderium.bundle"
codesign --force --sign - --entitlements "$ROOT/Tweak/Finderium.entitlements" --options runtime \
    "$BUILD/Finderium.osax"

lipo -info "$BUILD/Finderium.bundle/Contents/MacOS/Finderium"
lipo -info "$BUILD/Finderium.osax/Contents/MacOS/FinderiumInjector"
echo "Built: $BUILD/Finderium.bundle and $BUILD/Finderium.osax"
