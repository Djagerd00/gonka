"""Road Buddies lobby service (GDD §3, §13.1, appendix B).

Run:  uvicorn main:app --host 0.0.0.0 --port 8080   (from server/lobby)
Env:  RB_DB_PATH, RB_SERVER_SECRET, RB_GAME_HOST, RB_GAME_PORT  (see config.py)
"""
from __future__ import annotations

import time

from fastapi import Depends, FastAPI, Header, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from config import Config
from db import Database
from service import GameServer, Lobby, LobbyError

VERSION = "4"  # 4 = M9: cosmetics, repair; 3 = M8: achievements, reputation levels; 2 = M3: rewards


class ProfileIn(BaseModel):
    device_id: str = Field(min_length=1, max_length=64)
    nickname: str | None = Field(default=None, max_length=64)


class RoomCreateIn(BaseModel):
    car_id: str = Field(default="pico_city", max_length=32)


class RoomJoinIn(BaseModel):
    code: str = Field(min_length=1, max_length=16)
    car_id: str | None = Field(default=None, max_length=32)


class VerifyIn(BaseModel):
    join_ticket: str = Field(min_length=1, max_length=128)


class HeartbeatRoom(BaseModel):
    code: str
    players: int = 0


class CarIn(BaseModel):
    car_id: str = Field(min_length=1, max_length=32)


class TuneIn(BaseModel):
    car_id: str = Field(min_length=1, max_length=32)
    part: str = Field(min_length=1, max_length=20)
    value: int | float | str


class CosmeticIn(BaseModel):
    car_id: str = Field(min_length=1, max_length=32)
    slot: str = Field(min_length=1, max_length=16)
    value: str = Field(default="", max_length=16)


class RepairIn(BaseModel):
    car_id: str = Field(min_length=1, max_length=32)
    damage: int = Field(ge=0, le=100)


class PaintIn(BaseModel):
    car_id: str = Field(min_length=1, max_length=32)
    color: str = Field(min_length=7, max_length=7)
    rims: int = Field(default=0, ge=0, le=16)


class OwnsIn(BaseModel):
    profile_id: str = Field(min_length=1, max_length=64)
    car_id: str = Field(min_length=1, max_length=32)


class RewardIn(BaseModel):
    profile_id: str = Field(min_length=1, max_length=64)
    mission_id: str = Field(min_length=1, max_length=64)
    nonce: str = Field(min_length=8, max_length=200)
    credits: int = Field(ge=0)
    xp: int = Field(ge=0)
    rep: dict[str, int] = {}
    party_id: str = Field(default="", max_length=64)
    completed: bool = False
    time_ms: int = Field(default=0, ge=0)
    km: float = Field(default=0.0, ge=0)
    mode: str = Field(default="", max_length=32)
    quality: float = Field(default=0.0, ge=0, le=1)
    party: int = Field(default=1, ge=1, le=4)


class HeartbeatIn(BaseModel):
    server_id: str = Field(min_length=1, max_length=64)
    host: str = Field(min_length=1, max_length=255)
    port: int = Field(ge=1, le=65535)
    rooms: list[HeartbeatRoom] = []


def create_app(config: Config | None = None) -> FastAPI:
    cfg = config or Config.from_env()
    lobby = Lobby(Database(cfg.db_path), GameServer("default", cfg.game_host, cfg.game_port), cfg.server_secret)
    app = FastAPI(title="Road Buddies Lobby", version=VERSION)
    app.state.lobby = lobby
    app.state.last_cleanup = 0.0

    @app.exception_handler(LobbyError)
    async def _lobby_error(_request: Request, exc: LobbyError) -> JSONResponse:
        return JSONResponse(status_code=exc.status, content={"error": exc.code, "message": exc.message})

    @app.middleware("http")
    async def _periodic_cleanup(request: Request, call_next):
        now = time.time()
        if now - app.state.last_cleanup > 30:
            app.state.last_cleanup = now
            lobby.cleanup()
        return await call_next(request)

    def bearer(authorization: str | None = Header(default=None)) -> str:
        if not authorization or not authorization.lower().startswith("bearer "):
            raise LobbyError(401, "no_token")
        return authorization[7:].strip()

    def server_auth(x_server_secret: str | None = Header(default=None)) -> None:
        lobby.check_secret(x_server_secret)

    @app.get("/v1/health")
    def health() -> dict:
        return {"ok": True, "version": VERSION, **lobby.stats()}

    @app.post("/v1/profile")
    def create_profile(body: ProfileIn) -> dict:
        token, profile = lobby.create_profile(body.device_id, body.nickname)
        return {"profile_token": token, "profile": profile}

    @app.get("/v1/profile")
    def get_profile(token: str = Depends(bearer)) -> dict:
        return lobby.get_profile(token)

    @app.post("/v1/rooms")
    def create_room(body: RoomCreateIn, token: str = Depends(bearer)) -> dict:
        return lobby.create_room(token, body.car_id)

    @app.post("/v1/rooms/join")
    def join_room(body: RoomJoinIn, token: str = Depends(bearer)) -> dict:
        return lobby.join_room(token, body.code, body.car_id)

    @app.post("/v1/rooms/{code}/leave")
    def leave_room(code: str, token: str = Depends(bearer)) -> dict:
        lobby.leave_room(token, code)
        return {"ok": True}

    @app.post("/v1/garage/buy")
    def garage_buy(body: CarIn, token: str = Depends(bearer)) -> dict:
        return lobby.buy_car(token, body.car_id)

    @app.post("/v1/garage/sell")
    def garage_sell(body: CarIn, token: str = Depends(bearer)) -> dict:
        return lobby.sell_car(token, body.car_id)

    @app.post("/v1/garage/select")
    def garage_select(body: CarIn, token: str = Depends(bearer)) -> dict:
        return lobby.select_car(token, body.car_id)

    @app.post("/v1/garage/tune")
    def garage_tune(body: TuneIn, token: str = Depends(bearer)) -> dict:
        return lobby.tune_car(token, body.car_id, body.part, body.value)

    @app.post("/v1/garage/paint")
    def garage_paint(body: PaintIn, token: str = Depends(bearer)) -> dict:
        return lobby.paint_car(token, body.car_id, body.color, body.rims)

    @app.post("/v1/garage/cosmetic")
    def garage_cosmetic(body: CosmeticIn, token: str = Depends(bearer)) -> dict:
        return lobby.cosmetic_car(token, body.car_id, body.slot, body.value)

    @app.post("/v1/garage/repair")
    def garage_repair(body: RepairIn, token: str = Depends(bearer)) -> dict:
        return lobby.repair_car(token, body.car_id, body.damage)

    @app.post("/internal/owns", dependencies=[Depends(server_auth)])
    def owns(body: OwnsIn) -> dict:
        return {"owned": lobby.owns_car(body.profile_id, body.car_id)}

    @app.post("/internal/verify", dependencies=[Depends(server_auth)])
    def verify(body: VerifyIn) -> dict:
        return lobby.verify_ticket(body.join_ticket)

    @app.post("/internal/heartbeat", dependencies=[Depends(server_auth)])
    def heartbeat(body: HeartbeatIn) -> dict:
        return lobby.heartbeat(body.server_id, body.host, body.port, [r.model_dump() for r in body.rooms])

    @app.post("/internal/apply_reward", dependencies=[Depends(server_auth)])
    def apply_reward(body: RewardIn) -> dict:
        return lobby.apply_reward(**body.model_dump())

    @app.post("/internal/purchase", dependencies=[Depends(server_auth)])
    def purchase() -> JSONResponse:
        return JSONResponse(status_code=501, content={"error": "not_implemented", "message": "milestone M4/M5"})

    return app


app = create_app()
