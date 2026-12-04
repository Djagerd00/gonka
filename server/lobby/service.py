"""Lobby business logic (GDD §13.1, appendix B), independent of the web framework.

main.py is a thin FastAPI layer over `Lobby`; tests exercise `Lobby` directly.
"""
from __future__ import annotations

import hashlib
import hmac
import json
import os
import math
import re
import secrets
import time
import uuid
from dataclasses import dataclass
from typing import Callable

from db import Database, default_profile_data, dumps, loads

CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no O/0/I/1 (GDD §13.1)
CODE_LENGTH = 6
MAX_PLAYERS = 4
MAX_ROOMS_PER_SERVER = 8  # GDD §3
ROOM_IDLE_SECONDS = 600  # GDD §13.1: rooms without players > 10 min are removed
SERVER_STALE_SECONDS = 30  # a game server without heartbeat for 30 s is not chosen
TICKET_MAX_AGE_SECONDS = 24 * 3600

DEVICE_RE = re.compile(r"^[A-Za-z0-9-]{8,64}$")
CAR_RE = re.compile(r"^[a-z0-9_]{1,32}$")
MISSION_RE = re.compile(r"^[a-z0-9_]{1,64}$")
NICK_BAD = re.compile(r"[\x00-\x1f\x7f]")

# Rewards (GDD §8.3, §10). Same constants as scripts/economy/rewards.gd and
# scripts/progression/xp.gd on the game server.
FARM_WINDOW_SECONDS = 1800  # anti-farm: completions of one mission within 30 min
FARM_FACTORS = (1.0, 0.5, 0.25)
MAX_LEVEL = 30
REP_TYPES = ("street", "rally", "offroad", "delivery", "cooperation")
# Sanity caps for one reward: a compromised or buggy game server cannot mint millions.
MAX_REWARD_CREDITS = 50_000
MAX_REWARD_XP = 20_000
MAX_REWARD_REP = 5_000


CATALOG_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "catalog.json")
ACHIEVEMENTS_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "achievements.json")
REP_THRESHOLDS = (100, 300, 700, 1500, 3000)  # GDD §10.3: reputation levels 1..5
REP_PAINT_LEVEL = 3  # a branch's special paint unlocks at this reputation level
PERFECT_QUALITY = 0.9


def load_catalog(path: str = CATALOG_PATH) -> dict:
    """Prices the lobby trusts (GDD §6.5: purchases are validated by the server)."""
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def load_achievements(path: str = ACHIEVEMENTS_PATH) -> list[dict]:
    with open(path, encoding="utf-8") as f:
        return json.load(f)["achievements"]


def rep_level(points: int) -> int:
    """Reputation level 0..5 (GDD §10.3)."""
    return sum(1 for t in REP_THRESHOLDS if int(points) >= t)


def stat_values(data: dict) -> dict:
    """Values the achievements are checked against (GDD §10.4)."""
    stats = data.get("stats", {})
    levels = [rep_level(int(data.get("reputation", {}).get(k, 0))) for k in REP_TYPES]
    tuned_max = any(
        any(int(c.get("tuning", {}).get(p, 0)) >= 5 for p in ("engine", "suspension", "transmission"))
        for c in data.get("cars", [])
    )
    out = {
        "missions": int(stats.get("missions", 0)),
        "records": int(stats.get("records", 0)),
        "perfect": int(stats.get("perfect", 0)),
        "party4": int(stats.get("party4", 0)),
        "level": int(data.get("level", 1)),
        "cars": len(data.get("cars", [])),
        "tuned_max": 1 if tuned_max else 0,
        "painted": 1 if any(c.get("paint") for c in data.get("cars", [])) else 0,
        "secrets": len(data.get("secrets", [])),
        "km": float(stats.get("km", 0.0)),
        "rep_best": max(levels),
        "rep_min": min(levels),
        "earned": int(stats.get("earned", 0)),
    }
    for mode, n in stats.get("by_mode", {}).items():
        out["missions:" + mode] = int(n)
    return out


def xp_to_next(level: int) -> int:
    """GDD §10.1: 100 + 80 (L-1) + 12 (L-1)^2."""
    lv = max(level, 1) - 1
    return 100 + 80 * lv + 12 * lv * lv


def add_xp(level: int, xp: int, gained: int) -> tuple[int, int, bool]:
    lv = min(max(level, 1), MAX_LEVEL)
    cur = max(xp, 0) + max(gained, 0)
    start = lv
    while lv < MAX_LEVEL and cur >= xp_to_next(lv):
        cur -= xp_to_next(lv)
        lv += 1
    return lv, cur, lv > start


def farm_factor(recent_completions: int) -> float:
    return FARM_FACTORS[min(max(recent_completions, 0), len(FARM_FACTORS) - 1)]


def round_half_up(x: float) -> int:
    """Like Godot's roundi() for non-negative numbers (Python's round() is banker's)."""
    return int(math.floor(x + 0.5))


class LobbyError(Exception):
    def __init__(self, status: int, code: str, message: str = ""):
        super().__init__(message or code)
        self.status = status
        self.code = code
        self.message = message or code


@dataclass
class GameServer:
    server_id: str
    host: str
    port: int


def clean_nickname(raw: str | None, device_id: str) -> str:
    nick = NICK_BAD.sub("", (raw or "").strip())[:16]
    if len(nick) < 2:
        suffix = hashlib.sha1(device_id.encode()).hexdigest()[:4].upper()
        nick = f"Player-{suffix}"
    return nick


def normalize_code(code: str) -> str:
    return (code or "").strip().upper()


class Lobby:
    def __init__(
        self,
        db: Database,
        default_server: GameServer,
        server_secret: str,
        clock: Callable[[], float] = time.time,
        catalog: dict | None = None,
        achievements: list[dict] | None = None,
    ):
        self.db = db
        self.default_server = default_server
        self.server_secret = server_secret
        self.clock = clock
        self.catalog = catalog if catalog is not None else load_catalog()
        self.achievements = achievements if achievements is not None else load_achievements()

    # --- profiles -----------------------------------------------------------

    def create_profile(self, device_id: str, nickname: str | None = None) -> tuple[str, dict]:
        """Anonymous account (GDD §3). Idempotent per device_id: returns the existing token."""
        if not DEVICE_RE.match(device_id or ""):
            raise LobbyError(400, "bad_device_id", "device_id must be 8-64 chars [A-Za-z0-9-]")
        nick = clean_nickname(nickname, device_id)
        now = self.clock()
        with self.db.tx() as c:
            row = c.execute("SELECT * FROM profiles WHERE device_id = ?", (device_id,)).fetchone()
            if row is not None:
                data = loads(row["data"])
                if nickname and nick != row["nickname"]:
                    data["nickname"] = nick
                    c.execute("UPDATE profiles SET nickname = ?, data = ? WHERE id = ?", (nick, dumps(data), row["id"]))
                return row["token"], self._public(row["id"], data)
            pid = uuid.uuid4().hex
            token = secrets.token_urlsafe(32)
            data = default_profile_data(nick)
            c.execute(
                "INSERT INTO profiles(id, device_id, token, nickname, data, created) VALUES (?, ?, ?, ?, ?, ?)",
                (pid, device_id, token, nick, dumps(data), now),
            )
            return token, self._public(pid, data)

    def get_profile(self, token: str) -> dict:
        row = self._profile_row(token)
        return self._public(row["id"], loads(row["data"]))

    # --- rooms ----------------------------------------------------------------

    def create_room(self, token: str, car_id: str) -> dict:
        profile = self._profile_row(token)
        self._check_car(profile, car_id)
        server = self._pick_server()
        now = self.clock()
        with self.db.tx() as c:
            for _ in range(20):
                code = "".join(secrets.choice(CODE_ALPHABET) for _ in range(CODE_LENGTH))
                if c.execute("SELECT 1 FROM rooms WHERE code = ?", (code,)).fetchone() is None:
                    break
            else:
                raise LobbyError(503, "no_free_code")
            c.execute(
                "INSERT INTO rooms(code, server_id, host, port, owner_id, created, last_active) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (code, server.server_id, server.host, server.port, profile["id"], now, now),
            )
            ticket = self._add_member(c, code, profile["id"], car_id, now)
        return {"code": code, "host": server.host, "port": server.port, "join_ticket": ticket}

    def join_room(self, token: str, code: str, car_id: str | None = None) -> dict:
        profile = self._profile_row(token)
        car = car_id or self._first_car(profile)
        self._check_car(profile, car)
        code = normalize_code(code)
        now = self.clock()
        with self.db.tx() as c:
            room = c.execute("SELECT * FROM rooms WHERE code = ?", (code,)).fetchone()
            if room is None:
                raise LobbyError(404, "room_not_found")
            is_member = c.execute(
                "SELECT 1 FROM room_members WHERE code = ? AND profile_id = ?", (code, profile["id"])
            ).fetchone()
            if is_member is None:
                count = c.execute("SELECT COUNT(*) FROM room_members WHERE code = ?", (code,)).fetchone()[0]
                if count >= MAX_PLAYERS:
                    raise LobbyError(409, "room_full")
            ticket = self._add_member(c, code, profile["id"], car, now)
            c.execute("UPDATE rooms SET last_active = ? WHERE code = ?", (now, code))
        return {"code": code, "host": room["host"], "port": room["port"], "join_ticket": ticket}

    def leave_room(self, token: str, code: str) -> None:
        profile = self._profile_row(token)
        code = normalize_code(code)
        with self.db.tx() as c:
            c.execute("DELETE FROM room_members WHERE code = ? AND profile_id = ?", (code, profile["id"]))
            c.execute("DELETE FROM tickets WHERE code = ? AND profile_id = ?", (code, profile["id"]))

    # --- game server API ---------------------------------------------------------

    def check_secret(self, secret: str | None) -> None:
        if not secret or not hmac.compare_digest(secret, self.server_secret):
            raise LobbyError(401, "bad_server_secret")

    def verify_ticket(self, ticket: str) -> dict:
        """Called by the game server for every JOIN (GDD §13.1 step 3). Tickets stay valid
        while the room exists, so the same ticket works for reconnects (GDD §13.5)."""
        now = self.clock()
        with self.db.tx() as c:
            row = c.execute(
                "SELECT t.profile_id, t.code, t.car_id, t.created, p.nickname FROM tickets t "
                "JOIN profiles p ON p.id = t.profile_id JOIN rooms r ON r.code = t.code WHERE t.ticket = ?",
                (ticket or "",),
            ).fetchone()
            if row is None or now - row["created"] > TICKET_MAX_AGE_SECONDS:
                raise LobbyError(403, "bad_ticket")
            c.execute("UPDATE rooms SET last_active = ? WHERE code = ?", (now, row["code"]))
        return {"profile_id": row["profile_id"], "nickname": row["nickname"], "room_code": row["code"], "car_id": row["car_id"]}

    def heartbeat(self, server_id: str, host: str, port: int, rooms: list[dict]) -> dict:
        now = self.clock()
        active = [r for r in rooms if int(r.get("players", 0)) > 0]
        with self.db.tx() as c:
            c.execute(
                "INSERT INTO servers(server_id, host, port, rooms, last_seen) VALUES (?, ?, ?, ?, ?) "
                "ON CONFLICT(server_id) DO UPDATE SET host = excluded.host, port = excluded.port, "
                "rooms = excluded.rooms, last_seen = excluded.last_seen",
                (server_id, host, int(port), str(len(rooms)), now),
            )
            for r in active:
                c.execute("UPDATE rooms SET last_active = ? WHERE code = ?", (now, normalize_code(str(r.get("code", "")))))
        self.cleanup()
        return {"ok": True, "active_rooms": len(active)}

    def cleanup(self) -> int:
        """Removes rooms idle for more than 10 minutes, with their members and tickets."""
        limit = self.clock() - ROOM_IDLE_SECONDS
        with self.db.tx() as c:
            codes = [r["code"] for r in c.execute("SELECT code FROM rooms WHERE last_active < ?", (limit,))]
            for code in codes:
                c.execute("DELETE FROM tickets WHERE code = ?", (code,))
                c.execute("DELETE FROM room_members WHERE code = ?", (code,))
                c.execute("DELETE FROM rooms WHERE code = ?", (code,))
        return len(codes)

    def apply_reward(
        self,
        profile_id: str,
        mission_id: str,
        nonce: str,
        credits: int,
        xp: int,
        rep: dict | None = None,
        party_id: str = "",
        completed: bool = False,
        time_ms: int = 0,
        km: float = 0.0,
        mode: str = "",
        quality: float = 0.0,
        party: int = 1,
    ) -> dict:
        """Adds a mission reward computed by a game server (GDD §8.3, appendix B).

        Idempotent by nonce: a retry returns the stored answer and changes nothing.
        The anti-farm factor is applied here, from this profile's completions of the
        same mission in the last 30 minutes, because only the lobby sees all servers.
        """
        rep = dict(rep or {})
        if not MISSION_RE.match(mission_id or ""):
            raise LobbyError(400, "bad_mission_id")
        if not nonce or len(nonce) > 200:
            raise LobbyError(400, "bad_nonce")
        if not (0 <= int(credits) <= MAX_REWARD_CREDITS) or not (0 <= int(xp) <= MAX_REWARD_XP):
            raise LobbyError(400, "bad_amount")
        for kind, amount in rep.items():
            if kind not in REP_TYPES or not (0 <= int(amount) <= MAX_REWARD_REP):
                raise LobbyError(400, "bad_rep")
        if not (0 <= float(km) <= 1000):
            raise LobbyError(400, "bad_amount")
        now = self.clock()
        with self.db.tx() as c:
            done = c.execute("SELECT profile_id, result FROM rewards WHERE nonce = ?", (nonce,)).fetchone()
            if done is not None:
                if done["profile_id"] != profile_id:
                    raise LobbyError(409, "nonce_conflict")
                result = json.loads(done["result"])
                result["duplicate"] = True
                return result
            row = c.execute("SELECT * FROM profiles WHERE id = ?", (profile_id,)).fetchone()
            if row is None:
                raise LobbyError(404, "unknown_profile")
            recent = c.execute(
                "SELECT COUNT(*) FROM rewards WHERE profile_id = ? AND mission_id = ? AND completed = 1 AND created >= ?",
                (profile_id, mission_id, now - FARM_WINDOW_SECONDS),
            ).fetchone()[0]
            factor = farm_factor(recent)
            got_credits = round_half_up(int(credits) * factor)
            got_xp = round_half_up(int(xp) * factor)
            got_rep = {k: round_half_up(int(v) * factor) for k, v in rep.items() if int(v) > 0}

            data = loads(row["data"])
            data["credits"] = int(data.get("credits", 0)) + got_credits
            level, cur, level_up = add_xp(int(data.get("level", 1)), int(data.get("xp", 0)), got_xp)
            data["level"], data["xp"] = level, cur
            reputation = data.setdefault("reputation", {})
            for kind, amount in got_rep.items():
                reputation[kind] = int(reputation.get(kind, 0)) + amount
            if mission_id.startswith("secret_"):
                found = data.setdefault("secrets", [])
                if mission_id[7:] not in found:
                    found.append(mission_id[7:])
            stats = data.setdefault("stats", {"km": 0.0, "missions": 0, "best_times": {}})
            stats["km"] = round(float(stats.get("km", 0.0)) + float(km), 3)
            stats["earned"] = int(stats.get("earned", 0)) + got_credits
            record = False
            if completed:
                stats["missions"] = int(stats.get("missions", 0)) + 1
                if MISSION_RE.match(mode or ""):
                    by_mode = stats.setdefault("by_mode", {})
                    by_mode[mode] = int(by_mode.get(mode, 0)) + 1
                if float(quality) >= PERFECT_QUALITY:
                    stats["perfect"] = int(stats.get("perfect", 0)) + 1
                if int(party) >= MAX_PLAYERS:
                    stats["party4"] = int(stats.get("party4", 0)) + 1
                best = stats.setdefault("best_times", {})
                if time_ms > 0 and (mission_id not in best or int(time_ms) < int(best[mission_id])):
                    record = mission_id in best  # a first finish is not a "new record"
                    best[mission_id] = int(time_ms)
                    if record:
                        stats["records"] = int(stats.get("records", 0)) + 1
            unlocked = self._unlock_achievements(data)
            c.execute("UPDATE profiles SET data = ? WHERE id = ?", (dumps(data), profile_id))
            result = {
                "ok": True,
                "duplicate": False,
                "farm_factor": factor,
                "applied": {"credits": got_credits, "xp": got_xp, "rep": got_rep},
                "level_up": level_up,
                "record": record,
                "achievements": unlocked,
                "best_ms": int(stats.get("best_times", {}).get(mission_id, 0)),
                "profile": {"level": level, "xp": cur, "xp_next": xp_to_next(level), "credits": data["credits"]},
            }
            c.execute(
                "INSERT INTO rewards(nonce, profile_id, mission_id, completed, created, result) VALUES (?, ?, ?, ?, ?, ?)",
                (nonce, profile_id, mission_id, 1 if completed else 0, now, dumps(result)),
            )
        return result

    # --- garage (M4): buy, sell, select; prices from catalog.json ---------------------

    def _garage_tx(self, token: str, change) -> dict:
        with self.db.tx() as c:
            row = c.execute("SELECT * FROM profiles WHERE token = ?", (token or "",)).fetchone()
            if row is None:
                raise LobbyError(401, "bad_token")
            data = loads(row["data"])
            change(data)
            unlocked = self._unlock_achievements(data)
            c.execute("UPDATE profiles SET data = ? WHERE id = ?", (dumps(data), row["id"]))
            out = self._public(row["id"], data)
            out["new_achievements"] = unlocked
            return out

    def _unlock_achievements(self, data: dict) -> list[str]:
        """Unlocks reached achievements once and pays their credits (GDD §10.4)."""
        have = data.setdefault("achievements", [])
        values = stat_values(data)
        new = []
        for a in self.achievements:
            if a["id"] in have or float(values.get(a["stat"], 0)) < float(a["goal"]):
                continue
            have.append(a["id"])
            data["credits"] = int(data.get("credits", 0)) + int(a["credits"])
            new.append(a["id"])
        return new

    def _catalog_car(self, car_id: str) -> dict:
        if not CAR_RE.match(car_id or ""):
            raise LobbyError(400, "bad_car_id")
        car = self.catalog.get("cars", {}).get(car_id)
        if car is None:
            raise LobbyError(404, "unknown_car")
        return car

    def buy_car(self, token: str, car_id: str) -> dict:
        car = self._catalog_car(car_id)

        def change(data: dict) -> None:
            if any(c.get("id") == car_id for c in data["cars"]):
                raise LobbyError(409, "already_owned")
            if int(data.get("level", 1)) < int(car["unlock_level"]):
                raise LobbyError(403, "level_too_low")
            price = int(car["price"])
            if int(data.get("credits", 0)) < price:
                raise LobbyError(402, "not_enough_credits")
            data["credits"] = int(data["credits"]) - price
            data["cars"].append({"id": car_id, "tuning": {}, "cosmetics": [], "damage": 0, "xp": 0})
            data["selected_car"] = car_id

        return self._garage_tx(token, change)

    def sell_car(self, token: str, car_id: str) -> dict:
        car = self._catalog_car(car_id)

        def change(data: dict) -> None:
            if not any(c.get("id") == car_id for c in data["cars"]):
                raise LobbyError(403, "car_not_owned")
            if len(data["cars"]) <= 1:
                raise LobbyError(409, "last_car")
            data["cars"] = [c for c in data["cars"] if c.get("id") != car_id]
            refund = round_half_up(int(car["price"]) * float(self.catalog.get("sell_share", 0.5)))
            data["credits"] = int(data.get("credits", 0)) + refund
            if data.get("selected_car") == car_id:
                data["selected_car"] = data["cars"][0]["id"]

        return self._garage_tx(token, change)

    def select_car(self, token: str, car_id: str) -> dict:
        self._catalog_car(car_id)

        def change(data: dict) -> None:
            if not any(c.get("id") == car_id for c in data["cars"]):
                raise LobbyError(403, "car_not_owned")
            data["selected_car"] = car_id

        return self._garage_tx(token, change)

    # --- tuning and looks (M5, GDD §6.5-6.6) -------------------------------------------

    def tune_car(self, token: str, car_id: str, part: str, value) -> dict:
        """Buys the next level of a part (engine/suspension/transmission), a tyre set,
        or sets the free transmission slider (bias -1..1). Prices from catalog.json."""
        self._catalog_car(car_id)
        tuning_cat = self.catalog.get("tuning", {})

        def change(data: dict) -> None:
            car = next((c for c in data["cars"] if c.get("id") == car_id), None)
            if car is None:
                raise LobbyError(403, "car_not_owned")
            tuning = car.setdefault("tuning", {})
            if part in tuning_cat.get("parts", {}):
                spec = tuning_cat["parts"][part]
                level = int(value)
                current = int(tuning.get(part, 0))
                if level != current + 1 or level > int(spec["max"]):
                    raise LobbyError(400, "bad_level")
                price = int(spec["base"]) * level * level
                if int(data.get("credits", 0)) < price:
                    raise LobbyError(402, "not_enough_credits")
                data["credits"] = int(data["credits"]) - price
                tuning[part] = level
            elif part == "tyre":
                kinds = tuning_cat.get("tyres", {}).get("kinds", [])
                if value not in kinds:
                    raise LobbyError(400, "bad_tyre")
                if tuning.get("tyre", "road") == value:
                    raise LobbyError(409, "already_fitted")
                price = int(tuning_cat.get("tyres", {}).get("price", 1500))
                if int(data.get("credits", 0)) < price:
                    raise LobbyError(402, "not_enough_credits")
                data["credits"] = int(data["credits"]) - price
                tuning["tyre"] = value
            elif part == "bias":
                b = float(value)
                if not -1.0 <= b <= 1.0:
                    raise LobbyError(400, "bad_bias")
                tuning["bias"] = round(b, 2)
            else:
                raise LobbyError(400, "bad_part")

        return self._garage_tx(token, change)

    def paint_car(self, token: str, car_id: str, color: str, rims: int) -> dict:
        """Free looks (GDD §6.6): body colour (#rrggbb) and one of the rim styles."""
        self._catalog_car(car_id)
        if not re.match(r"^#[0-9a-fA-F]{6}$", color or ""):
            raise LobbyError(400, "bad_color")
        if not 0 <= int(rims) < int(self.catalog.get("tuning", {}).get("rims", 4)):
            raise LobbyError(400, "bad_rims")

        locked = {v.lower(): k for k, v in self.catalog.get("rep_paints", {}).items()}

        def change(data: dict) -> None:
            car = next((c for c in data["cars"] if c.get("id") == car_id), None)
            if car is None:
                raise LobbyError(403, "car_not_owned")
            branch = locked.get(color.lower())
            if branch and rep_level(int(data.get("reputation", {}).get(branch, 0))) < REP_PAINT_LEVEL:
                raise LobbyError(403, "reputation_too_low")
            car["paint"] = color.lower()
            car["rims"] = int(rims)

        return self._garage_tx(token, change)

    def cosmetic_car(self, token: str, car_id: str, slot: str, value: str) -> dict:
        """M9 looks (GDD §6.6): buy an item once per car (catalog "cosmetics"), equip owned
        ones for free; value "" takes the slot off."""
        self._catalog_car(car_id)
        items = self.catalog.get("cosmetics", {})
        if slot not in items or (value and value not in items[slot]):
            raise LobbyError(400, "bad_cosmetic")

        def change(data: dict) -> None:
            car = next((c for c in data["cars"] if c.get("id") == car_id), None)
            if car is None:
                raise LobbyError(403, "car_not_owned")
            owned = car.setdefault("cosmetics", [])
            fit = car.setdefault("fit", {})
            key = f"{slot}:{value}"
            if value and key not in owned:
                price = int(items[slot][value])
                if int(data.get("credits", 0)) < price:
                    raise LobbyError(402, "not_enough_credits")
                data["credits"] = int(data["credits"]) - price
                owned.append(key)
            fit[slot] = value

        return self._garage_tx(token, change)

    def repair_car(self, token: str, car_id: str, damage: int) -> dict:
        """M9: repair the damage the client reports (0..100 %), catalog "repair_per_pct" Cr per %.
        Lying only lowers the player's own bill for a cosmetic and power penalty."""
        self._catalog_car(car_id)
        dmg = int(damage)
        if not 1 <= dmg <= 100:
            raise LobbyError(400, "nothing_to_repair")
        price = dmg * int(self.catalog.get("repair_per_pct", 8))

        def change(data: dict) -> None:
            car = next((c for c in data["cars"] if c.get("id") == car_id), None)
            if car is None:
                raise LobbyError(403, "car_not_owned")
            if int(data.get("credits", 0)) < price:
                raise LobbyError(402, "not_enough_credits")
            data["credits"] = int(data["credits"]) - price
            car["damage"] = 0
            stats = data.setdefault("stats", {})
            stats["repairs"] = int(stats.get("repairs", 0)) + 1

        return self._garage_tx(token, change)

    def owns_car(self, profile_id: str, car_id: str) -> bool:
        with self.db.tx() as c:
            row = c.execute("SELECT data FROM profiles WHERE id = ?", (profile_id,)).fetchone()
        return row is not None and any(c.get("id") == car_id for c in loads(row["data"]).get("cars", []))

    def stats(self) -> dict:
        with self.db.tx() as c:
            rooms = c.execute("SELECT COUNT(*) FROM rooms").fetchone()[0]
            profiles = c.execute("SELECT COUNT(*) FROM profiles").fetchone()[0]
            servers = c.execute(
                "SELECT COUNT(*) FROM servers WHERE last_seen >= ?", (self.clock() - SERVER_STALE_SECONDS,)
            ).fetchone()[0]
        return {"rooms": rooms, "profiles": profiles, "servers": servers}

    # --- helpers ------------------------------------------------------------------

    def _profile_row(self, token: str):
        if not token:
            raise LobbyError(401, "no_token")
        with self.db.tx() as c:
            row = c.execute("SELECT * FROM profiles WHERE token = ?", (token,)).fetchone()
        if row is None:
            raise LobbyError(401, "bad_token")
        return row

    @staticmethod
    def _first_car(profile_row) -> str:
        cars = loads(profile_row["data"]).get("cars", [])
        return cars[0]["id"] if cars else "pico_city"

    @staticmethod
    def _check_car(profile_row, car_id: str) -> None:
        if not CAR_RE.match(car_id or ""):
            raise LobbyError(400, "bad_car_id")
        owned = {c.get("id") for c in loads(profile_row["data"]).get("cars", [])}
        if car_id not in owned:
            raise LobbyError(403, "car_not_owned")

    def _add_member(self, c, code: str, profile_id: str, car_id: str, now: float) -> str:
        c.execute(
            "INSERT INTO room_members(code, profile_id, car_id, joined) VALUES (?, ?, ?, ?) "
            "ON CONFLICT(code, profile_id) DO UPDATE SET car_id = excluded.car_id",
            (code, profile_id, car_id, now),
        )
        c.execute("DELETE FROM tickets WHERE code = ? AND profile_id = ?", (code, profile_id))
        ticket = secrets.token_urlsafe(24)
        c.execute(
            "INSERT INTO tickets(ticket, profile_id, code, car_id, created) VALUES (?, ?, ?, ?, ?)",
            (ticket, profile_id, code, car_id, now),
        )
        return ticket

    def _pick_server(self) -> GameServer:
        """Least-loaded game server with a fresh heartbeat, else the configured default."""
        now = self.clock()
        with self.db.tx() as c:
            rows = c.execute(
                "SELECT s.server_id, s.host, s.port, "
                "(SELECT COUNT(*) FROM rooms r WHERE r.server_id = s.server_id) AS n "
                "FROM servers s WHERE s.last_seen >= ? ORDER BY n ASC",
                (now - SERVER_STALE_SECONDS,),
            ).fetchall()
        for r in rows:
            if r["n"] < MAX_ROOMS_PER_SERVER:
                return GameServer(r["server_id"], r["host"], int(r["port"]))
        if rows:
            raise LobbyError(503, "servers_full")
        return self.default_server

    @staticmethod
    def _public(pid: str, data: dict) -> dict:
        out = dict(data)
        out["id"] = pid
        out["xp_next"] = xp_to_next(int(data.get("level", 1)))
        out["reputation_levels"] = {k: rep_level(int(data.get("reputation", {}).get(k, 0))) for k in REP_TYPES}
        out["stat_values"] = stat_values(data)
        return out
