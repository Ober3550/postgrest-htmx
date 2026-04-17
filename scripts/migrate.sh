#!/usr/bin/env bash
# migrate.sh — Apply pending SQL migrations using golang-migrate.
#
# Thin wrapper around the migrate/migrate Docker image (included in
# docker-compose.yml under the 'tools' profile).
#
# Usage:
#   ./scripts/migrate.sh              # apply all pending migrations
#   ./scripts/migrate.sh N            # apply exactly N migrations
#   ./scripts/migrate.sh --version    # print current schema version
#   ./scripts/migrate.sh --force V    # force-set version without running SQL
#
# Requires: docker, docker compose, running 'postgres' service.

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

echo "── golang-migrate: up ───────────────────────────────────────────────────"
echo "   Database: postgres://${POSTGRES_USER}:***@${DB_HOST}:5432/${POSTGRES_DB}"

# If the schema_migrations table shows a dirty version, reset it so 'up' can proceed.
DIRTY=$(docker compose --project-directory "${REPO_ROOT}" \
  exec -T postgres psql -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -t -A \
  -c "SELECT dirty FROM schema_migrations LIMIT 1;" 2>/dev/null || echo "")
if [[ "${DIRTY}" == "t" ]]; then
  DIRTY_VERSION=$(docker compose --project-directory "${REPO_ROOT}" \
    exec -T postgres psql -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -t -A \
    -c "SELECT version FROM schema_migrations LIMIT 1;" 2>/dev/null || echo "")
  echo "   Dirty migration detected (version ${DIRTY_VERSION}), resetting to $((DIRTY_VERSION - 1))..."
  migrate_run force "$((DIRTY_VERSION - 1))"
fi

case "${1:-}" in
  --version)
    migrate_run version
    ;;
  --force)
    [[ -z "${2:-}" ]] && echo "Usage: $0 --force VERSION" && exit 1
    migrate_run force "${2}"
    ;;
  "")
    migrate_run up
    ;;
  *)
    if [[ "${1}" =~ ^[0-9]+$ ]]; then
      migrate_run up "${1}"
    else
      echo "Unknown argument: ${1}"
      echo "Usage: $0 [N|--version|--force VERSION]"
      exit 1
    fi
    ;;
esac

echo "── Done ─────────────────────────────────────────────────────────────────"
