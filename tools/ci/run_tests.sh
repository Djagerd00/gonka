#!/usr/bin/env bash
# Runs all headless GDScript tests (GDD §14). Extra args go to the runner, e.g. --only=vehicle
# Usage: GODOT=/path/to/godot tools/ci/run_tests.sh [--only=name]
set -uo pipefail
GODOT="${GODOT:-godot}"
cd "$(dirname "$0")/../.."

if [ ! -f .godot/global_script_class_cache.cfg ]; then
  bash tools/ci/import.sh || exit 1
fi

# --fixed-fps 60: simulated time, so physics tests run faster than real time.
timeout 1200 "$GODOT" --headless --path . --fixed-fps 60 -s res://tests/run_all.gd -- "$@"
code=$?
echo "== tests exit code: $code"
exit $code
