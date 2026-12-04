"""Achievements and reputation levels (GDD §10.3, §10.4, M8): unlocked by the lobby
from profile stats, paid once, reported in the reward answer and the profile;
reputation paints need reputation level 3."""
import json

import pytest

from db import Database
from service import REP_TYPES, GameServer, Lobby, LobbyError, load_achievements, rep_level, stat_values


@pytest.fixture
def env():
    lobby = Lobby(Database(":memory:"), GameServer("default", "h", 7777), "s")
    token, profile = lobby.create_profile("device-ach-00001", "Ann")
    return lobby, token, profile["id"]


def _run(lobby, pid, n, **kw):
    return lobby.apply_reward(pid, kw.pop("mission", "coastal_rally_01"), f"run-{n}:{pid}", kw.pop("credits", 300),
                              kw.pop("xp", 50), kw.pop("rep", {"rally": 30}), "R:1", True, 60_000, 1.0, **kw)


def test_at_least_twenty_achievements_with_known_stats():
    defs = load_achievements()
    assert len(defs) >= 20
    known = set(stat_values({"stats": {"by_mode": {}}, "cars": [], "reputation": {}}))
    modes = {"sprint", "checkpoint_rally", "delivery", "circuit", "offroad", "time_attack", "convoy", "rescue"}
    for a in defs:
        stat = a["stat"]
        assert stat in known or (stat.startswith("missions:") and stat[9:] in modes), stat


def test_reputation_levels():
    assert [rep_level(p) for p in (0, 99, 100, 299, 300, 700, 1500, 2999, 3000, 99999)] == [0, 0, 1, 1, 2, 3, 4, 4, 5, 5]


def test_first_mission_pays_once(env):
    lobby, token, pid = env
    r = _run(lobby, pid, 1, mode="checkpoint_rally", quality=0.95, party=2)
    assert r["achievements"] == ["first_mission", "perfect_run"]
    assert r["profile"]["credits"] == 300 + 150 + 300
    again = _run(lobby, pid, 1, mode="checkpoint_rally")  # same nonce: stored answer
    assert again["duplicate"] is True
    r2 = _run(lobby, pid, 2, mode="checkpoint_rally", quality=0.5)
    assert r2["achievements"] == []
    p = lobby.get_profile(token)
    assert p["achievements"] == ["first_mission", "perfect_run"]
    assert p["stat_values"]["missions:checkpoint_rally"] == 2 and p["stat_values"]["perfect"] == 1


def test_mode_counters_party_and_reputation(env):
    lobby, token, pid = env
    unlocked = []
    for n in range(5):
        unlocked += _run(lobby, pid, n, mode="sprint", rep={"street": 70}, party=4)["achievements"]
    assert "sprint_5" in unlocked and "full_party" in unlocked
    p = lobby.get_profile(token)
    assert p["reputation"]["street"] == 70 + 35 + 18 + 18 + 18  # anti-farm on the same mission
    assert p["reputation_levels"]["street"] == 1
    assert set(p["reputation_levels"]) == set(REP_TYPES)


def test_garage_achievements_and_reputation_paint(env):
    lobby, token, pid = env
    with lobby.db.tx() as c:
        row = c.execute("SELECT data FROM profiles WHERE id = ?", (pid,)).fetchone()
    data = json.loads(row["data"])
    data["credits"] = 100_000
    data["level"] = 10
    with lobby.db.tx() as c:
        c.execute("UPDATE profiles SET data = ? WHERE id = ?", (json.dumps(data), pid))
    out = lobby.paint_car(token, "pico_city", "#3a86d8", 0)
    assert "painter" in out["new_achievements"] and "level_10" in out["new_achievements"]
    lobby.buy_car(token, "vela_sedan")
    out = lobby.buy_car(token, "kestrel_gt")
    assert "garage_3" in out["new_achievements"]
    for lv in range(1, 6):
        out = lobby.tune_car(token, "pico_city", "engine", lv)
    assert "tuned_max" in out["new_achievements"]
    street = lobby.catalog["rep_paints"]["street"]
    with pytest.raises(LobbyError) as e:
        lobby.paint_car(token, "pico_city", street, 0)
    assert e.value.code == "reputation_too_low"
    with lobby.db.tx() as c:
        d = json.loads(c.execute("SELECT data FROM profiles WHERE id = ?", (pid,)).fetchone()["data"])
        d["reputation"] = {"street": 700}
        c.execute("UPDATE profiles SET data = ? WHERE id = ?", (json.dumps(d), pid))
    out = lobby.paint_car(token, "pico_city", street, 0)
    assert out["cars"][0]["paint"] == street and "rep_any_3" in out["new_achievements"]
