"""M9 garage: looks bought once per car then switched for free; repair charges 8 Cr per %."""
import json

import pytest

from db import Database
from service import GameServer, Lobby, LobbyError


@pytest.fixture
def env():
    lobby = Lobby(Database(":memory:"), GameServer("default", "h", 7777), "s", achievements=[])
    token, profile = lobby.create_profile("device-cosm-0001", "Ann")
    with lobby.db.tx() as c:
        d = json.loads(c.execute("SELECT data FROM profiles WHERE id = ?", (profile["id"],)).fetchone()["data"])
        d["credits"] = 5000
        c.execute("UPDATE profiles SET data = ? WHERE id = ?", (json.dumps(d), profile["id"]))
    return lobby, token


def test_buy_once_then_switch_free(env):
    lobby, token = env
    p = lobby.cosmetic_car(token, "pico_city", "spoiler", "wing")
    assert p["credits"] == 5000 - 1200 and p["cars"][0]["fit"]["spoiler"] == "wing"
    p = lobby.cosmetic_car(token, "pico_city", "spoiler", "")
    assert p["credits"] == 3800 and p["cars"][0]["fit"]["spoiler"] == ""
    p = lobby.cosmetic_car(token, "pico_city", "spoiler", "wing")
    assert p["credits"] == 3800, "owned: no second charge"
    p = lobby.cosmetic_car(token, "pico_city", "neon", "cyan")
    assert p["credits"] == 2300 and set(p["cars"][0]["cosmetics"]) == {"spoiler:wing", "neon:cyan"}


def test_bad_items_and_money(env):
    lobby, token = env
    for slot, value in [("spoiler", "rocket"), ("horn", "x")]:
        with pytest.raises(LobbyError) as e:
            lobby.cosmetic_car(token, "pico_city", slot, value)
        assert e.value.code == "bad_cosmetic"
    with pytest.raises(LobbyError) as e:
        lobby.cosmetic_car(token, "vela_sedan", "kit", "sport")
    assert e.value.code == "car_not_owned"
    lobby.cosmetic_car(token, "pico_city", "kit", "sport")  # 3000 left
    lobby.cosmetic_car(token, "pico_city", "neon", "lime")  # 1500 left
    lobby.cosmetic_car(token, "pico_city", "decal", "number")  # 1000 left
    with pytest.raises(LobbyError) as e:
        lobby.cosmetic_car(token, "pico_city", "neon", "orange")
    assert e.value.code == "not_enough_credits"


def test_repair(env):
    lobby, token = env
    p = lobby.repair_car(token, "pico_city", 40)
    assert p["credits"] == 5000 - 40 * 8 and p["cars"][0]["damage"] == 0
    for bad in (0, 101):
        with pytest.raises(LobbyError):
            lobby.repair_car(token, "pico_city", bad)
