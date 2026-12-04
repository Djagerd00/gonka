# Lobby API v1

В M3 профиль (`GET /v1/profile`, `POST /v1/profile`) дополнительно отдаёт `xp_next` — сколько опыта нужно до следующего уровня (GDD §10.1).

Сервис: `server/lobby/` (FastAPI + SQLite, `uvicorn main:app`). Контракт — GDD приложение B. Ошибки возвращаются как `{"error": "<code>", "message": "..."}`.

## Для клиента

Авторизация — заголовок `Authorization: Bearer <profile_token>`.

| Метод | Путь | Тело | Ответ |
|---|---|---|---|
| POST | `/v1/profile` | `{device_id, nickname?}` | `{profile_token, profile}`. Повторный вызов с тем же device_id возвращает тот же токен; ник обновляется |
| GET | `/v1/profile` | — | profile (GDD §10.5: level, xp, credits, cars[], reputation, achievements, stats, schema_version) |
| POST | `/v1/rooms` | `{car_id}` | `{code, host, port, join_ticket}` |
| POST | `/v1/rooms/join` | `{code, car_id?}` | `{code, host, port, join_ticket}`. Код без учёта регистра |
| POST | `/v1/rooms/{code}/leave` | — | `{ok}` |
| GET | `/v1/health` | — | `{ok, version, rooms, profiles, servers}` |

Коды ошибок: `bad_device_id` 400, `bad_car_id` 400, `no_token` / `bad_token` 401, `car_not_owned` 403, `room_not_found` 404, `room_full` 409, `servers_full` / `no_free_code` 503.

Правила:
- Код комнаты — 6 символов из `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (без O/0/I/1).
- В комнате до 4 участников; участник может войти повторно и в полную комнату (реконнект).
- Машина должна быть в профиле игрока (стартовая — `pico_city`).
- Билет действует, пока существует комната (до 24 ч), поэтому работает и для реконнекта.
- Комнаты без игроков дольше 10 минут удаляются вместе с билетами.

## Для игровых серверов

Авторизация — заголовок `X-Server-Secret: <RB_SERVER_SECRET>`.

| Метод | Путь | Тело | Ответ |
|---|---|---|---|
| POST | `/internal/verify` | `{join_ticket}` | `{profile_id, nickname, room_code, car_id}` или 403 `bad_ticket` |
| POST | `/internal/heartbeat` | `{server_id, host, port, rooms: [{code, players}]}` | `{ok, active_rooms}`. Каждые 10 с; комнаты с игроками продлеваются |
| POST | `/internal/apply_reward` | `{profile_id, mission_id, nonce, credits, xp, rep: {тип: n}, party_id, completed, time_ms, km}` | `{ok, duplicate, farm_factor, applied: {credits, xp, rep}, level_up, profile: {level, xp, xp_next, credits}}`. Идемпотентно по `nonce` (повтор возвращает тот же ответ, 409 — nonce чужого профиля). Анти-фарм: успешные прохождения того же задания этим профилем за 30 мин → ×0.5, затем ×0.25. Пределы за одну награду: 50 000 Cr, 20 000 XP, 5 000 репутации; типы репутации: street, rally, offroad, delivery, cooperation. 404 `unknown_profile` |
| POST | `/internal/purchase` | — | 501, этапы M4/M5 |

Новая комната назначается наименее загруженному серверу, который присылал heartbeat за последние 30 с (не больше 8 комнат на сервер). Если таких нет — серверу по умолчанию из `RB_GAME_HOST` / `RB_GAME_PORT`.

## Конфигурация

| Переменная | По умолчанию | Смысл |
|---|---|---|
| `RB_DB_PATH` | `lobby.sqlite3` | файл SQLite |
| `RB_SERVER_SECRET` | `dev-secret-change-me` | общий секрет с игровыми серверами |
| `RB_GAME_HOST` / `RB_GAME_PORT` | `127.0.0.1` / `7777` | сервер по умолчанию (до первого heartbeat) |

Развёртывание — `deploy/README.md`.
