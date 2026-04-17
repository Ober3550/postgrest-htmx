#!/usr/bin/env bash
# reset.sh — Roll back all migrations then re-apply them from scratch.
#
# Uses golang-migrate 'down -all' then 'up' so the process is consistent
# with normal migration workflows.
#
# ⚠  DESTRUCTIVE — all data will be lost. For development use only.
#
# Usage:
#   ./scripts/reset.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Load environment
if [[ -f "${REPO_ROOT}/.env" ]]; then
  set -a; source "${REPO_ROOT}/.env"; set +a
fi

POSTGRES_USER="${POSTGRES_USER:-postgres}"
POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-postgres}"
POSTGRES_DB="${POSTGRES_DB:-app_db}"
DB_HOST="${DB_HOST:-postgres}"

DB_URL="postgres://${POSTGRES_USER}:${POSTGRES_PASSWORD}@${DB_HOST}:5432/${POSTGRES_DB}?sslmode=disable"

migrate_run() {
  docker compose --project-directory "${REPO_ROOT}" \
    run --rm migrate \
    -path /migrations \
    -database "${DB_URL}" \
    "$@"
}

echo "── PostgREST-HTMX Reset (DEV ONLY) ─────────────────────────────────────"
echo "   Database: postgres://${POSTGRES_USER}:***@${DB_HOST}:5432/${POSTGRES_DB}"
echo ""
echo "   ⚠  This will roll back ALL migrations and re-apply them from scratch."
read -rp "   Type 'yes' to confirm: " confirm
[[ "${confirm}" != "yes" ]] && echo "   Aborted." && exit 0

echo ""
echo "   Step 1/3: Rolling back all migrations..."
migrate_run down -all

echo ""
echo "   Step 2/3: Applying all migrations..."
migrate_run up

echo ""
echo "   Step 3/3: Loading templates..."
"${SCRIPT_DIR}/load-templates.sh"

echo ""
echo "── Reset complete ────────────────────────────────────────────────────────"
