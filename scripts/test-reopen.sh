#!/bin/bash
# Closed-tab regression tests, without injecting into Finder or opening folders.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-reopen.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
xcrun clang -fobjc-arc -fmodules -Wall -Wextra -Wno-unused-parameter \
    -DFINDERIUM_CHROME_TESTING -I"$ROOT/Tweak" \
    "$ROOT/Tests/FinderiumChromeTests/ReopenTabTests.m" \
    "$ROOT/Tweak/FinderiumTweak.m" "$ROOT/Tweak/FinderiumDiskImages.m" "$ROOT/Tweak/FinderiumAlternativeDesign.m" \
    "$ROOT/Tweak/FinderiumCutPaste.m" "$ROOT/Tweak/FinderiumTabStrip.m" \
    "$ROOT/Tweak/FinderiumDualMode.m" "$ROOT/Tweak/FinderiumChrome.m" \
    -framework Cocoa -framework CoreImage -framework ApplicationServices -framework UniformTypeIdentifiers -framework DiskArbitration -framework IOKit \
    -o "$TEST_BUILD/reopen-tests"
"$TEST_BUILD/reopen-tests"
