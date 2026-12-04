# Lobby API

Заполняется на этапе **M2** (`server/lobby/`, FastAPI + SQLite). Исходный контракт — GDD приложение B:
`POST /v1/profile`, `GET /v1/profile`, `POST /v1/rooms`, `POST /v1/rooms/join`, `POST /v1/rooms/{code}/leave`, `GET /v1/health`,
внутренние `/internal/verify`, `/internal/heartbeat`, `/internal/apply_reward` (идемпотентно по nonce), `/internal/purchase`.
