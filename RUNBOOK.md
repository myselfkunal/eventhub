# EventHub — Week 1 Runbook (Plain Linux / WSL2 Ubuntu)

This runbook lets any teammate reproduce the Week 1 EventHub deployment on Ubuntu (including WSL2) without Docker.

## Architecture

```mermaid
flowchart LR
    U[Browser] --> N["Nginx :80<br/>static frontend + /api proxy"]
    N -- "/" --> F["/var/www/eventhub<br/>(copied from frontend/)"]
    N -- "/api/" --> A["FastAPI (uvicorn) :8080"]
    A --> P["PostgreSQL :5432"]
    A --> R["Redis :6379"]
    A -- "RPUSH email_jobs" --> R
    R -- "BLPOP email_jobs" --> W["worker/worker.py"]
```

### Actual API endpoints

Defined in `api/app/main.py`:

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/health`, `/api/health` | Liveness check (`{"status":"ok"}`); does **not** check DB/Redis |
| `GET` | `/ready` | Readiness check; verifies PostgreSQL (`SELECT 1`) and Redis (`PING`), returns `503` if either is down |
| `GET` | `/metrics` | Prometheus metrics (`eventhub_http_requests_total`, `eventhub_http_request_duration_seconds`, `eventhub_registrations_total`) |
| `GET` | `/api/events` | List all events ordered by `starts_at` with `registered` count (cached in Redis key `event:{id}:registered`, TTL 60s) |
| `GET` | `/api/events/{event_id}` | Single event (`404` if not found) |
| `POST` | `/api/events/{event_id}/register` | Body `{"name":"...","email":"..."}` → `201 {"message":"registered","event_id":...}`, invalidates cache, pushes job to `email_jobs` (`409` if full or duplicate email) |

> **Security note:** Nginx only proxies `/api/` to port `8080`, so `/metrics` and `/ready` stay internal on `localhost:8080`.

---

## Prerequisites

- Ubuntu 22.04/24.04 (or Windows 11 with WSL2 Ubuntu)
- Git configured with SSH access to your GitHub fork
- `sudo` privileges

## Quick Setup (automated)

After cloning the repo and creating `.env` with a strong `DB_PASSWORD`:

```bash
cp .env.example .env
# Edit .env and set DB_PASSWORD (wrap in single quotes if it contains $, #, or spaces)
chmod +x setup.sh
./setup.sh
```

If you only need to deploy the frontend and reload Nginx (because the DB, Redis, and `.venv` are already set up):

```bash
./setup.sh --nginx-only
```

---

## Step-by-Step Manual Setup

### 1. Clone and create your branch

```bash
git clone git@github.com:<your-username>/eventhub.git
cd eventhub
git checkout -b phase-1
```

### 2. Install system packages

```bash
sudo apt-get update
sudo apt-get install -y postgresql redis-server nginx curl git
sudo systemctl enable --now postgresql redis-server nginx
```

Verify Redis responds:

```bash
redis-cli ping
# Expected: PONG
```

### 3. Configure `.env`

```bash
cp .env.example .env
```

Edit `.env` and replace `changeme` with your chosen `DB_PASSWORD`:

```text
DB_HOST=localhost
DB_PORT=5432
DB_NAME=eventhub
DB_USER=eventhub
DB_PASSWORD='<your-password>'
REDIS_HOST=localhost
REDIS_PORT=6379
APP_ENV=development
```

> **Important:**
> - **Never commit `.env`.** It is listed in `.gitignore`.
> - If your password contains `$` (or `#`, spaces, etc.), wrap it in **single quotes** `'...'`. Otherwise, running `source .env` in bash will expand `$x` as a shell variable and silently corrupt the password.
> - `api/app/config.py` and `worker/worker.py` read `os.getenv()` directly — they do **not** auto-load `.env`.

### 4. Set up PostgreSQL database and seed data

```bash
sudo -u postgres psql -c "CREATE USER eventhub WITH LOGIN PASSWORD '<your-password>';"
sudo -u postgres createdb -O eventhub eventhub
```

Load the schema and sample events:

```bash
psql -h localhost -U eventhub -d eventhub -f db/schema.sql
psql -h localhost -U eventhub -d eventhub -f db/seed.sql
```

Verify row counts (expected `4` events, `0` registrations):

```bash
psql -h localhost -U eventhub -d eventhub -c "SELECT count(*) AS events FROM events;"
psql -h localhost -U eventhub -d eventhub -c "SELECT count(*) AS registrations FROM registrations;"
```

### 5. Set up Python 3.12 virtual environment with `uv`

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
export PATH="$HOME/.local/bin:$PATH"

uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python \
  -r api/requirements.txt \
  -r worker/requirements.txt \
  -r api/requirements-dev.txt
```

> **Note:** Virtual environments created by `uv` do not include `pip`. Use `uv pip install --python .venv/bin/python ...` instead of `pip install`.

### 6. Run the automated API tests

```bash
cd api
../.venv/bin/pytest -v
cd ..
```

Expected: `2 passed` (`test_health_returns_ok` and `test_metrics_exposes_request_counter`).

### 7. Start the FastAPI API and Redis worker

Use `.venv/bin/dotenv -f .env run --` so `.env` values are passed literally (safe even if a password contains `$`):

**Terminal 1 — FastAPI API:**

```bash
.venv/bin/dotenv -f .env run -- \
  .venv/bin/uvicorn app.main:app --app-dir api --host 0.0.0.0 --port 8080
```

**Terminal 2 — Redis background worker:**

```bash
.venv/bin/dotenv -f .env run -- \
  .venv/bin/python -u worker/worker.py
```

*(To run them in the background instead, wrap with `nohup ... > api.log 2>&1 &` and `nohup ... > worker.log 2>&1 &`. Both `*.log` files are gitignored.)*

Verify backend readiness before touching Nginx:

```bash
curl http://localhost:8080/health
# Expected: {"status":"ok"}

curl http://localhost:8080/ready
# Expected: {"database":"ok","redis":"ok"}
```

### 8. Deploy frontend and configure Nginx

Why copy `frontend/` to `/var/www/eventhub`? On Ubuntu, `/home/<user>` defaults to `drwxr-x---` (`750`). Nginx workers run as `www-data`, so pointing `root` directly at `/home/<user>/eventhub/frontend` causes **403 Forbidden**. Copying static assets into `/var/www/eventhub` keeps your home directory private.

```bash
sudo mkdir -p /var/www/eventhub
sudo cp frontend/* /var/www/eventhub/
sudo chown -R root:www-data /var/www/eventhub
sudo chmod 755 /var/www/eventhub
sudo chmod 644 /var/www/eventhub/*
```

Install the version-controlled Nginx config from [nginx/eventhub.conf](nginx/eventhub.conf):

```bash
sudo cp nginx/eventhub.conf /etc/nginx/sites-available/eventhub
sudo ln -sfn /etc/nginx/sites-available/eventhub /etc/nginx/sites-enabled/eventhub
sudo rm -f /etc/nginx/sites-enabled/default
sudo nginx -t
sudo systemctl reload nginx
```

> **Watch out for the trailing slash:** FastAPI registers routes with the `/api` prefix (`/api/health`, `/api/events`). Therefore `nginx/eventhub.conf` uses `proxy_pass http://127.0.0.1:8080;` with **no trailing slash**. Adding `/` at the end strips `/api/` and causes `404` errors.

---

## Verification Checklist

Run these checks from Ubuntu:

```bash
# 1. Core services
systemctl is-active postgresql redis-server nginx
redis-cli ping

# 2. Backend directly
curl -i http://localhost:8080/ready

# 3. Week 1 acceptance test (through Nginx on port 80, NOT 8080)
curl -i http://localhost/api/health
# Expected: HTTP 200, {"status":"ok"}

# 4. Frontend and proxied API
curl -s -o /dev/null -w "Frontend: HTTP %{http_code}\n" http://localhost/
curl -s http://localhost/api/events

# 5. Registration + worker end-to-end test
curl -i -X POST http://localhost/api/events/1/register \
  -H "Content-Type: application/json" \
  -d '{"name":"Test User","email":"test@example.com"}'
# Expected: HTTP 201 {"message":"registered","event_id":1}

# 6. Confirm worker logged the simulated email and queue drained
tail -n 10 worker.log
redis-cli LLEN email_jobs
# Expected: 0

# 7. Confirm duplicate registration is rejected
curl -i -X POST http://localhost/api/events/1/register \
  -H "Content-Type: application/json" \
  -d '{"name":"Test User","email":"test@example.com"}'
# Expected: HTTP 409 {"detail":"already registered"}
```

Open `http://localhost` in your Windows browser: you should see the 4 seeded EventHub cards, seat counts (`X / Y registered`), and be able to register via the dialog.

To remove a test registration afterward (and clear its cached seat count):

```bash
psql -h localhost -U eventhub -d eventhub -c "DELETE FROM registrations WHERE email = 'week1-test@example.com';"
redis-cli DEL event:1:registered
```

---

## Troubleshooting

| Symptom | Likely Cause | Fix |
| --- | --- | --- |
| `GET /ready` returns `503` with `"database":"down"` | `.env` not loaded, or `source .env` expanded `$` in `DB_PASSWORD` | Start API with `.venv/bin/dotenv -f .env run -- ...`, or single-quote `DB_PASSWORD` in `.env` |
| `curl http://localhost/api/health` returns `404` | Default Nginx site is still enabled, or `proxy_pass` has a trailing slash | Ensure `/etc/nginx/sites-enabled/default` is removed, `eventhub` is linked, and `proxy_pass http://127.0.0.1:8080;` has no trailing `/` |
| `curl http://localhost/api/health` returns `502 Bad Gateway` | Nginx cannot reach FastAPI on port `8080` | Check `ss -tlnp \| grep 8080` and `tail api.log`; start `uvicorn` |
| `http://localhost/` returns `403 Forbidden` | Nginx (`www-data`) cannot traverse `/home/<user>` (`750`) | Run `./setup.sh --nginx-only` to copy files to `/var/www/eventhub` with `755`/`644` permissions |
| Worker never logs emails | Worker isn't running or Redis isn't reachable | Check `pgrep -af worker.py`, `redis-cli ping`, and `tail worker.log` |
| `No module named pip` in `.venv` | `.venv` was created with `uv` | Run `uv pip install --python .venv/bin/python -r ...` |
| `wsl` from Windows fails to translate path | Default WSL distro isn't Ubuntu | Run `wsl -d Ubuntu --cd /home/nishtha/eventhub -- <cmd>` |

## Stopping Background Processes

```bash
pkill -f "uvicorn app.main:app"
pkill -f "worker/worker.py"
```
