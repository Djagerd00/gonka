# Road Buddies dedicated game server (headless Godot, Linux x86_64, UDP 7777).
# Build from the repository root:
#   docker build -f server/game/Dockerfile -t road-buddies-server .
#   docker run --rm -p 7777:7777/udp road-buddies-server
FROM ubuntu:24.04

ARG GODOT_VERSION=4.3
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates wget unzip libfontconfig1 \
 && rm -rf /var/lib/apt/lists/*
RUN wget -q "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" -O /tmp/godot.zip \
 && unzip -q /tmp/godot.zip -d /tmp/godot \
 && mv "/tmp/godot/Godot_v${GODOT_VERSION}-stable_linux.x86_64" /usr/local/bin/godot \
 && chmod +x /usr/local/bin/godot \
 && rm -rf /tmp/godot /tmp/godot.zip

WORKDIR /app
COPY . /app
# Import once at build time so the global class cache exists.
RUN GODOT=/usr/local/bin/godot bash tools/ci/import.sh

EXPOSE 7777/udp
ENTRYPOINT ["godot", "--headless", "--max-fps", "60", "--path", "/app", "res://server/game/server_main.tscn", "--"]
CMD ["--port=7777"]
