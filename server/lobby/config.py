"""Lobby configuration from environment variables."""
from __future__ import annotations

import os
from dataclasses import dataclass


@dataclass
class Config:
    db_path: str = "lobby.sqlite3"
    # Shared secret between game servers and the lobby (header X-Server-Secret).
    server_secret: str = "dev-secret-change-me"
    # Game server given to clients when no game server has sent a heartbeat yet.
    game_host: str = "127.0.0.1"
    game_port: int = 7777

    @classmethod
    def from_env(cls) -> "Config":
        return cls(
            db_path=os.environ.get("RB_DB_PATH", cls.db_path),
            server_secret=os.environ.get("RB_SERVER_SECRET", cls.server_secret),
            game_host=os.environ.get("RB_GAME_HOST", cls.game_host),
            game_port=int(os.environ.get("RB_GAME_PORT", cls.game_port)),
        )
