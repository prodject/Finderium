#!/bin/bash
# Read-only disk-image classification and native window size regression tests.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-images.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
xcrun clang -fobjc-arc -fmodules -Wall -Wextra -Wno-unused-parameter \
    -DFINDERIUM_CHROME_TESTING -I"$ROOT/Tweak" \
    "$ROOT/Tests/FinderiumChromeTests/DiskImageTests.m" "$ROOT/Tweak/FinderiumDiskImages.m" \
    -framework Cocoa -framework DiskArbitration -framework IOKit -o "$TEST_BUILD/disk-image-tests"
"$TEST_BUILD/disk-image-tests" "$@"
