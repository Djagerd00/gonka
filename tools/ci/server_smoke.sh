#!/usr/bin/env bash
# Starts the dedicated server for ~120 frames and checks that it opened the port.
set -uo pipefail
GODOT="${GODOT:-godot}"
cd "$(dirname "$0")/../.."
out=$(timeout 60 "$GODOT" --headless --path . --max-fps 60 --quit-after 120 res://server/game/server_main.tscn -- --port=7777 2>&1)
echo "$out" | tail -n 30
echo "$out" | grep -q "listening on UDP 7777" || { echo "ERROR: server did not start"; exit 1; }
echo "== server smoke ok"
