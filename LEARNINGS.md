# LEARNINGS

Every real problem you hit goes here. Newest at the top.

### Week 1: `source .env` silently truncated `DB_PASSWORD` containing `$`

- **Error:** `GET /ready` returned HTTP `503` (`{"detail":{"database":"down","redis":"ok"}}`) and `api.log` showed `FATAL: password authentication failed for user "eventhub"`, even though connecting directly from Python worked.
- **Commands I ran:**
  - Compared `len(DB_PASSWORD)` read directly by Python from `.env` (`10`) against `/proc/<uvicorn_pid>/environ` (`8`).
  - Checked special characters in `.env` safely (without printing the value) and confirmed `dollar True`.
- **Root cause:** `DB_PASSWORD` contained an unquoted `$` character. Loading `.env` with bash `source .env` expanded `$x` as an undefined shell variable (empty string), silently dropping 2 characters from the password. Also, `api/app/config.py` and `worker/worker.py` use `os.getenv()` directly and do not auto-load `.env`.
- **Fix:** Launched `uvicorn` and `worker.py` by loading `.env` literally (without bash variable expansion), and documented using `.venv/bin/dotenv -f .env run -- ...` (or single-quoting `DB_PASSWORD` in `.env`) in `RUNBOOK.md` and `setup.sh`.
- **AI used?** Yes, to investigate why `/ready` returned `503` while direct Python DB access succeeded.

### Week 1: `/health` returned `200 OK` even when PostgreSQL authentication failed

- **Error:** `curl http://localhost:8080/health` returned `{"status":"ok"}` (`200`), while `GET /api/events` crashed with HTTP `500`.
- **Commands I ran:** `curl -w "\nHTTP %{http_code}\n" http://localhost:8080/health` and `http://localhost:8080/ready`.
- **Root cause:** `/health` is a liveness check only — it never connects to PostgreSQL or Redis. `/ready` is the readiness check that runs `SELECT 1` and `PING`.
- **Fix:** Always verify `GET /ready` (not just `/health`) when confirming the backend works after startup.
- **AI used?** Yes, noticed during live verification after starting `uvicorn`.

### Week 1: Nginx `www-data` cannot read `/home/nishtha/eventhub/frontend`

- **Error:** Potential `403 Forbidden` when serving static files directly from `/home/nishtha/eventhub/frontend`.
- **Commands I ran:** `ls -la /home /home/nishtha /home/nishtha/eventhub/frontend`.
- **Root cause:** `/home/nishtha` has permissions `drwxr-x---` (`750`), so the `www-data` user running Nginx worker processes has no execute (`x`) permission to traverse into the directory.
- **Fix:** Copy `frontend/*` to `/var/www/eventhub/` (`root:www-data`, `755` dir, `644` files) via `nginx/eventhub.conf` and `setup.sh` instead of opening permissions on `/home/nishtha`.
- **AI used?** Yes, caught during the Phase 1 permission audit.

### Week 1: Nginx `proxy_pass` trailing slash would strip `/api/`

- **Error:** Default Nginx config returned `404` for `http://localhost/api/health`, and adding a trailing slash to `proxy_pass http://127.0.0.1:8080/;` would strip `/api/` and break `/api/events`.
- **Commands I ran:** Inspected `api/app/main.py`, `frontend/app.js`, and `/etc/nginx/sites-enabled/default`.
- **Root cause:** FastAPI defines routes with the `/api` prefix (`/api/health`, `/api/events`, `/api/events/{event_id}/register`).
- **Fix:** Configured `nginx/eventhub.conf` with `proxy_pass http://127.0.0.1:8080;` (no trailing slash) so `/api/...` reaches FastAPI unchanged.
- **AI used?** Yes, explained why trailing slashes matter in Nginx reverse proxies.

### Week 1: `uv`-managed `.venv` has no `pip`, and `uv` was not on non-interactive `PATH`

- **Error:** `.venv/bin/python -m pip list` failed with `No module named pip`, and `which uv` returned nothing in non-interactive shells.
- **Commands I ran:** `ls -la .venv/bin/` and `ls -la /home/nishtha/.local/bin`.
- **Root cause:** `uv` creates lightweight virtual environments without `pip` and installs itself to `~/.local/bin/uv`.
- **Fix:** Installed `api/requirements-dev.txt` using `/home/nishtha/.local/bin/uv pip install --python .venv/bin/python -r api/requirements-dev.txt`, and documented this in `RUNBOOK.md` and `setup.sh`.
- **AI used?** Yes, diagnosed during test dependency installation.

### Week 1: `sudo` requires interactive authentication for non-interactive shells

- **Error:** `sudo -n true` exited with `sudo: interactive authentication is required`, so automated commands cannot write to `/etc/nginx/` or `/var/www/eventhub/` directly.
- **Commands I ran:** `sudo -n true`.
- **Root cause:** Standard Ubuntu sudo configuration requires typing the user password interactively.
- **Fix:** Committed `nginx/eventhub.conf` and added `./setup.sh --nginx-only` so deploying static assets and reloading Nginx is a single reproducible command to run in the Ubuntu terminal.
- **AI used?** Yes, used to avoid guessing or bypassing sudo permissions.

### Week 1: Bare `wsl` command did not resolve Ubuntu path

- **Error:** Running `wsl -e bash -c ...` from Windows returned `wsl: Failed to translate '\\wsl.localhost\Ubuntu\home\nishtha\eventhub'`.
- **Commands I ran:** Re-ran with `wsl -d Ubuntu --cd /home/nishtha/eventhub -- ...`.
- **Root cause:** Default WSL distro was not set to `Ubuntu`.
- **Fix:** Explicitly targeted Ubuntu with `wsl -d Ubuntu --cd /home/nishtha/eventhub -- ...`.
- **AI used?** Yes, diagnosed while running the initial environment audit.

## Template

### Week N: short title of the problem

- **Error:** paste the exact error or symptom
- **Commands I ran:** what you ran to investigate
- **Root cause:** what was actually wrong
- **Fix:** what you changed
- **AI used?** what you asked, and anything it got wrong
