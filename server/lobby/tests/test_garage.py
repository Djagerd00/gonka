"""Garage (GDD §6.3, §6.5, §10.2, M4): buying is validated by the lobby against
catalog.json — level, credits, ownership; selling returns 50 %; the starter car stays."""
import pytest

from db import Database, migrate_profile
from service import GameServer, Lobby, LobbyError


@pytest.fixture
def env():
    lobby = Lobby(Database(":memory:"), GameServer("default", "h", 7777), "s", achievements=[])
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


def test_tuning_levels_in_order_and_priced(env):
    lobby, token, pid = env
    _give(lobby, pid, 10000)
    p = lobby.tune_car(token, "pico_city", "engine", 1)
    assert p["credits"] == 10000 - 800
    with pytest.raises(LobbyError) as e:
        lobby.tune_car(token, "pico_city", "engine", 3)  # must buy level 2 first
    assert e.value.code == "bad_level"
    p = lobby.tune_car(token, "pico_city", "engine", 2)
    assert p["credits"] == 10000 - 800 - 3200
    car = next(c for c in p["cars"] if c["id"] == "pico_city")
    assert car["tuning"]["engine"] == 2
    with pytest.raises(LobbyError) as e:
        lobby.tune_car(token, "pico_city", "engine", 3)  # 7200 > 6000 left
    assert e.value.code == "not_enough_credits"
    with pytest.raises(LobbyError):
        lobby.tune_car(token, "vela_sedan", "engine", 1)  # not owned
    with pytest.raises(LobbyError):
        lobby.tune_car(token, "pico_city", "turbo", 1)


def test_tyres_bias_and_paint(env):
    lobby, token, pid = env
    _give(lobby, pid, 2000)
    p = lobby.tune_car(token, "pico_city", "tyre", "rally")
    assert p["credits"] == 500
    with pytest.raises(LobbyError) as e:
        lobby.tune_car(token, "pico_city", "tyre", "rally")
    assert e.value.code == "already_fitted"
    with pytest.raises(LobbyError):
        lobby.tune_car(token, "pico_city", "tyre", "slicks")
    p = lobby.tune_car(token, "pico_city", "bias", 0.5)
    assert next(c for c in p["cars"] if c["id"] == "pico_city")["tuning"]["bias"] == 0.5
    with pytest.raises(LobbyError):
        lobby.tune_car(token, "pico_city", "bias", 3)
    p = lobby.paint_car(token, "pico_city", "#3A86D8", 2)
    car = next(c for c in p["cars"] if c["id"] == "pico_city")
    assert car["paint"] == "#3a86d8" and car["rims"] == 2 and p["credits"] == 500
    for bad in ("red", "#12345"):
        with pytest.raises(LobbyError):
            lobby.paint_car(token, "pico_city", bad, 0)
    with pytest.raises(LobbyError):
        lobby.paint_car(token, "pico_city", "#ffffff", 9)
