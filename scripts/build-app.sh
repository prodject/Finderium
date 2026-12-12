#!/bin/bash
# Builds a self-contained menu bar app with the Finder extension installer.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-tweak.sh"
swift build --package-path "$ROOT" -c release --product Finderium
BIN_DIR="$(swift build --package-path "$ROOT" -c release --show-bin-path)"
APP="$ROOT/build/Finderium.app"
RESOURCES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RESOURCES/scripts" "$RESOURCES/build"
cp "$BIN_DIR/Finderium" "$APP/Contents/MacOS/Finderium"
cp "$ROOT/scripts/install.sh" "$ROOT/scripts/uninstall.sh" "$RESOURCES/scripts/"
cp -R "$ROOT/build/Finderium.bundle" "$ROOT/build/Finderium.osax" "$RESOURCES/build/"
# Build every standard and Retina representation from the supplied artwork.
ICONSET="$ROOT/build/Finderium.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ROOT/icon/icon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    sips -z "$retina_size" "$retina_size" "$ROOT/icon/icon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns "$ICONSET" --output "$RESOURCES/Finderium.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>Finderium</string>
    <key>CFBundleIdentifier</key><string>com.finderium.app</string>
    <key>CFBundleName</key><string>Finderium</string>
    <key>CFBundleDisplayName</key><string>Finderium</string>
    <key>CFBundleIconFile</key><string>Finderium.icns</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.22</string>
    <key>CFBundleVersion</key><string>122</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>Finderium включает расширение Finder и управляет его установкой.</string>
</dict></plist>
PLIST
codesign --force --sign - --options runtime --entitlements "$ROOT/Sources/FinderiumApp/FinderiumApp.entitlements" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built: $APP"
