# Road Buddies lobby (FastAPI + SQLite). Build from server/lobby:
#   docker build -t road-buddies-lobby .
FROM python:3.11-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY config.py db.py service.py main.py catalog.json achievements.json ./
ENV RB_DB_PATH=/data/lobby.sqlite3
VOLUME ["/data"]
EXPOSE 8080
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8080", "--proxy-headers"]
