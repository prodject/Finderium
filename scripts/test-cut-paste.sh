#!/bin/bash
# Native menu dispatch and clipboard regression tests, no Finder injection.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-cut.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
xcrun clang -fobjc-arc -fmodules -Wall -Wextra -Wno-unused-parameter \
    -DFINDERIUM_CHROME_TESTING -I"$ROOT/Tweak" \
    "$ROOT/Tests/FinderiumCutPasteTests/CutPasteTests.m" \
    "$ROOT/Tweak/FinderiumTweak.m" "$ROOT/Tweak/FinderiumDiskImages.m" "$ROOT/Tweak/FinderiumAlternativeDesign.m" "$ROOT/Tweak/FinderiumCutPaste.m" \
    "$ROOT/Tweak/FinderiumTabStrip.m" "$ROOT/Tweak/FinderiumChrome.m" "$ROOT/Tweak/FinderiumDualMode.m" \
    -framework Cocoa -framework CoreImage -framework ApplicationServices -framework UniformTypeIdentifiers -framework DiskArbitration -framework IOKit \
    -o "$TEST_BUILD/cut-tests"
"$TEST_BUILD/cut-tests"
