#!/bin/bash
# Installs Finderium into Finder. Run with sudo.
# Requires disabled SIP and boot-arg -arm64e_preview_abi, like TotalFinder.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
TWEAK_DIR="/Library/Application Support/Finderium"
OSAX_DIR="/Library/ScriptingAdditions"

fail() { echo "ERROR: $*" >&2; exit 1; }

[[ "$(id -u)" -eq 0 ]] || fail "run with sudo: sudo '$0'"
[[ -d "$BUILD/Finderium.bundle" && -d "$BUILD/Finderium.osax" ]] \
    || fail "build first: scripts/build-tweak.sh"

if ! csrutil status | grep -q disabled; then
    echo "WARNING: SIP is enabled. Finder will ignore the injected bundle."
fi

echo "Stopping Finder"
killall Finder 2>/dev/null || true
sleep 1

mkdir -p "$TWEAK_DIR" "$OSAX_DIR"
rm -rf "$TWEAK_DIR/Finderium.bundle" "$OSAX_DIR/Finderium.osax"
cp -R "$BUILD/Finderium.bundle" "$TWEAK_DIR/"
cp -R "$BUILD/Finderium.osax" "$OSAX_DIR/"
chown -R root:wheel "$TWEAK_DIR/Finderium.bundle" "$OSAX_DIR/Finderium.osax"
chmod -R 755 "$TWEAK_DIR/Finderium.bundle" "$OSAX_DIR/Finderium.osax"
codesign --verify --deep --strict "$TWEAK_DIR/Finderium.bundle" \
    || fail "bundle signature invalid"
codesign --verify --deep --strict "$OSAX_DIR/Finderium.osax" \
    || fail "osax signature invalid"

rm -f /tmp/finderium.status
echo "Starting Finder"
open -a Finder
echo "Installed. Finderium loads on the first Apple event to Finder."
echo "Logs: log stream --predicate 'process == \"Finder\"' --level debug"
echo "Status file: /tmp/finderium.status"
