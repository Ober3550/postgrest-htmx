#!/usr/bin/env bash
# start.sh — Start the platform for day-to-day development.
#
# Assumes ./init.sh has already been run (dependencies installed, .env exists,
# migrations applied). On each invocation it:
#
#   1. Starts Docker Compose services (postgres, postgrest, swagger)
#   2. Waits for the database to be ready
#   3. Applies any pending migrations (safe no-op if up to date)
#   4. Loads all templates once, then watches for changes (hot reload)
#
# Usage:
#   ./start.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Colours ───────────────────────────────────────────────────────────────────

BOLD='\033[1m'; RESET='\033[0m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; RED='\033[0;31m'
step() { echo -e "\n${BOLD}▶  ${1}${RESET}"; }
ok()   { echo -e "   ${GREEN}✓${RESET}  ${1}"; }
warn() { echo -e "   ${YELLOW}⚠${RESET}  ${1}"; }
die()  { echo -e "   ${RED}✗${RESET}  ${1}"; exit 1; }

echo -e "${BOLD}PostgREST + HTMX — start${RESET}"

# ── Guard: .env must exist ────────────────────────────────────────────────────

if [[ ! -f "${SCRIPT_DIR}/.env" ]]; then
  die ".env not found. Run ./init.sh first."
fi
set -a; source "${SCRIPT_DIR}/.env"; set +a

if [[ "${JWT_SECRET:-}" == "super-secret-jwt-token-change-me-32chars" ]]; then
  warn "JWT_SECRET is still the default placeholder — change it in .env."
fi

# ── 1. Start services ─────────────────────────────────────────────────────────

step "Starting services (postgres, postgrest, nginx, swagger)"
docker compose --project-directory "${SCRIPT_DIR}" up -d postgres postgrest nginx swagger
ok "Services started"

# ── 2. Wait for database ──────────────────────────────────────────────────────

step "Waiting for database"
POSTGRES_USER="${POSTGRES_USER:-postgres}"
POSTGRES_DB="${POSTGRES_DB:-app_db}"
RETRIES=30
for i in $(seq 1 "${RETRIES}"); do
  if docker compose --project-directory "${SCRIPT_DIR}" \
      exec -T postgres pg_isready -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" &>/dev/null; then
    ok "Database ready"
    break
  fi
  [[ "${i}" -eq "${RETRIES}" ]] && die "Database did not become ready after ${RETRIES}s."
  sleep 1
done

# ── 3. Apply any pending migrations ──────────────────────────────────────────

step "Migrations"
"${SCRIPT_DIR}/scripts/migrate.sh"

# ── 4. Print URLs, then start template watcher ───────────────────────────────

echo ""
echo -e "${BOLD}Ready${RESET}"
echo ""
echo    "  App       http://localhost:3000"
echo    "  PostgREST http://localhost:3333"
echo    "  Swagger   http://localhost:8080"
echo    "  DB        localhost:5432"
echo ""
echo    "  Watching templates/ — saving a file hot-reloads it"
echo    "  Stop: Ctrl-C  then  docker compose down"
echo ""

LIVE_RELOAD=false
for arg in "$@"; do
  [[ "${arg}" == "--live-reload" ]] && LIVE_RELOAD=true
done

# Write dev.js — polling script when --live-reload is set, empty otherwise
mkdir -p "${SCRIPT_DIR}/nginx/reload"
if [[ "${LIVE_RELOAD}" == "true" ]]; then
  cat > "${SCRIPT_DIR}/nginx/reload/dev.js" <<'EOF'
(function () {
  var last = null;
  setInterval(function () {
    fetch('/_reload?_=' + Date.now())
      .then(function (r) { return r.text(); })
      .then(function (t) {
        if (last === null) { last = t; return; }
        if (t.trim() !== last.trim()) { location.reload(); }
      })
      .catch(function () {});
  }, 1000);
})();
EOF
  ok "Live reload enabled (polling /_reload)"
else
  echo -n > "${SCRIPT_DIR}/nginx/reload/dev.js"
fi

# Trap Ctrl-C so we print a clean exit message instead of a stack trace
trap 'echo -e "\n${YELLOW}Stopped watching. Services are still running.${RESET}"; echo "Stop them with: docker compose down"; exit 0' INT

step "Loading templates + starting hot-reload watcher (Ctrl-C to stop)"
"${SCRIPT_DIR}/scripts/load-templates.sh" --watch
