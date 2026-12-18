#!/bin/bash
# Removes Finderium and restarts Finder. Run with sudo.
set -euo pipefail
TWEAK_DIR="/Library/Application Support/Finderium"
OSAX_DIR="/Library/ScriptingAdditions/Finderium.osax"

[[ "$(id -u)" -eq 0 ]] || { echo "run with sudo: sudo '$0'" >&2; exit 1; }

killall Finder 2>/dev/null || true
sleep 1
rm -rf "$OSAX_DIR" "$TWEAK_DIR" /tmp/finderium.status
open -a Finder
echo "Finderium removed. Finder is back to stock behavior."
