#!/bin/bash
# Exercise the production updater with an isolated fake network and consent UI.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_BUILD="$(mktemp -d "${TMPDIR:-/tmp}/finderium-updater.XXXXXX")"
trap 'rm -rf "$TEST_BUILD"' EXIT
sed '/^import FinderiumCore$/d' "$ROOT/Sources/FinderiumApp/AppUpdater.swift" > "$TEST_BUILD/AppUpdater.swift"
sed '/^import FinderiumCore$/d' "$ROOT/Sources/FinderiumApp/UpdateProgress.swift" > "$TEST_BUILD/UpdateProgress.swift"
python3 - "$ROOT" "$TEST_BUILD" <<'PYTHON'
import sys
from pathlib import Path
root, output = map(Path, sys.argv[1:])
source = (root / 'Sources/FinderiumApp/AppLifecycle.swift').read_text()
role = source[source.index('enum AppProcessRole {'):source.index('enum AppVersion {')]
(output / 'AppProcessRole.swift').write_text('import Foundation\nimport Darwin\n' + role)
version = source[source.index('enum AppVersion {'):]
version = version.replace('static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown" }', 'static let current = "1.34.1"')
(output / 'AppVersion.swift').write_text('import Foundation\n' + version)
PYTHON
xcrun swiftc "$TEST_BUILD/AppVersion.swift" "$TEST_BUILD/AppProcessRole.swift" "$TEST_BUILD/AppUpdater.swift" "$TEST_BUILD/UpdateProgress.swift" \
    "$ROOT/Tests/FinderiumUpdaterTests/UpdateConfirmationTests.swift" -o "$TEST_BUILD/updater-tests"
"$TEST_BUILD/updater-tests"
xcrun swiftc "$TEST_BUILD/AppVersion.swift" "$TEST_BUILD/AppUpdater.swift" "$TEST_BUILD/UpdateProgress.swift" \
    "$ROOT/Tests/FinderiumUpdaterTests/UpdateImageTests.swift" -o "$TEST_BUILD/image-tests"
"$TEST_BUILD/image-tests" "$@"
python3 "$ROOT/Tests/FinderiumUpdaterTests/ReplacementTests.py" "$ROOT/Sources/FinderiumApp/AppUpdater.swift"
xcrun swiftc "$TEST_BUILD/UpdateProgress.swift" \
    "$ROOT/Tests/FinderiumUpdaterTests/UpdateProgressTests.swift" -o "$TEST_BUILD/progress-tests"
"$TEST_BUILD/progress-tests" "$ROOT/icon/icon.png"
