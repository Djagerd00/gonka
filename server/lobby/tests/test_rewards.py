"""apply_reward (GDD §8.3, §10, appendix B): idempotent by nonce, anti-farm, levels,
reputation, stats, validation, and progress surviving a lobby restart."""
import pytest

from db import Database
from service import (
    FARM_WINDOW_SECONDS,
    MAX_REWARD_CREDITS,
    GameServer,
    Lobby,
    LobbyError,
    add_xp,
    farm_factor,
    xp_to_next,
)

SECRET = "s3cret"


class Clock:
    def __init__(self):
        self.t = 2_000_000.0

    def __call__(self):
        return self.t


@pytest.fixture
def env():
    clock = Clock()
    lobby = Lobby(Database(":memory:"), GameServer("default", "game.example", 7777), SECRET, clock=clock, achievements=[])
    token, profile = lobby.create_profile("device-reward-0001", "Ann")
    return lobby, clock, token, profile["id"]


def _reward(lobby, pid, nonce, credits=805, xp=129, completed=True, mission="coast_rally_01", **kw):
    return lobby.apply_reward(pid, mission, nonce, credits, xp, kw.pop("rep", {"rally": 27, "cooperation": 27}),
                              "ROOM01:1", completed, kw.pop("time_ms", 61_000), kw.pop("km", 0.9))


def test_level_formula():
    assert [xp_to_next(level) for level in (1, 2, 3)] == [100, 192, 308]
    assert add_xp(1, 90, 20) == (2, 10, True)
    assert add_xp(1, 0, 100 + 192 + 5) == (3, 5, True)
    assert add_xp(30, 0, 10**6)[0] == 30
    assert [farm_factor(n) for n in range(4)] == [1.0, 0.5, 0.25, 0.25]


def test_reward_is_added_to_the_profile(env):
    lobby, _, token, pid = env
    r = _reward(lobby, pid, "run-1:p:ann")
    assert r["ok"] and not r["duplicate"] and r["farm_factor"] == 1.0
    assert r["applied"] == {"credits": 805, "xp": 129, "rep": {"rally": 27, "cooperation": 27}}
    assert r["level_up"] is True and r["profile"]["level"] == 2 and r["profile"]["xp"] == 29
    p = lobby.get_profile(token)
    assert p["credits"] == 805 and p["level"] == 2 and p["xp"] == 29 and p["xp_next"] == 192
    assert p["reputation"] == {"rally": 27, "cooperation": 27}
    assert p["stats"]["missions"] == 1 and p["stats"]["best_times"]["coast_rally_01"] == 61_000
    assert p["stats"]["km"] == pytest.approx(0.9)


def test_same_nonce_never_pays_twice(env):
    lobby, _, token, pid = env
    first = _reward(lobby, pid, "run-7:p:ann")
    again = _reward(lobby, pid, "run-7:p:ann")
    assert again["duplicate"] is True and again["applied"] == first["applied"]
    assert lobby.get_profile(token)["credits"] == 805
    other, _ = lobby.create_profile("device-reward-0002", "Bob")
    with pytest.raises(LobbyError) as e:
        _reward(lobby, lobby.get_profile(other)["id"], "run-7:p:ann")
    assert e.value.status == 409


def test_anti_farm_halves_then_quarters_then_resets(env):
    lobby, clock, token, pid = env
    factors = []
    for i in range(4):
        factors.append(_reward(lobby, pid, f"farm-{i}", credits=400, xp=80)["farm_factor"])
        clock.t += 60
    assert factors == [1.0, 0.5, 0.25, 0.25]
    assert lobby.get_profile(token)["credits"] == 400 + 200 + 100 + 100
    # Another mission is not affected; failed runs do not count as completions.
    assert _reward(lobby, pid, "other-1", mission="coast_sprint_01")["farm_factor"] == 1.0
    clock.t += FARM_WINDOW_SECONDS + 1
    assert _reward(lobby, pid, "farm-late", credits=400, xp=80)["farm_factor"] == 1.0


def test_failed_run_partial_xp_does_not_count_for_farm(env):
    lobby, _, token, pid = env
    r = _reward(lobby, pid, "fail-1", credits=0, xp=15, completed=False, rep={})
    assert r["applied"] == {"credits": 0, "xp": 15, "rep": {}}
    assert lobby.get_profile(token)["stats"]["missions"] == 0
    assert _reward(lobby, pid, "ok-1")["farm_factor"] == 1.0


def test_validation(env):
    lobby, _, _, pid = env
    bad = [
        dict(credits=-1),
        dict(credits=MAX_REWARD_CREDITS + 1),
        dict(rep={"hacking": 5}),
        dict(rep={"rally": -5}),
        dict(mission="Bad Mission!"),
        dict(km=-1.0),
    ]
    for i, kw in enumerate(bad):
        with pytest.raises(LobbyError) as e:
            _reward(lobby, pid, f"bad-{i}", **kw)
        assert e.value.status == 400, kw
    with pytest.raises(LobbyError) as e:
        _reward(lobby, "no-such-profile", "nope-1")
    assert e.value.status == 404


def test_progress_survives_a_lobby_restart(tmp_path):
    """GDD M3 acceptance: after a restart the progress is still there."""
    path = str(tmp_path / "lobby.sqlite3")
    lobby = Lobby(Database(path), GameServer("default", "h", 7777), SECRET, achievements=[])
    token, profile = lobby.create_profile("device-restart-01", "Ann")
    _reward(lobby, profile["id"], "persist-1")
    lobby.db.close()
    reopened = Lobby(Database(path), GameServer("default", "h", 7777), SECRET, achievements=[])
    token2, p = reopened.create_profile("device-restart-01")
    assert token2 == token
    assert p["credits"] == 805 and p["level"] == 2 and p["reputation"]["rally"] == 27
    # The nonce history survives too: a late retry after the restart pays nothing.
    assert _reward(reopened, profile["id"], "persist-1")["duplicate"] is True
    assert reopened.get_profile(token)["credits"] == 805
