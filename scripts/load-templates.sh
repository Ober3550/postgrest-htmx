#!/usr/bin/env bash
# load-templates.sh — Sync the templates/ directory into the database.
#
# Walks every .html file under templates/, derives the path key from the
# relative filepath (e.g. templates/pages/index.html → "pages/index"), and
# upserts it into private.templates via private.upsert_template().
#
# Usage:
#   ./scripts/load-templates.sh            # one-shot load all templates
#   ./scripts/load-templates.sh --watch    # watch for changes and hot-reload
#   ./scripts/load-templates.sh --dry-run  # print what would be loaded, no DB writes
#
# Watch mode requires fswatch (macOS: brew install fswatch) or
# inotifywait (Linux: apt install inotify-tools).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TEMPLATES_DIR="${REPO_ROOT}/templates"

# ── Load environment ──────────────────────────────────────────────────────────

if [[ -f "${REPO_ROOT}/.env" ]]; then
  # shellcheck disable=SC1091
  set -a; source "${REPO_ROOT}/.env"; set +a
fi

DATABASE_URL="${DATABASE_URL:-postgres://postgres:postgres@localhost:5432/app_db}"
DRY_RUN=false
WATCH=false

for arg in "$@"; do
  [[ "${arg}" == "--dry-run" ]] && DRY_RUN=true
  [[ "${arg}" == "--watch"   ]] && WATCH=true
done

# ── Helpers ───────────────────────────────────────────────────────────────────

upsert_file() {
  local file="${1}"
  local rel path_key content

  # Only process .html files inside TEMPLATES_DIR
  [[ "${file}" != *.html ]] && return
  [[ "${file}" != "${TEMPLATES_DIR}"/* ]] && return

  rel="${file#"${TEMPLATES_DIR}/"}"
  path_key="${rel%.html}"

  echo "   → ${path_key}  ($(date '+%H:%M:%S'))"

  if [[ "${DRY_RUN}" == "true" ]]; then
    return
  fi

  # Escape single quotes for SQL literal ('' is the standard SQL escape)
  content="$(sed "s/'/''/g" "${file}")"

  psql "${DATABASE_URL}" --no-psqlrc -v ON_ERROR_STOP=1 -c \
    "SELECT private.upsert_template('${path_key}', '${content}');" \
    > /dev/null

  # Write a new token so nginx can signal connected browsers to reload
  date +%s > "${REPO_ROOT}/nginx/reload/token"
}

load_all() {
  local count=0
  while IFS= read -r -d '' file; do
    upsert_file "${file}"
    count=$((count + 1))
  done < <(find "${TEMPLATES_DIR}" -type f -name '*.html' -print0 | sort -z)
  echo ""
  echo "   Loaded ${count} template(s)."
}

# ── Main ──────────────────────────────────────────────────────────────────────

echo "── Load Templates ────────────────────────────────────────────────────────"
echo "   Database : ${DATABASE_URL//:*@/://***@}"
echo "   Source   : ${TEMPLATES_DIR}"
[[ "${DRY_RUN}" == "true" ]] && echo "   Mode     : DRY RUN (no DB writes)"
[[ "${WATCH}"   == "true" ]] && echo "   Mode     : WATCH (hot reload on change)"
echo "─────────────────────────────────────────────────────────────────────────"

# Initial full load
load_all

if [[ "${WATCH}" == "false" ]]; then
  echo "── Done ──────────────────────────────────────────────────────────────────"
  exit 0
fi

# ── Watch mode ────────────────────────────────────────────────────────────────

echo "   Watching ${TEMPLATES_DIR} for changes. Press Ctrl-C to stop."
echo ""

if command -v fswatch &>/dev/null; then
  # macOS / cross-platform: fswatch
  # -r  recursive
  # -e  exclude non-html files
  # --event Updated --event Created --event Renamed — fire on write/create/rename
  fswatch --recursive \
          --event Updated --event Created --event Renamed \
          --include '\.html$' --exclude '.*' \
          "${TEMPLATES_DIR}" | while IFS= read -r changed_file; do
    upsert_file "${changed_file}"
  done

elif command -v inotifywait &>/dev/null; then
  # Linux: inotify-tools
  inotifywait --monitor --recursive \
              --event close_write --event moved_to \
              --format '%w%f' \
              "${TEMPLATES_DIR}" | while IFS= read -r changed_file; do
    upsert_file "${changed_file}"
  done

else
  echo "   ⚠  Neither fswatch nor inotifywait found."
  echo "   Install one to enable watch mode:"
  echo "     macOS : brew install fswatch"
  echo "     Linux : apt install inotify-tools"
  exit 1
fi

