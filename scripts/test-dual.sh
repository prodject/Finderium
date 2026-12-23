#!/bin/bash
# Dual-mode AppKit integration tests, without modifying or injecting into Finder.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-dual.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
xcrun clang -fobjc-arc -fmodules -Wall -Wextra -Wno-unused-parameter \
    -DFINDERIUM_CHROME_TESTING -I"$ROOT/Tweak" \
    "$ROOT/Tests/FinderiumDualTests/DualModeTests.m" \
    "$ROOT/Tweak/FinderiumTweak.m" "$ROOT/Tweak/FinderiumDiskImages.m" "$ROOT/Tweak/FinderiumAlternativeDesign.m" "$ROOT/Tweak/FinderiumCutPaste.m" "$ROOT/Tweak/FinderiumTabStrip.m" \
    "$ROOT/Tweak/FinderiumDualMode.m" "$ROOT/Tweak/FinderiumChrome.m" \
    -framework Cocoa -framework CoreImage -framework ApplicationServices -framework UniformTypeIdentifiers -framework DiskArbitration -framework IOKit \
    -o "$TEST_BUILD/dual-tests"
"$TEST_BUILD/dual-tests"
