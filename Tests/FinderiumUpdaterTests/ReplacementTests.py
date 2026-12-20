"""Exercise the production replacement script in temporary folders only.

LaunchServices and signature verification are replaced with local adapters;
real DMG and code-signature validation is covered by UpdateImageTests.swift.
"""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import textwrap

source = Path(sys.argv[1]).read_text()
script = textwrap.dedent(source.split('let source = #"""', 1)[1].split('"""#', 1)[0]).lstrip()
start = script.index("launch() {")
end = script.index("trap rollback ERR", start)
script = script[:start] + 'launch() { return "${FINDERIUM_TEST_LAUNCH_EXIT:-0}"; }\n' + script[end:]
script = script.replace('/usr/bin/codesign --verify --deep --strict "$stage"', 'test -f "$stage/valid"')

for case in ["success", "copy-failure", "invalid-signature", "launch-failure", "cancelled"]:
    with tempfile.TemporaryDirectory(prefix="finderium-replacement-test-") as temporary:
        root = Path(temporary)
        work, candidate, installed = [root / name for name in ["work", "candidate.app", "installed.app"]]
        for folder in [work, candidate, installed]:
            folder.mkdir()
        (candidate / "version").write_text("new")
        (installed / "version").write_text("old")
        if case == "copy-failure":
            candidate.rename(root / "unavailable.app")
        if case not in ["copy-failure", "invalid-signature"]:
            (candidate / "valid").touch()
        if case == "cancelled":
            (work / "cancelled").touch()
        executable = root / "replace.sh"
        executable.write_text(script)
        state = root / "progress"
        environment = dict(os.environ, FINDERIUM_TEST_LAUNCH_EXIT="1" if case == "launch-failure" else "0")
        result = subprocess.run(["/bin/bash", str(executable), "2147483647", str(candidate), str(installed),
                                 str(os.getuid()), str(work), str(root / "log"), "0", "0", str(state)],
                                env=environment, timeout=15)
        assert result.returncode == (0 if case == "success" else 1), case
        assert state.read_text() == ("complete" if case == "success" else "cancelled" if case == "cancelled" else "failed"), case
        assert (installed / "version").read_text() == ("new" if case == "success" else "old"), case
        assert not work.exists(), case
        assert not list(root.glob("installed.app.new-*")), case
        assert not list(root.glob("installed.app.previous-*")), case

print("PASS: installation progress, rollback on copy/signature/launch failure, cancellation, temporary-folder cleanup; no system changes")
