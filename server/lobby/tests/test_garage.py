"""Garage (GDD §6.3, §6.5, §10.2, M4): buying is validated by the lobby against
catalog.json — level, credits, ownership; selling returns 50 %; the starter car stays."""
import pytest

from db import Database, migrate_profile
from service import GameServer, Lobby, LobbyError


@pytest.fixture
def env():
    lobby = Lobby(Database(":memory:"), GameServer("default", "h", 7777), "s")
    token, profile = lobby.create_profile("device-garage-0001", "Ann")
    return lobby, token, profile["id"]


def _give(lobby, pid, credits, xp=0, nonce="g"):
    lobby.apply_reward(pid, "unit_mission", nonce, credits, xp, {}, "", False, 0, 0.0)


def test_new_profile_owns_the_starter_car(env):
    lobby, token, _ = env
    p = lobby.get_profile(token)
    assert [c["id"] for c in p["cars"]] == ["pico_city"] and p["selected_car"] == "pico_city"


def test_buy_needs_credits_and_level(env):
    lobby, token, pid = env
    with pytest.raises(LobbyError) as e:
        lobby.buy_car(token, "vela_sedan")
    assert e.value.status == 402 and e.value.code == "not_enough_credits"
    _give(lobby, pid, 20000)
    with pytest.raises(LobbyError) as e:
        lobby.buy_car(token, "kestrel_gt")  # level 4 needed
    assert e.value.code == "level_too_low"
    p = lobby.buy_car(token, "vela_sedan")
    assert p["credits"] == 20000 - 3500 and p["selected_car"] == "vela_sedan"
    assert {c["id"] for c in p["cars"]} == {"pico_city", "vela_sedan"}
    with pytest.raises(LobbyError) as e:
        lobby.buy_car(token, "vela_sedan")
    assert e.value.code == "already_owned"
    with pytest.raises(LobbyError) as e:
        lobby.buy_car(token, "flying_saucer")
    assert e.value.status == 404


def test_sell_select_and_last_car(env):
    lobby, token, pid = env
    _give(lobby, pid, 5000)
    lobby.buy_car(token, "vela_sedan")
    p = lobby.select_car(token, "pico_city")
    assert p["selected_car"] == "pico_city"
    with pytest.raises(LobbyError):
        lobby.select_car(token, "taiga_r4")
    p = lobby.sell_car(token, "vela_sedan")
    assert p["credits"] == 5000 - 3500 + 1750
    with pytest.raises(LobbyError) as e:
        lobby.sell_car(token, "pico_city")
    assert e.value.code == "last_car"
    assert lobby.owns_car(pid, "pico_city") and not lobby.owns_car(pid, "vela_sedan")


def test_migration_v1_to_v2():
    old = {"schema_version": 1, "nickname": "Old", "level": 3, "xp": 5, "credits": 10,
           "cars": [{"id": "pico_city"}], "reputation": {}, "achievements": [], "stats": {}}
    new = migrate_profile(old)
    assert new["schema_version"] == 2 and new["selected_car"] == "pico_city" and new["secrets"] == []
    assert new["level"] == 3 and new["credits"] == 10


def test_secret_reward_is_listed_and_paid_once(env):
    lobby, token, pid = env
    first = lobby.apply_reward(pid, "secret_sec_beach", "secret:sec_beach:p", 250, 50, {}, "", False, 0, 0.0)
    again = lobby.apply_reward(pid, "secret_sec_beach", "secret:sec_beach:p", 250, 50, {}, "", False, 0, 0.0)
    assert first["applied"]["credits"] == 250 and again["duplicate"] is True
    p = lobby.get_profile(token)
    assert p["secrets"] == ["sec_beach"] and p["credits"] == 250
