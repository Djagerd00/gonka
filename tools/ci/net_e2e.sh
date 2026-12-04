#!/usr/bin/env bash
# End-to-end: lobby (uvicorn) + dedicated game server + tests/e2e/lobby_e2e.gd.
# Phase 1 plays (rooms, ENet, the rally with rewards); then both services are
# restarted on the same database and phase 2 checks the saved progress (M3).
# Needs: GODOT, python with server/lobby/requirements.txt installed, imported project.
set -uo pipefail
GODOT="${GODOT:-godot}"
cd "$(dirname "$0")/../.."
SECRET=e2e-secret
rm -f /tmp/rb_e2e.sqlite3* /tmp/rb_e2e_expected.json

start_services() {
  (cd server/lobby && RB_DB_PATH=/tmp/rb_e2e.sqlite3 RB_SERVER_SECRET=$SECRET RB_GAME_HOST=127.0.0.1 RB_GAME_PORT=7777 \
    exec python -m uvicorn main:app --host 127.0.0.1 --port 8080 >> /tmp/rb_lobby.log 2>&1) &
  LOBBY_PID=$!
  for i in $(seq 1 30); do curl -sf http://127.0.0.1:8080/v1/health > /dev/null && break; sleep 0.5; done
  curl -sf http://127.0.0.1:8080/v1/health || { echo "lobby did not start"; cat /tmp/rb_lobby.log; exit 1; }
  echo
  : > /tmp/rb_server.log.cur
  RB_LOBBY_URL=http://127.0.0.1:8080 RB_SERVER_SECRET=$SECRET RB_PUBLIC_HOST=127.0.0.1 \
    "$GODOT" --headless --max-fps 60 --path . res://server/game/server_main.tscn > /tmp/rb_server.log.cur 2>&1 &
  SERVER_PID=$!
  for i in $(seq 1 30); do grep -q "listening on UDP 7777" /tmp/rb_server.log.cur && break; sleep 0.5; done
}

stop_services() {
  cat /tmp/rb_server.log.cur >> /tmp/rb_server.log
  kill $SERVER_PID $LOBBY_PID 2>/dev/null
  wait $SERVER_PID $LOBBY_PID 2>/dev/null
}

: > /tmp/rb_lobby.log
: > /tmp/rb_server.log
start_services
timeout 240 "$GODOT" --headless --path . -s res://tests/e2e/lobby_e2e.gd -- --lobby=http://127.0.0.1:8080
code=$?
stop_services

if [ $code -eq 0 ]; then
  echo "== restart lobby and game server, check the saved progress"
  start_services
  timeout 60 "$GODOT" --headless --path . -s res://tests/e2e/lobby_e2e.gd -- --lobby=http://127.0.0.1:8080 --phase=verify
  code=$?
  stop_services
fi

echo "== game server log"; tail -n 60 /tmp/rb_server.log
echo "== lobby log"; tail -n 40 /tmp/rb_lobby.log
echo "== e2e exit code: $code"
exit $code
