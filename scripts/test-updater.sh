#!/bin/bash
# Exercise the production updater with an isolated fake network and consent UI.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-updater.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
sed '/^import FinderiumCore$/d' "$ROOT/Sources/FinderiumApp/AppUpdater.swift" > "$TEST_BUILD/AppUpdater.swift"
xcrun swiftc "$TEST_BUILD/AppUpdater.swift" \
    "$ROOT/Tests/FinderiumUpdaterTests/UpdateConfirmationTests.swift" -o "$TEST_BUILD/updater-tests"
"$TEST_BUILD/updater-tests"
