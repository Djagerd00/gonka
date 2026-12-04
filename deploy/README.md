# Запуск сервера на VPS (M2)

Нужен Linux-VPS с Docker (1 vCPU, 1 ГБ RAM достаточно для 8 комнат) и открытыми портами **8080/tcp** (или 80/443 для HTTPS) и **7777/udp**.

```bash
git clone https://github.com/Djagerd00/gonka && cd gonka/deploy
cp .env.example .env
nano .env            # RB_SERVER_SECRET — длинная случайная строка, RB_PUBLIC_HOST — IP или домен VPS
docker compose up -d --build
curl http://localhost:8080/v1/health     # {"ok":true,...}
```

В игре: **Настройки → Для разработчика → Адрес лобби** = `http://<IP VPS>:8080`. Затем **Онлайн → Создать комнату** на одном телефоне и **Войти по коду** на втором.

## HTTPS (рекомендуется GDD)

Направьте домен на VPS, впишите его в `RB_LOBBY_DOMAIN` и запустите с профилем:

```bash
docker compose --profile https up -d --build
```

Caddy сам получит сертификат. Адрес лобби в игре: `https://<домен>`.

## Без VPS

- **Одна Wi-Fi сеть:** на первом телефоне «Онлайн → Создать на этом телефоне», на втором — ввести показанный IP и «Подключиться».
- **Компьютер в той же сети:** `godot --headless --max-fps 60 --path . res://server/game/server_main.tscn` и подключаться с телефонов по IP компьютера.

## Логи и обновление

```bash
docker compose logs -f game      # подключения, комнаты, нарушения
docker compose logs -f lobby
git pull && docker compose up -d --build
```

База лобби — том `lobby-data` (SQLite). Перезапуск контейнеров её не стирает.
