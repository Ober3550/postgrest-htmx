#!/usr/bin/env bash
# init.sh — One-time project setup.
#
# Run this once after cloning. It installs system dependencies,
# creates your .env, and applies migrations + templates so the project
# is ready to start with ./start.sh.
#
# Usage:
#   ./init.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Colours ───────────────────────────────────────────────────────────────────

BOLD='\033[1m'; RESET='\033[0m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; RED='\033[0;31m'
step() { echo -e "\n${BOLD}▶  ${1}${RESET}"; }
ok()   { echo -e "   ${GREEN}✓${RESET}  ${1}"; }
warn() { echo -e "   ${YELLOW}⚠${RESET}  ${1}"; }
die()  { echo -e "   ${RED}✗${RESET}  ${1}"; exit 1; }

echo -e "${BOLD}PostgREST + HTMX — first-time setup${RESET}"

# ── 1. Detect OS ──────────────────────────────────────────────────────────────

step "Detecting platform"
OS="$(uname -s)"
case "${OS}" in
  Darwin) ok "macOS" ;;
  Linux)  ok "Linux" ;;
  *)      die "Unsupported OS: ${OS}" ;;
esac

# ── 2. Check / install dependencies ──────────────────────────────────────────

step "Checking dependencies"

need_brew() {
  if ! command -v brew &>/dev/null; then
    warn "Homebrew not found — installing..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi
}

# Docker — cannot be auto-installed safely
if ! command -v docker &>/dev/null; then
  die "Docker is not installed. Install Docker Desktop: https://www.docker.com/products/docker-desktop"
fi
ok "docker $(docker --version | head -1)"

if ! docker compose version &>/dev/null 2>&1; then
  die "Docker Compose v2 not available. Update Docker Desktop or install the compose plugin."
fi
ok "docker compose $(docker compose version --short)"

# psql — needed by load-templates.sh
if ! command -v psql &>/dev/null; then
  warn "psql not found — installing..."
  case "${OS}" in
    Darwin)
      need_brew
      brew install libpq
      brew link --force libpq
      ;;
    Linux)
      if command -v apt-get &>/dev/null; then
        sudo apt-get install -y postgresql-client
      elif command -v dnf &>/dev/null; then
        sudo dnf install -y postgresql
      else
        die "Cannot auto-install psql. Install postgresql-client for your distro then re-run."
      fi
      ;;
  esac
  ok "psql installed"
else
  ok "psql $(psql --version | head -1)"
fi

# fswatch / inotifywait — needed for ./start.sh --watch
case "${OS}" in
  Darwin)
    if ! command -v fswatch &>/dev/null; then
      warn "fswatch not found — installing (needed for hot reload)..."
      need_brew && brew install fswatch
      ok "fswatch installed"
    else
      ok "fswatch $(fswatch --version 2>&1 | head -1)"
    fi
    ;;
  Linux)
    if ! command -v inotifywait &>/dev/null; then
      warn "inotifywait not found — installing inotify-tools..."
      if command -v apt-get &>/dev/null; then
        sudo apt-get install -y inotify-tools
      elif command -v dnf &>/dev/null; then
        sudo dnf install -y inotify-tools
      else
        die "Cannot auto-install inotify-tools. Install it for your distro then re-run."
      fi
      ok "inotifywait installed"
    else
      ok "inotifywait found"
    fi
    ;;
esac

# ── 3. Environment file ───────────────────────────────────────────────────────

step "Environment"
if [[ ! -f "${SCRIPT_DIR}/.env" ]]; then
  # Generate secure random values for secrets (|| true suppresses SIGPIPE from head -c)
  # Use only alphanumeric chars to avoid sed replacement metacharacters (&, \, |)
  _pg_pass="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24 || true)"
  _auth_pass="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24 || true)"
  _jwt_secret="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 48 || true)"
  _admin_pass="$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 16 || true)"

  sed \
    -e "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=${_pg_pass}|" \
    -e "s|^AUTHENTICATOR_PASSWORD=.*|AUTHENTICATOR_PASSWORD=${_auth_pass}|" \
    -e "s|^JWT_SECRET=.*|JWT_SECRET=${_jwt_secret}|" \
    -e "s|^ADMIN_PASSWORD=.*|ADMIN_PASSWORD=${_admin_pass}|" \
    "${SCRIPT_DIR}/.env.example" > "${SCRIPT_DIR}/.env"

  ok ".env created with generated secrets"
else
  ok ".env exists"
fi

set -a; source "${SCRIPT_DIR}/.env"; set +a

# ── 4. Start services temporarily to run migrations ──────────────────────────

step "Starting services for initial migration"
docker compose --project-directory "${SCRIPT_DIR}" up -d postgres postgrest nginx swagger
ok "Services started"

# ── 5. Wait for database ──────────────────────────────────────────────────────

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

# ── 6. Migrations ─────────────────────────────────────────────────────────────

step "Running migrations"
"${SCRIPT_DIR}/scripts/migrate.sh"

# ── 6b. Sync authenticator password ──────────────────────────────────────────
# Migration 001 creates the authenticator role with a placeholder password.
# Update it to match the generated AUTHENTICATOR_PASSWORD from .env.

step "Syncing authenticator role password"
DATABASE_URL="${DATABASE_URL:-postgres://${POSTGRES_USER}:${POSTGRES_PASSWORD:-postgres}@localhost:5432/${POSTGRES_DB}}"
psql "${DATABASE_URL}" --no-psqlrc -v ON_ERROR_STOP=1 \
  -c "ALTER ROLE authenticator PASSWORD '${AUTHENTICATOR_PASSWORD}';" > /dev/null
ok "authenticator password updated"

# ── 6c. Sync JWT secret in DB ─────────────────────────────────────────────────
# Migration 003 sets a placeholder JWT secret. Update it to match .env.

step "Syncing JWT secret in database"
psql "${DATABASE_URL}" --no-psqlrc -v ON_ERROR_STOP=1 \
  -c "ALTER DATABASE ${POSTGRES_DB} SET app.jwt_secret TO '${JWT_SECRET}';" > /dev/null
ok "JWT secret updated"

# ── 7. Load templates ─────────────────────────────────────────────────────────

step "Loading HTML templates"
"${SCRIPT_DIR}/scripts/load-templates.sh"

# ── 8. Reload PostgREST schema cache ─────────────────────────────────────────

step "Reloading PostgREST schema cache"
DATABASE_URL="${DATABASE_URL:-postgres://${POSTGRES_USER}:${POSTGRES_PASSWORD:-postgres}@localhost:5432/${POSTGRES_DB}}"
psql "${DATABASE_URL}" --no-psqlrc -c "NOTIFY pgrst, 'reload schema';" > /dev/null
ok "Schema cache reloaded"

# ── 9. Seed default admin user ────────────────────────────────────────────────

step "Seeding default admin user"
ADMIN_EMAIL="${ADMIN_EMAIL:-admin@example.com}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-admin1234}"

DATABASE_URL="${DATABASE_URL:-postgres://${POSTGRES_USER}:${POSTGRES_PASSWORD:-postgres}@localhost:5432/${POSTGRES_DB}}"

EXISTING=$(psql "${DATABASE_URL}" --no-psqlrc -t -A \
  -c "SELECT count(*) FROM private.users WHERE email = lower('${ADMIN_EMAIL}');" 2>/dev/null || echo "0")

if [[ "${EXISTING}" == "0" ]]; then
  psql "${DATABASE_URL}" --no-psqlrc -v ON_ERROR_STOP=1 \
    -c "SELECT api.auth_register('${ADMIN_EMAIL}', '${ADMIN_PASSWORD}');" > /dev/null
  ok "Admin user created: ${ADMIN_EMAIL} / ${ADMIN_PASSWORD}"
  warn "Change this password immediately via api.change_password() in production."
else
  ok "Admin user already exists: ${ADMIN_EMAIL}"
fi

psql "${DATABASE_URL}" --no-psqlrc -v ON_ERROR_STOP=1 \
  -c "UPDATE private.users SET is_admin = true WHERE email = lower('${ADMIN_EMAIL}');" > /dev/null
ok "Admin flag set for: ${ADMIN_EMAIL}"

# ── Done ──────────────────────────────────────────────────────────────────────

echo ""
echo -e "${BOLD}Setup complete!${RESET}"
echo ""
echo -e "  Admin email    ${BOLD}${ADMIN_EMAIL}${RESET}"
echo -e "  Admin password ${BOLD}${ADMIN_PASSWORD}${RESET}"
echo ""
echo    "  Run  ./start.sh         to launch with hot reload"
echo    "  Run  docker compose down  to stop services"
