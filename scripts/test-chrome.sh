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
    "$ROOT/Tweak/FinderiumTweak.m" "$ROOT/Tweak/FinderiumAlternativeDesign.m" "$ROOT/Tweak/FinderiumCutPaste.m" "$ROOT/Tweak/FinderiumTabStrip.m" \
    "$ROOT/Tweak/FinderiumDualMode.m" \
    "$ROOT/Tweak/FinderiumChrome.m" \
    -framework Cocoa -framework CoreImage -framework ApplicationServices -framework UniformTypeIdentifiers \
    -o "$TEST_BUILD/chrome-tests"
"$TEST_BUILD/chrome-tests" "$OUTPUT"
