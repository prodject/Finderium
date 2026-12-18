#!/bin/bash
# Service lifecycle tests with in-memory preferences and a fake Finder adapter.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-service.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
# Only substitute the external adapters; the controller implementation is unchanged.
sed '/^import FinderiumCore$/d' "$ROOT/Sources/FinderiumApp/ServiceController.swift" > "$TEST_BUILD/ServiceController.swift"
xcrun swiftc "$TEST_BUILD/ServiceController.swift" \
    "$ROOT/Tests/FinderiumServiceTests/ServiceLifecycleTests.swift" -o "$TEST_BUILD/service-tests"
"$TEST_BUILD/service-tests"
