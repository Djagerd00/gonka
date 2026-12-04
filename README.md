# ROAD BUDDIES

Кооперативные аркадные покатушки для Android на Godot 4.3+ (GDScript).
Дизайн-документ — [`docs/GDD.md`](docs/GDD.md) (v1.1). Решения — [`docs/DECISIONS.md`](docs/DECISIONS.md), упрощения — [`docs/CUTS.md`](docs/CUTS.md).

**Состояние:** этапы M0–M9 написаны (каждый — своя ветка `mN-…`, CI зелёный); ждут проверки на телефонах по [`docs/QA_CHECKLIST.md`](docs/QA_CHECKLIST.md). Отчёты — [`docs/reports/`](docs/reports/).

## Что нужно

| Инструмент | Версия | Зачем |
|---|---|---|
| Godot | 4.3-stable (или новее 4.x) | редактор, тесты, экспорт |
| Шаблоны экспорта Godot | той же версии | сборка APK |
| JDK | 17 | Android-экспорт |
| Android SDK | build-tools 34+ | Android-экспорт |
| Python | 3.11+ и `pytest` | эталонные модели в `tools/sim` |
| Docker | любой свежий | образ игрового сервера |

## Быстрый старт

```bash
# 1. Один раз: импорт проекта (создаёт .godot/ и кэш классов)
GODOT=/путь/к/godot tools/ci/import.sh

# 2. Запуск клиента на ПК (клавиатура: WASD/стрелки, Shift — нитро, Space — ручник,
#    R — на дорогу, Esc — пауза, F3 — FPS). Мышь эмулирует касание.
godot --path .

# 3. Все автотесты (headless, симулированное время)
GODOT=/путь/к/godot tools/ci/run_tests.sh
GODOT=/путь/к/godot tools/ci/run_tests.sh --only=vehicle     # выборочно

# 4. Эталонные Python-модели физики и трассы
python -m pytest -q tools/sim

# 5. Игровой сервер локально (без лобби принимает прямые подключения, комната "LAN")
godot --headless --max-fps 60 --path . res://server/game/server_main.tscn -- --port=7777
tools/ci/server_smoke.sh

# 6. Лобби (FastAPI) и сквозной тест лобби + сервер + 2 клиента
pip install -r server/lobby/requirements-dev.txt
(cd server/lobby && python -m pytest -q tests && uvicorn main:app --port 8080)
GODOT=/путь/к/godot tools/ci/net_e2e.sh
```

## Онлайн на двух телефонах

- **Одна Wi-Fi сеть, без сервера:** телефон A — «Онлайн → Создать на этом телефоне», телефон B — ввести показанный IP → «Подключиться».
- **Через интернет:** поднять лобби и игровой сервер на VPS (`deploy/README.md`, `docker compose up -d`), в игре «Настройки → Для разработчика → Адрес лобби», затем «Создать комнату» / «Войти по коду».
- Протокол — [`docs/PROTOCOL.md`](docs/PROTOCOL.md), API лобби — [`docs/API.md`](docs/API.md).

## Регион, гараж (M4–M6)

- «Свободная езда» и онлайн открывают регион из трёх зон: побережье, лес, горы (`data/maps/region.json`, генератор `tools/maps/gen_region.py`; старая карта зоны A — `coastal.json`).
- Гараж — из главного меню или на синей площадке в городке; покупки через лобби (`/v1/garage/*`, цены — `server/lobby/catalog.json`).
- Карта — в паузе; мини-карта — в HUD.

## Живой мир, прогрессия (M7–M8)

- Трафик (`data/traffic.json`) и соперники в кольцевых гонках — `scripts/npc/`. Сервер шлёт только задержки трафика.
- Достижения (`data/achievements.json` = `server/lobby/achievements.json`) и репутация считает лобби; экран «Достижения» в главном меню.
- Музыка, звуки зон и сигналы заданий синтезируются (`scripts/audio/`), без файлов звуков.
- Подсказки новичку в первой поездке, редактор расположения кнопок — в настройках.
- M9: «Погоня дронов» (Survival Drive), события мира, повреждения и ремонт, слипстрим, косметика (спойлеры, наклейки, обвес, неон), вид с капота. Скриншоты — [`docs/media/`](docs/media/).

## Задания (M3)

- В мире светятся круги старта: оранжевый — «Береговое ралли» (2–4 игрока, каждая 3-я точка парная), бирюзовый — «Береговой спринт» (1–4). Все игроки комнаты встают в круг и останавливаются → отсчёт → старт с решётки.
- Награды (кредиты, опыт, репутация) считает сервер по GDD §8.3 и сохраняет лобби; уровень и кредиты видны в главном меню. Без лобби (Wi-Fi) награда показывается, но не сохраняется.
- Новое задание = новый файл в `data/missions/` (формат — приложение A GDD; точки можно задавать расстоянием по дороге).
- Ручные проверки — `docs/QA_CHECKLIST.md`, раздел M3; отчёт — `docs/reports/M3.md`.

## Сборка APK

Проще всего — GitHub Actions: workflow **build-apk** запускается на пуш в `main` и ветки `m*`
(или вручную) и кладёт `road_buddies-debug.apk` в артефакты. Локально:

1. Установить шаблоны экспорта 4.3 (Editor → Manage Export Templates).
2. В Editor Settings → Export → Android указать Android SDK, JDK 17 и debug keystore.
3. `godot --headless --path . --export-debug "Android" build/android/road_buddies-debug.apk`

Пресет: arm64-v8a, ландшафт, разрешение INTERNET. Сборка из шаблона (без Gradle), поэтому minSdk — 21 (по умолчанию Godot 4.3); см. `DECISIONS.md`.

## Docker-образ сервера

```bash
docker build -f server/game/Dockerfile -t road-buddies-server .
docker run --rm -p 7777:7777/udp road-buddies-server
```

## Структура

```
scripts/core/       автозагрузки (Events, Settings, I18n, Game) и общие классы (Log, InputSetup, ...)
scripts/vehicles/   raycast-машина, модель двигателя, ввод, камера, звук
scripts/world/      сборка мира из data/maps/*.json, окружение зоны
scripts/ui/         меню, HUD, тач-управление, пауза, настройки
tools/              генераторы: дороги, рельеф, машины, декор; ci/ — скрипты CI; sim/ — эталонные модели
resources/vehicles/ VehicleDef (.tres) — новая машина = новый файл
data/               карты, сцепление, шины, профили качества, локализация (ru.csv, en.csv)
tests/              headless-тесты (run_all.gd)
server/game/        точка входа выделенного сервера + Dockerfile
server/lobby/       лобби-сервис FastAPI + SQLite, pytest, Dockerfile
scripts/multiplayer/ протокол, комнаты, сервер, клиент, интерполяция, синхронизация машин
scripts/missions/   задания (сервер): Mission, Sprint, Checkpoint Rally, MissionDirector, MissionDef
scripts/economy/    формулы наград и анти-фарм (GDD §8.3); scripts/progression/ — уровни
scripts/npc/        трафик (план + сервер + отображение) и NPC-соперники (M7)
scripts/audio/      процедурная музыка, окружение, звуковые сигналы (M8)
data/missions/      определения заданий (.json)
deploy/             docker-compose для VPS (лобби + игровой сервер + HTTPS через Caddy)
```

## Правила

- Весь текст интерфейса — через `tr("KEY")` и `data/localization/*.csv`; кириллица в коде запрещена тестом.
- `print()` только в `scripts/core/log.gd`, остальное — `Log.info/warn/error`.
- Новая машина = новый `.tres` в `resources/vehicles/`; числа из таблицы GDD §6.3 проверяет тест.
- Ветка на этап (`m0-skeleton`, `m1-driving`, `m2-online`, `m3-missions`, …), маленькие коммиты.
