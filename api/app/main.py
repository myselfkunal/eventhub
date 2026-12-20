import json
import logging
import time

from fastapi import FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest
from pydantic import BaseModel, EmailStr

from . import cache, config, db

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("eventhub-api")

app = FastAPI(title="EventHub API", version="1.0.0")

REQUESTS = Counter(
    "eventhub_http_requests_total", "HTTP requests", ["method", "path", "status"]
)
LATENCY = Histogram(
    "eventhub_http_request_duration_seconds", "HTTP request latency", ["method", "path"]
)
REGISTRATIONS = Counter("eventhub_registrations_total", "Successful registrations")


class Registration(BaseModel):
    name: str
    email: EmailStr


@app.middleware("http")
async def metrics_middleware(request: Request, call_next):
    start = time.perf_counter()
    response = await call_next(request)
    route = request.scope.get("route")
    path = route.path if route else "unmatched"
    LATENCY.labels(request.method, path).observe(time.perf_counter() - start)
    REQUESTS.labels(request.method, path, str(response.status_code)).inc()
    return response


@app.get("/health")
@app.get("/api/health")
def health():
    return {"status": "ok"}


@app.get("/ready")
def ready():
    checks = {}
    try:
        with db.get_conn() as conn:
            conn.execute("SELECT 1")
        checks["database"] = "ok"
    except Exception as exc:
        log.error("database check failed: %s", exc)
        checks["database"] = "down"
    try:
        cache.client.ping()
        checks["redis"] = "ok"
    except Exception as exc:
        log.error("redis check failed: %s", exc)
        checks["redis"] = "down"
    if "down" in checks.values():
        raise HTTPException(status_code=503, detail=checks)
    return checks


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/api/events")
def list_events():
    with db.get_conn() as conn:
        events = conn.execute(
            "SELECT id, title, description, venue, starts_at, capacity "
            "FROM events ORDER BY starts_at"
        ).fetchall()
    for event in events:
        event["registered"] = registered_count(event["id"])
    return events


@app.get("/api/events/{event_id}")
def get_event(event_id: int):
    with db.get_conn() as conn:
        event = conn.execute(
            "SELECT id, title, description, venue, starts_at, capacity "
            "FROM events WHERE id = %s",
            (event_id,),
        ).fetchone()
    if not event:
        raise HTTPException(status_code=404, detail="event not found")
    event["registered"] = registered_count(event_id)
    return event


@app.post("/api/events/{event_id}/register", status_code=201)
def register(event_id: int, body: Registration):
    with db.get_conn() as conn:
        event = conn.execute(
            "SELECT id, title, capacity FROM events WHERE id = %s", (event_id,)
        ).fetchone()
        if not event:
            raise HTTPException(status_code=404, detail="event not found")
        taken = conn.execute(
            "SELECT count(*) AS n FROM registrations WHERE event_id = %s", (event_id,)
        ).fetchone()["n"]
        if taken >= event["capacity"]:
            raise HTTPException(status_code=409, detail="event is full")
        exists = conn.execute(
            "SELECT 1 FROM registrations WHERE event_id = %s AND email = %s",
            (event_id, body.email),
        ).fetchone()
        if exists:
            raise HTTPException(status_code=409, detail="already registered")
        conn.execute(
            "INSERT INTO registrations (event_id, name, email) VALUES (%s, %s, %s)",
            (event_id, body.name, body.email),
        )

    cache.client.delete(cache.seats_key(event_id))
    job = {"email": body.email, "name": body.name, "event": event["title"]}
    cache.client.rpush(cache.EMAIL_QUEUE, json.dumps(job))
    REGISTRATIONS.inc()
    log.info("registered %s for event %s", body.email, event_id)
    return {"message": "registered", "event_id": event_id}


def registered_count(event_id: int) -> int:
    key = cache.seats_key(event_id)
    try:
        cached = cache.client.get(key)
        if cached is not None:
            return int(cached)
    except Exception as exc:
        log.warning("redis unavailable, reading count from database: %s", exc)
    with db.get_conn() as conn:
        count = conn.execute(
            "SELECT count(*) AS n FROM registrations WHERE event_id = %s", (event_id,)
        ).fetchone()["n"]
    try:
        cache.client.set(key, count, ex=60)
    except Exception:
        pass
    return count
