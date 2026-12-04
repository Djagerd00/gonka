"""HTTP layer (FastAPI). Skipped where fastapi/httpx are not installed; runs in CI."""
import pytest

pytest.importorskip("fastapi")
pytest.importorskip("httpx")

from fastapi.testclient import TestClient  # noqa: E402

from config import Config  # noqa: E402
from main import create_app  # noqa: E402

SECRET = "test-secret"


@pytest.fixture
def client():
    app = create_app(Config(db_path=":memory:", server_secret=SECRET, game_host="game.test", game_port=7777))
    with TestClient(app) as c:
        yield c


def _profile(client, device="device-api-0001", nick="Ann"):
    r = client.post("/v1/profile", json={"device_id": device, "nickname": nick})
    assert r.status_code == 200, r.text
    return r.json()["profile_token"]


def test_health(client):
    r = client.get("/v1/health")
    assert r.status_code == 200 and r.json()["ok"] is True


def test_full_room_flow(client):
    a = _profile(client, "device-api-000A", "Ann")
    b = _profile(client, "device-api-000B", "Bob")
    r = client.post("/v1/rooms", json={"car_id": "pico_city"}, headers={"Authorization": f"Bearer {a}"})
    assert r.status_code == 200, r.text
    room = r.json()
    assert room["host"] == "game.test" and room["port"] == 7777
    r = client.post("/v1/rooms/join", json={"code": room["code"]}, headers={"Authorization": f"Bearer {b}"})
    assert r.status_code == 200, r.text
    ticket = r.json()["join_ticket"]
    r = client.post("/internal/verify", json={"join_ticket": ticket}, headers={"X-Server-Secret": SECRET})
    assert r.status_code == 200 and r.json()["nickname"] == "Bob"
    r = client.get("/v1/profile", headers={"Authorization": f"Bearer {b}"})
    assert r.status_code == 200 and r.json()["nickname"] == "Bob"


def test_errors(client):
    assert client.post("/v1/rooms", json={"car_id": "pico_city"}).status_code == 401
    a = _profile(client)
    r = client.post("/v1/rooms/join", json={"code": "AAAAAA"}, headers={"Authorization": f"Bearer {a}"})
    assert r.status_code == 404 and r.json()["error"] == "room_not_found"
    r = client.post("/internal/verify", json={"join_ticket": "x"}, headers={"X-Server-Secret": "wrong"})
    assert r.status_code == 401
    r = client.post("/internal/verify", json={"join_ticket": "x"}, headers={"X-Server-Secret": SECRET})
    assert r.status_code == 403


def test_heartbeat(client):
    r = client.post(
        "/internal/heartbeat",
        json={"server_id": "g1", "host": "10.0.0.5", "port": 7777, "rooms": []},
        headers={"X-Server-Secret": SECRET},
    )
    assert r.status_code == 200 and r.json()["ok"] is True
    a = _profile(client)
    r = client.post("/v1/rooms", json={}, headers={"Authorization": f"Bearer {a}"})
    assert r.status_code == 200 and r.json()["host"] == "10.0.0.5"


def test_apply_reward_over_http(client):
    token = _profile(client, "device-api-00RW", "Ann")
    pid = client.get("/v1/profile", headers={"Authorization": f"Bearer {token}"}).json()["id"]
    body = {"profile_id": pid, "mission_id": "coast_sprint_01", "nonce": "api-run-1:p", "credits": 340, "xp": 68,
            "rep": {"street": 17}, "party_id": "R:1", "completed": True, "time_ms": 40000, "km": 1.2}
    assert client.post("/internal/apply_reward", json=body).status_code == 401
    r = client.post("/internal/apply_reward", json=body, headers={"X-Server-Secret": SECRET})
    assert r.status_code == 200, r.text
    # + 150 Cr for the "first_mission" achievement (GDD §10.4)
    assert r.json()["applied"]["credits"] == 340 and r.json()["profile"]["credits"] == 490
    assert r.json()["achievements"] == ["first_mission"]
    again = client.post("/internal/apply_reward", json=body, headers={"X-Server-Secret": SECRET})
    assert again.status_code == 200 and again.json()["duplicate"] is True
    p = client.get("/v1/profile", headers={"Authorization": f"Bearer {token}"}).json()
    assert p["credits"] == 490 and p["xp"] == 68 and p["xp_next"] == 100
    assert p["achievements"] == ["first_mission"] and p["stat_values"]["missions"] == 1
    assert p["reputation_levels"]["street"] == 0
    bad = dict(body, nonce="api-run-2:p", credits=-5)
    assert client.post("/internal/apply_reward", json=bad, headers={"X-Server-Secret": SECRET}).status_code == 422
