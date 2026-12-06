#!/usr/bin/env bash
# flowkeeper.sh - back up every n8n workflow to a git repository, one JSON file per workflow.
#
# Fetches all workflows through the n8n public API, strips runtime data (staticData, pinData)
# and credential references, writes <folder>/<slug>--<id>.json, removes files of deleted
# workflows, then commits and pushes only when something changed.
#
# Usage: flowkeeper.sh [--env FILE] [--no-push] [--dry-run]
#
# Required environment (or in the --env file, default ./.env):
#   N8N_BASE_URL    e.g. https://n8n.example.com
#   N8N_API_KEY     n8n -> Settings -> n8n API
#   REPO_DIR        local clone of the target repository (created from GIT_REMOTE if missing)
# Optional:
#   GIT_REMOTE      remote URL used to clone REPO_DIR and push
#   GIT_BRANCH      default: main
#   BACKUP_FOLDER   folder inside the repository, default: workflows
#   KEEP_ACTIVE     1 = keep the "active" flag in files (default 1)
#
# Copyright (c) 2026 APPE-CORE - MIT License
set -euo pipefail

ENV_FILE="./.env"; NO_PUSH=0; DRY_RUN=0
while [ $# -gt 0 ]; do
  case "$1" in
    --env) ENV_FILE="$2"; shift ;;
    --no-push) NO_PUSH=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
if [ -f "$ENV_FILE" ]; then set -a; . "$ENV_FILE"; set +a; fi

: "${N8N_BASE_URL:?N8N_BASE_URL is required}"
: "${N8N_API_KEY:?N8N_API_KEY is required}"
: "${REPO_DIR:?REPO_DIR is required}"
GIT_BRANCH="${GIT_BRANCH:-main}"
BACKUP_FOLDER="${BACKUP_FOLDER:-workflows}"
KEEP_ACTIVE="${KEEP_ACTIVE:-1}"
N8N_BASE_URL="${N8N_BASE_URL%/}"

for b in curl jq git iconv; do command -v "$b" >/dev/null || { echo "missing dependency: $b" >&2; exit 2; }; done
log() { echo "$(date '+%F %T') $*"; }

# 1. Repository
if [ ! -d "$REPO_DIR/.git" ]; then
  [ -n "${GIT_REMOTE:-}" ] || { echo "REPO_DIR is not a git repository and GIT_REMOTE is empty" >&2; exit 2; }
  git clone -q "$GIT_REMOTE" "$REPO_DIR"
fi
cd "$REPO_DIR"
git checkout -q "$GIT_BRANCH" 2>/dev/null || git checkout -q -b "$GIT_BRANCH"
if git remote get-url origin >/dev/null 2>&1 && [ "$NO_PUSH" = 0 ]; then
  git pull -q --ff-only origin "$GIT_BRANCH" 2>/dev/null || true
fi

# 2. Fetch all workflows (cursor pagination)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cursor=""; page=0
while :; do
  url="$N8N_BASE_URL/api/v1/workflows?limit=100"
  [ -n "$cursor" ] && url="$url&cursor=$cursor"
  curl -sf -m 60 -H "X-N8N-API-KEY: $N8N_API_KEY" -H "Accept: application/json" "$url" > "$TMP/page$page.json" \
    || { echo "n8n API request failed: $url" >&2; exit 1; }
  cursor=$(jq -r '.nextCursor // empty' "$TMP/page$page.json")
  page=$((page + 1))
  [ -n "$cursor" ] || break
done
jq -s '[.[].data[]]' "$TMP"/page*.json > "$TMP/all.json"
COUNT=$(jq length "$TMP/all.json")
log "fetched $COUNT workflows from n8n"

# 3. Clean and write one file per workflow
[ "$COUNT" -gt 0 ] || { log "n8n returned no workflow, refusing to touch the backup"; exit 1; }

# Same slug rule as the n8n workflow: lowercase ASCII, non-alphanumerics -> "-", max 60 chars
slugify() {
  local s
  s=$(printf '%s' "$1" | iconv -f utf-8 -t ascii//TRANSLIT 2>/dev/null || printf '%s' "$1")
  s=$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//' | cut -c1-60)
  printf '%s' "${s:-workflow}"
}
CLEAN='
  .[] | {
    id, name,
    wf: (
      del(.staticData, .pinData, .shared, .versionId, .activeVersionId, .activeVersion, .triggerCount,
          .createdAt, .updatedAt, .meta, .isArchived)
      | if $keepActive == "1" then . else del(.active) end
      | .tags = ((.tags // []) | map(.name))
      | .nodes = ((.nodes // []) | map(del(.credentials)))
    )
  }'
OUT_DIR="$REPO_DIR/$BACKUP_FOLDER"
NEW_DIR="$TMP/out"; mkdir -p "$NEW_DIR"
jq -c --arg keepActive "$KEEP_ACTIVE" "$CLEAN" "$TMP/all.json" | while IFS= read -r line; do
  f="$(slugify "$(jq -r .name <<<"$line")")--$(jq -r .id <<<"$line").json"
  jq -S .wf <<<"$line" > "$NEW_DIR/$f"
done

if [ "$DRY_RUN" = 1 ]; then
  log "(dry-run) would write $(ls "$NEW_DIR" | wc -l) files to $OUT_DIR:"
  ls "$NEW_DIR" | sed 's/^/    /'
  exit 0
fi

mkdir -p "$OUT_DIR"
find "$OUT_DIR" -maxdepth 1 -name '*.json' -type f -delete     # deleted workflows disappear
cp "$NEW_DIR"/*.json "$OUT_DIR"/ 2>/dev/null || true

# 4. Commit only when something changed
git add -A "$BACKUP_FOLDER"
if git diff --cached --quiet; then
  log "no change"; exit 0
fi
CHANGES=$(git diff --cached --name-status --no-renames | awk '{c[$1]++} END{printf "%d added, %d modified, %d deleted", c["A"], c["M"], c["D"]}')
git -c user.name="${GIT_AUTHOR_NAME:-flowkeeper}" -c user.email="${GIT_AUTHOR_EMAIL:-flowkeeper@localhost}" \
  commit -q -m "n8n backup $(date '+%F %H:%M'): $CHANGES"
log "committed: $CHANGES"
if [ "$NO_PUSH" = 0 ] && git remote get-url origin >/dev/null 2>&1; then
  git push -q origin "$GIT_BRANCH"
  log "pushed to origin/$GIT_BRANCH"
fi
