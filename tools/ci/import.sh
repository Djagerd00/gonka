#!/usr/bin/env bash
# Imports the project headless so .godot/ (global class cache, imported assets) exists.
# Usage: GODOT=/path/to/godot tools/ci/import.sh
set -uo pipefail
GODOT="${GODOT:-godot}"
cd "$(dirname "$0")/../.."

echo "== import with --import"
timeout 600 "$GODOT" --headless --path . --import 2>&1 | tail -n 80 || true

if [ ! -f .godot/global_script_class_cache.cfg ]; then
  echo "== --import produced no class cache, retrying with --editor --quit"
  timeout 600 "$GODOT" --headless --path . --editor --quit 2>&1 | tail -n 80 || true
fi

if [ ! -f .godot/global_script_class_cache.cfg ]; then
  echo "ERROR: import failed (no .godot/global_script_class_cache.cfg)"
  exit 1
fi
echo "== import ok"
