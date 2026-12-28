#!/usr/bin/env bash
set -euo pipefail

# EventHub Week 1 setup script (plain Linux / WSL2 Ubuntu, no Docker).
# Safe to re-run: preserves existing .env, only seeds an empty events table,
# and only deploys static files + Nginx config from this repository.

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_ROOT="/var/www/eventhub"
NGINX_SRC="$REPO_DIR/nginx/eventhub.conf"
NGINX_AVAIL="/etc/nginx/sites-available/eventhub"
NGINX_ENABLED="/etc/nginx/sites-enabled/eventhub"
VENV_DIR="$REPO_DIR/.venv"
API_PORT=8080

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cat <<'EOF'
Usage: ./setup.sh [--nginx-only]

Sets up EventHub Week 1 on Ubuntu / WSL2:
  1. Ensures PostgreSQL, Redis, Nginx, curl, and git are installed and running
  2. Creates .env from .env.example if missing (never overwrites existing .env)
  3. Ensures the PostgreSQL eventhub user, database, schema, and seed data exist
  4. Creates .venv (Python 3.12 via uv) and installs API, worker, and dev dependencies
  5. Copies frontend/ to /var/www/eventhub and enables nginx/eventhub.conf
  6. Starts FastAPI (port 8080) and the Redis worker if not already running
  7. Verifies http://localhost:8080/ready and http://localhost/api/health

Options:
  --nginx-only   Only deploy frontend/ to /var/www/eventhub and configure/reload Nginx
  -h, --help     Show this help message
EOF
  exit 0
fi

log() {
  printf '\n==> %s\n' "$1"
}

deploy_nginx() {
  log "Deploying static frontend to $WEB_ROOT"
  sudo mkdir -p "$WEB_ROOT"
  sudo cp "$REPO_DIR"/frontend/* "$WEB_ROOT/"
  sudo chown -R root:www-data "$WEB_ROOT"
  sudo chmod 755 "$WEB_ROOT"
  sudo chmod 644 "$WEB_ROOT"/*

  log "Installing Nginx site configuration ($NGINX_AVAIL)"
  sudo cp "$NGINX_SRC" "$NGINX_AVAIL"
  sudo ln -sfn "$NGINX_AVAIL" "$NGINX_ENABLED"
  sudo rm -f /etc/nginx/sites-enabled/default

  log "Validating and reloading Nginx"
  sudo nginx -t
  sudo systemctl enable --now nginx
  sudo systemctl reload nginx
}

if [[ "${1:-}" == "--nginx-only" ]]; then
  deploy_nginx
  log "Testing Nginx acceptance endpoint"
  curl -fsS http://localhost/api/health
  echo
  exit 0
fi

cd "$REPO_DIR"

log "Checking required system packages"
MISSING_PKGS=()
for cmd_pkg in "psql:postgresql" "redis-cli:redis-server" "nginx:nginx" "curl:curl" "git:git"; do
  cmd="${cmd_pkg%%:*}"
  pkg="${cmd_pkg##*:}"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    MISSING_PKGS+=("$pkg")
  fi
done
if (( ${#MISSING_PKGS[@]} > 0 )); then
  sudo apt-get update
  sudo apt-get install -y "${MISSING_PKGS[@]}"
else
  echo "All required system packages are already installed."
fi

log "Starting core system services (postgresql, redis-server, nginx)"
sudo systemctl enable --now postgresql redis-server nginx
redis-cli ping

log "Checking .env file"
if [[ ! -f "$REPO_DIR/.env" ]]; then
  cp "$REPO_DIR/.env.example" "$REPO_DIR/.env"
  echo "Created .env from .env.example."
  echo "IMPORTANT: Edit .env and set a real DB_PASSWORD (wrap it in single quotes if it contains special characters like \$), then re-run ./setup.sh."
  exit 1
fi

# Read .env literally via Python (avoids bash expanding $ in unquoted passwords).
read_env_value() {
  python3 - "$REPO_DIR/.env" "$1" <<'PY'
import pathlib, sys
path, key = pathlib.Path(sys.argv[1]), sys.argv[2]
for line in path.read_text().splitlines():
    stripped = line.strip()
    if not stripped or stripped.startswith("#") or "=" not in stripped:
        continue
    k, v = stripped.split("=", 1)
    if k.strip() == key:
        v = v.strip()
        if len(v) >= 2 and v[0] == v[-1] and v[0] in ("'", '"'):
            v = v[1:-1]
        print(v, end="")
        break
PY
}

DB_NAME="$(read_env_value DB_NAME)"
DB_USER="$(read_env_value DB_USER)"
DB_PASSWORD="$(read_env_value DB_PASSWORD)"
DB_HOST="$(read_env_value DB_HOST)"
DB_PORT="$(read_env_value DB_PORT)"

if [[ -z "$DB_PASSWORD" || "$DB_PASSWORD" == "changeme" ]]; then
  echo "Please replace the placeholder DB_PASSWORD in .env before running ./setup.sh."
  exit 1
fi

log "Ensuring PostgreSQL role, database, schema, and seed data"
if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = '$DB_USER'" | grep -q 1; then
  sudo -u postgres psql -v ON_ERROR_STOP=1 -v user="$DB_USER" -v pass="$DB_PASSWORD" <<'SQL'
CREATE ROLE :"user" WITH LOGIN PASSWORD :'pass';
SQL
fi

if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname = '$DB_NAME'" | grep -q 1; then
  sudo -u postgres createdb -O "$DB_USER" "$DB_NAME"
fi

env PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$REPO_DIR/db/schema.sql" >/dev/null

EVENT_COUNT="$(env PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -tAc "SELECT count(*) FROM events;")"
if [[ "$EVENT_COUNT" == "0" ]]; then
  env PGPASSWORD="$DB_PASSWORD" psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 -f "$REPO_DIR/db/seed.sql" >/dev/null
  echo "Loaded sample events from db/seed.sql."
else
  echo "Database already has $EVENT_COUNT events; skipping seed.sql."
fi

log "Checking uv and Python 3.12 virtual environment"
if ! command -v uv >/dev/null 2>&1; then
  if [[ -x "$HOME/.local/bin/uv" ]]; then
    export PATH="$HOME/.local/bin:$PATH"
  else
    curl -LsSf https://astral.sh/uv/install.sh | sh
    export PATH="$HOME/.local/bin:$PATH"
  fi
fi

if [[ ! -d "$VENV_DIR" ]]; then
  uv venv --python 3.12 "$VENV_DIR"
fi

uv pip install --python "$VENV_DIR/bin/python" -r "$REPO_DIR/api/requirements.txt" -r "$REPO_DIR/worker/requirements.txt" -r "$REPO_DIR/api/requirements-dev.txt"

deploy_nginx

log "Starting FastAPI backend and Redis worker (if not already running)"
if ! curl -fsS "http://127.0.0.1:${API_PORT}/health" >/dev/null 2>&1; then
  "$VENV_DIR/bin/python" - "$REPO_DIR" "$API_PORT" <<'PY'
import os, pathlib, subprocess, sys
repo = pathlib.Path(sys.argv[1])
port = sys.argv[2]
env = os.environ.copy()
for line in (repo / ".env").read_text().splitlines():
    s = line.strip()
    if not s or s.startswith("#") or "=" not in s:
        continue
    k, v = s.split("=", 1)
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in ("'", '"'):
        v = v[1:-1]
    env[k.strip()] = v
env["PYTHONUNBUFFERED"] = "1"
log = open(repo / "api.log", "ab")
p = subprocess.Popen(
    [str(repo / ".venv/bin/uvicorn"), "app.main:app", "--app-dir", "api", "--host", "0.0.0.0", "--port", port],
    cwd=repo,
    env=env,
    stdin=subprocess.DEVNULL,
    stdout=log,
    stderr=subprocess.STDOUT,
    start_new_session=True,
)
print(f"Started API (PID {p.pid}) -> api.log")
PY
  sleep 2
else
  echo "FastAPI API is already running on port $API_PORT."
fi

if ! pgrep -f "worker/worker.py" >/dev/null 2>&1; then
  "$VENV_DIR/bin/python" - "$REPO_DIR" <<'PY'
import os, pathlib, subprocess, sys
repo = pathlib.Path(sys.argv[1])
env = os.environ.copy()
for line in (repo / ".env").read_text().splitlines():
    s = line.strip()
    if not s or s.startswith("#") or "=" not in s:
        continue
    k, v = s.split("=", 1)
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in ("'", '"'):
        v = v[1:-1]
    env[k.strip()] = v
env["PYTHONUNBUFFERED"] = "1"
log = open(repo / "worker.log", "ab")
p = subprocess.Popen(
    [str(repo / ".venv/bin/python"), "-u", "worker/worker.py"],
    cwd=repo,
    env=env,
    stdin=subprocess.DEVNULL,
    stdout=log,
    stderr=subprocess.STDOUT,
    start_new_session=True,
)
print(f"Started worker (PID {p.pid}) -> worker.log")
PY
else
  echo "Redis worker is already running."
fi

log "Running verification checks"
curl -fsS "http://127.0.0.1:${API_PORT}/ready"; echo
curl -fsS "http://localhost/api/health"; echo
curl -fsS -o /dev/null -w "Frontend HTTP %{http_code}\n" http://localhost/

log "Done! Open http://localhost in your browser."
