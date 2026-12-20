# EventHub

A small club event registration app. Over the 8-week GFG KIIT Cloud & DevOps program you will take it from running by hand on Linux to running on Kubernetes, shipping through CI/CD, living on AWS or Azure, and monitored.

The app is already written. Your job is to run it, package it, deploy it and keep it alive.

## Architecture

```mermaid
flowchart LR
    U[Browser] --> N[Nginx<br>frontend + reverse proxy]
    N -- /api --> A[API<br>FastAPI]
    A --> P[(PostgreSQL)]
    A --> R[(Redis)]
    A -- email job --> R
    R -- email job --> W[Worker]
```

| Part | Folder | What it does |
| --- | --- | --- |
| Frontend | `frontend/` | Static HTML/JS page that lists events and registers people. Calls the API at `/api` |
| API | `api/` | FastAPI service on port 8080. Stores events and registrations in Postgres, caches seat counts in Redis, queues confirmation emails |
| Database | `db/` | `schema.sql` creates the tables, `seed.sql` adds sample events |
| Cache and queue | (Redis) | Seat count cache and the `email_jobs` queue |
| Worker | `worker/` | Reads jobs from Redis and "sends" confirmation emails (it only logs them) |

## API endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `/health` and `/api/health` | Is the API process up? (no dependencies checked) |
| GET | `/ready` | Are Postgres and Redis reachable? Returns 503 if not |
| GET | `/metrics` | Prometheus metrics |
| GET | `/api/events` | List events with registration counts |
| GET | `/api/events/{id}` | One event |
| POST | `/api/events/{id}/register` | Register with `{"name": "...", "email": "..."}` |

## Configuration

All settings come from environment variables. Copy `.env.example` to `.env` and fill it in. Never commit `.env`.

| Variable | Default | Used by |
| --- | --- | --- |
| `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD` | `localhost`, `5432`, `eventhub`, `eventhub`, empty | API |
| `REDIS_HOST`, `REDIS_PORT` | `localhost`, `6379` | API, worker |
| `APP_ENV` | `development` | API |

## Week 1: run it the hard way, on plain Linux

No Docker this week. You run every part by hand on Ubuntu (or WSL2), so next week you feel exactly what pain Docker removes.

What you need to get working, in this order:

1. **PostgreSQL:** install it, create a user and database called `eventhub`, then load `db/schema.sql` and `db/seed.sql`
2. **Redis:** install it and check `redis-cli ping` returns `PONG`
3. **API:** create a Python virtual environment in `api/`, install `requirements.txt`, export the env vars, and start it:
   ```bash
   uvicorn app.main:app --host 0.0.0.0 --port 8080
   ```
   Check `curl localhost:8080/ready` shows both dependencies as `ok`
4. **Worker:** same idea in `worker/`, then `python worker.py`. Register for an event and watch its log
5. **Nginx:** write your own site config that serves `frontend/` and forwards `/api/` to the API on port 8080

**Done when**

- [ ] `curl localhost/api/health` returns `{"status":"ok"}` through Nginx (port 80, not 8080)
- [ ] Opening `http://localhost` in a browser lists the events, and registering works
- [ ] The worker logs a confirmation email for your registration
- [ ] `RUNBOOK.md` in your fork lets a teammate repeat all of this without asking you anything

Run the API tests with:

```bash
cd api
pip install -r requirements-dev.txt
pytest
```

## How to work in this repo

1. Fork this repo to your own GitHub account
2. Make one branch per phase: `phase-1`, `phase-2`, and so on
3. Submit each week's take-home as a pull request in your fork, and share the link
4. Log every real problem in `LEARNINGS.md`

## Rules for using AI

- Try for 15 minutes on your own before asking AI
- Ask AI "why", not "write this for me"
- Type your first Dockerfile and first YAML of each phase yourself
- Do not keep a line you cannot explain. I will ask.
