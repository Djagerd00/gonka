"""Lobby logic without HTTP (GDD §14: create / join / expiry / wrong code / rejoin)."""
import pytest

from db import Database
from service import CODE_ALPHABET, CODE_LENGTH, MAX_PLAYERS, ROOM_IDLE_SECONDS, GameServer, Lobby, LobbyError

SECRET = "s3cret"


class Clock:
    def __init__(self):
        self.t = 1_000_000.0

    def __call__(self):
        return self.t


@pytest.fixture
def env():
    clock = Clock()
    lobby = Lobby(Database(":memory:"), GameServer("default", "game.example", 7777), SECRET, clock=clock)
    return lobby, clock


def _profile(lobby, n=0, nick=None):
    token, profile = lobby.create_profile(f"device-{n:04d}-abcdef", nick)
    return token, profile


def test_profile_is_idempotent_per_device(env):
    lobby, _ = env
    t1, p1 = _profile(lobby, 1, "Ann")
    t2, p2 = _profile(lobby, 1)
    assert t1 == t2 and p1["id"] == p2["id"]
    assert p1["nickname"] == "Ann" and p1["credits"] == 0 and p1["cars"][0]["id"] == "pico_city"
    assert lobby.get_profile(t1)["id"] == p1["id"]


def test_bad_device_and_token(env):
    lobby, _ = env
    with pytest.raises(LobbyError) as e:
        lobby.create_profile("x")
    assert e.value.status == 400
    with pytest.raises(LobbyError) as e:
        lobby.get_profile("nope")
    assert e.value.status == 401


def test_default_nickname_and_sanitising(env):
    lobby, _ = env
    _, p = _profile(lobby, 2)
    assert p["nickname"].startswith("Player-")
    _, p = _profile(lobby, 3, "  Bad\x00Name-with-a-very-long-tail  ")
    assert "\x00" not in p["nickname"] and len(p["nickname"]) <= 16


def test_create_and_join_room(env):
    lobby, _ = env
    a, _ = _profile(lobby, 1, "Ann")
    b, _ = _profile(lobby, 2, "Bob")
    room = lobby.create_room(a, "pico_city")
    assert len(room["code"]) == CODE_LENGTH and all(ch in CODE_ALPHABET for ch in room["code"])
    assert room["host"] == "game.example" and room["port"] == 7777 and room["join_ticket"]
    joined = lobby.join_room(b, room["code"].lower())
    assert joined["code"] == room["code"]
    info = lobby.verify_ticket(joined["join_ticket"])
    assert info["nickname"] == "Bob" and info["room_code"] == room["code"] and info["car_id"] == "pico_city"


def test_wrong_code_full_room_and_rejoin(env):
    lobby, _ = env
    owner, _ = _profile(lobby, 0)
    room = lobby.create_room(owner, "pico_city")
    with pytest.raises(LobbyError) as e:
        lobby.join_room(owner, "ZZZZZZ")
    assert e.value.status == 404
    tokens = [_profile(lobby, i)[0] for i in range(1, MAX_PLAYERS)]
    for t in tokens:
        lobby.join_room(t, room["code"])
    late, _ = _profile(lobby, 99)
    with pytest.raises(LobbyError) as e:
        lobby.join_room(late, room["code"])
    assert e.value.status == 409
    # A member may rejoin a full room (reconnect); the old ticket is replaced.
    again = lobby.join_room(tokens[0], room["code"])
    assert lobby.verify_ticket(again["join_ticket"])["room_code"] == room["code"]


def test_car_must_be_owned(env):
    lobby, _ = env
    t, _ = _profile(lobby, 1)
    with pytest.raises(LobbyError) as e:
        lobby.create_room(t, "apex_v10")
    assert e.value.code == "car_not_owned"


def test_ticket_reusable_for_reconnect_until_room_expires(env):
    lobby, clock = env
    t, _ = _profile(lobby, 1)
    room = lobby.create_room(t, "pico_city")
    assert lobby.verify_ticket(room["join_ticket"])["room_code"] == room["code"]
    clock.t += 60
    assert lobby.verify_ticket(room["join_ticket"])["room_code"] == room["code"]
    clock.t += ROOM_IDLE_SECONDS + 1
    assert lobby.cleanup() == 1
    with pytest.raises(LobbyError) as e:
        lobby.verify_ticket(room["join_ticket"])
    assert e.value.status == 403


def test_heartbeat_keeps_active_rooms_and_picks_server(env):
    lobby, clock = env
    t, _ = _profile(lobby, 1)
    lobby.heartbeat("game-1", "1.2.3.4", 7000, [])
    room = lobby.create_room(t, "pico_city")
    assert (room["host"], room["port"]) == ("1.2.3.4", 7000)
    for _ in range(3):
        clock.t += ROOM_IDLE_SECONDS * 0.6
        lobby.heartbeat("game-1", "1.2.3.4", 7000, [{"code": room["code"], "players": 2}])
    assert lobby.verify_ticket(room["join_ticket"])["room_code"] == room["code"]
    # Stale server -> fall back to the configured default.
    clock.t += 31
    room2 = lobby.create_room(t, "pico_city")
    assert room2["host"] == "game.example"


def test_server_secret(env):
    lobby, _ = env
    lobby.check_secret(SECRET)
    for bad in (None, "", "wrong"):
        with pytest.raises(LobbyError):
            lobby.check_secret(bad)


def test_leave_room_invalidates_ticket(env):
    lobby, _ = env
    t, _ = _profile(lobby, 1)
    room = lobby.create_room(t, "pico_city")
    lobby.leave_room(t, room["code"])
    with pytest.raises(LobbyError):
        lobby.verify_ticket(room["join_ticket"])
