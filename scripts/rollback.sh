#!/usr/bin/env bash
# rollback.sh — Roll back migrations using golang-migrate.
#
# Runs the matching *.down.sql file for each step reversed.
#
# Usage:
#   ./scripts/rollback.sh        # roll back 1 migration (default)
#   ./scripts/rollback.sh N      # roll back N migrations
#   ./scripts/rollback.sh --all  # roll back all migrations (down to 0)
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

STEPS="${1:-1}"

echo "── golang-migrate: down ─────────────────────────────────────────────────"
echo "   Database: postgres://${POSTGRES_USER}:***@${DB_HOST}:5432/${POSTGRES_DB}"

case "${STEPS}" in
  --all)
    echo "   Rolling back ALL migrations."
    read -rp "   Type 'yes' to confirm: " confirm
    [[ "${confirm}" != "yes" ]] && echo "   Aborted." && exit 0
    migrate_run down -all
    ;;
  *)
    if [[ ! "${STEPS}" =~ ^[0-9]+$ ]]; then
      echo "Usage: $0 [N|--all]"
      exit 1
    fi
    echo "   Rolling back ${STEPS} migration(s)."
    migrate_run down "${STEPS}"
    ;;
esac

echo "── Done ─────────────────────────────────────────────────────────────────"
