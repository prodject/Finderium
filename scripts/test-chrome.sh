#!/bin/bash
# Real AppKit window tests. No Finder injection or administrator privileges.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-chrome.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
OUTPUT="${1:-$ROOT/build/chrome-tests}"
xcrun clang -fobjc-arc -fmodules -Wall -Wextra -Wno-unused-parameter \
    -DFINDERIUM_CHROME_TESTING -I"$ROOT/Tweak" \
    "$ROOT/Tests/FinderiumChromeTests/WindowChromeTests.m" \
    "$ROOT/Tweak/FinderiumTweak.m" "$ROOT/Tweak/FinderiumDiskImages.m" "$ROOT/Tweak/FinderiumAlternativeDesign.m" "$ROOT/Tweak/FinderiumCutPaste.m" "$ROOT/Tweak/FinderiumTabStrip.m" \
    "$ROOT/Tweak/FinderiumDualMode.m" \
    "$ROOT/Tweak/FinderiumChrome.m" \
    -framework Cocoa -framework CoreImage -framework ApplicationServices -framework UniformTypeIdentifiers -framework DiskArbitration -framework IOKit \
    -o "$TEST_BUILD/chrome-tests"
if [[ "${FINDERIUM_TEST_ADDRESS_ONLY:-0}" == "1" ]]; then
    "$TEST_BUILD/chrome-tests" --address-only
elif [[ "${FINDERIUM_TEST_IDLE_ONLY:-0}" == "1" ]]; then
    "$TEST_BUILD/chrome-tests" --idle-only
elif [[ "${FINDERIUM_TEST_SIDEBAR_HEADER_ONLY:-0}" == "1" ]]; then
    "$TEST_BUILD/chrome-tests" --sidebar-header-only "$OUTPUT"
elif [[ "${FINDERIUM_TEST_STOCK_LAYOUT_ONLY:-0}" == "1" ]]; then
    "$TEST_BUILD/chrome-tests" --stock-layout-only "$OUTPUT"
elif [[ "${FINDERIUM_TEST_CHROMIUM_ONLY:-0}" == "1" ]]; then
    "$TEST_BUILD/chrome-tests" --chromium-only
elif [[ "${FINDERIUM_TEST_FROSTED_LAVENDER_ONLY:-0}" == "1" ]]; then
    "$TEST_BUILD/chrome-tests" --palette-only
elif [[ "${FINDERIUM_TEST_TOOLBAR_ICONS_ONLY:-0}" == "1" ]]; then
    "$TEST_BUILD/chrome-tests" --toolbar-icons-only
else
    "$TEST_BUILD/chrome-tests" "$OUTPUT"
fi
