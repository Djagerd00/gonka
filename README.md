# ROAD BUDDIES

Кооперативные аркадные покатушки для Android на Godot 4.3+ (GDScript).
Дизайн-документ — [`docs/GDD.md`](docs/GDD.md) (v1.1). Решения — [`docs/DECISIONS.md`](docs/DECISIONS.md), упрощения — [`docs/CUTS.md`](docs/CUTS.md).

**Состояние:** этапы **M0 (каркас)** и **M1 (оффлайн-вождение)**, CI зелёный; ждут проверки на телефоне. Отчёт и что проверить на телефоне — [`docs/reports/M0_M1.md`](docs/reports/M0_M1.md).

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

# 5. Игровой сервер локально (M0: только открывает UDP 7777)
godot --headless --max-fps 60 --path . res://server/game/server_main.tscn -- --port=7777
tools/ci/server_smoke.sh
```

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
server/lobby/       лобби-сервис FastAPI (этап M2)
```

## Правила

- Весь текст интерфейса — через `tr("KEY")` и `data/localization/*.csv`; кириллица в коде запрещена тестом.
- `print()` только в `scripts/core/log.gd`, остальное — `Log.info/warn/error`.
- Новая машина = новый `.tres` в `resources/vehicles/`; числа из таблицы GDD §6.3 проверяет тест.
- Ветка на этап (`m0-skeleton`, `m1-driving`, `m2-online`, …), маленькие коммиты.
