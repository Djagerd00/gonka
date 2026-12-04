"""SQLite storage for the lobby (GDD §3: SQLite now, Postgres later).

All access goes through `Database.tx()` which serialises writers with a lock:
uvicorn runs sync endpoints in a thread pool and SQLite allows one writer.
"""
from __future__ import annotations

import json
import sqlite3
import threading
from contextlib import contextmanager
from typing import Iterator

SCHEMA_VERSION = 2  # 2 = M4: selected_car, secrets

SCHEMA = """
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS profiles (
    id TEXT PRIMARY KEY,
    device_id TEXT NOT NULL UNIQUE,
    token TEXT NOT NULL UNIQUE,
    nickname TEXT NOT NULL,
    data TEXT NOT NULL,
    created REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS rooms (
    code TEXT PRIMARY KEY,
    server_id TEXT NOT NULL,
    host TEXT NOT NULL,
    port INTEGER NOT NULL,
    owner_id TEXT NOT NULL,
    created REAL NOT NULL,
    last_active REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS room_members (
    code TEXT NOT NULL,
    profile_id TEXT NOT NULL,
    car_id TEXT NOT NULL,
    joined REAL NOT NULL,
    PRIMARY KEY (code, profile_id)
);
CREATE TABLE IF NOT EXISTS tickets (
    ticket TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL,
    code TEXT NOT NULL,
    car_id TEXT NOT NULL,
    created REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS servers (
    server_id TEXT PRIMARY KEY,
    host TEXT NOT NULL,
    port INTEGER NOT NULL,
    rooms TEXT NOT NULL,
    last_seen REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS rewards (
    nonce TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL,
    mission_id TEXT NOT NULL,
    completed INTEGER NOT NULL,
    created REAL NOT NULL,
    result TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_tickets_code ON tickets(code);
CREATE INDEX IF NOT EXISTS idx_members_profile ON room_members(profile_id);
CREATE INDEX IF NOT EXISTS idx_rewards_farm ON rewards(profile_id, mission_id, created);
"""


def default_profile_data(nickname: str) -> dict:
    """Profile document (GDD §10.5). Changed only by server-side events."""
    return {
        "schema_version": SCHEMA_VERSION,
        "nickname": nickname,
        "level": 1,
        "xp": 0,
        "credits": 0,
        "cars": [{"id": "pico_city", "tuning": {}, "cosmetics": [], "damage": 0, "xp": 0}],
        "selected_car": "pico_city",
        "secrets": [],
        "reputation": {},
        "achievements": [],
        "stats": {"km": 0.0, "missions": 0, "best_times": {}},
    }


def migrate_profile(data: dict) -> dict:
    """Upgrades a stored profile document to SCHEMA_VERSION."""
    version = int(data.get("schema_version", 0))
    if version < 1:
        base = default_profile_data(str(data.get("nickname", "Player")))
        base.update({k: v for k, v in data.items() if k in base})
        data = base
    if version < 2:
        cars = data.get("cars") or [{"id": "pico_city", "tuning": {}, "cosmetics": [], "damage": 0, "xp": 0}]
        data["cars"] = cars
        data.setdefault("selected_car", cars[0]["id"])
        data.setdefault("secrets", [])
    data["schema_version"] = SCHEMA_VERSION
    return data


class Database:
    def __init__(self, path: str):
        self.path = path
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
        self._conn.row_factory = sqlite3.Row
        if path != ":memory:":
            self._conn.execute("PRAGMA journal_mode=WAL")
        self._conn.execute("PRAGMA foreign_keys=ON")
        self._conn.executescript(SCHEMA)
        self._conn.execute(
            "INSERT OR IGNORE INTO meta(key, value) VALUES ('schema_version', ?)", (str(SCHEMA_VERSION),)
        )

    @contextmanager
    def tx(self) -> Iterator[sqlite3.Connection]:
        """One write transaction (BEGIN IMMEDIATE ... COMMIT / ROLLBACK)."""
        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE")
            try:
                yield self._conn
            except BaseException:
                self._conn.execute("ROLLBACK")
                raise
            else:
                self._conn.execute("COMMIT")

    def close(self) -> None:
        with self._lock:
            self._conn.close()


def dumps(data: dict) -> str:
    return json.dumps(data, ensure_ascii=False, separators=(",", ":"))


def loads(text: str) -> dict:
    return migrate_profile(json.loads(text))
