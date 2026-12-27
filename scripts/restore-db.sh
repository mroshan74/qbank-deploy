#!/usr/bin/env bash
#
# Put a backup made by backup-db.sh into a database.
#
#   ./scripts/restore-db.sh [--local] --list
#   ./scripts/restore-db.sh [--local] <archive> [--into <database>] [--force]
#
#   --local            the local stack's database server, not the server's
#   --list             the archives in the backup folder and in the bucket
#   --into <database>  another database on the same server; without it, the one
#                      in MONGODB_URI, which the app uses
#   --force            go ahead although the database holds documents
#
# An archive that is not in the folder is fetched from the bucket first. It
# names the target and waits until you type the database's name. Nothing in a
# database is ever deleted or overwritten: --force adds what is missing and
# leaves every document already there as it is, so the result is a mix. To go
# back to a backup exactly, restore into an empty database and point
# MONGODB_URI at it (README, "Restore a backup").

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=scripts/db-common.sh
source scripts/db-common.sh

stack=server; list=0; force=0; into=""; archive=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --local) stack=local; shift ;;
    --list)  list=1; shift ;;
    --force) force=1; shift ;;
    --into)  into="${2:-}"; [[ -n "$into" ]] || fail "--into needs a database name."; shift 2 ;;
    -h|--help) sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^#\{1,2\} \?//'; exit 0 ;;
    -*) fail "Unknown argument '$1'. Try --help." ;;
    *)  [[ -z "$archive" ]] || fail "One archive at a time."; archive="$1"; shift ;;
  esac
done
(( list )) || [[ -n "$archive" ]] || fail "Name an archive, or --list them. Try --help."
given="$archive"
[[ "$given" != */* ]] || given="$(cd "$(dirname "$given")" 2>/dev/null && pwd)/${given##*/}"
choose_stack "$stack"

if (( list )); then
  step "In $BACKUP_DIR"
  found=0
  for file in "$BACKUP_DIR"/*.archive.gz; do
    [[ "${file##*/}" =~ $NAME_PATTERN ]] || continue
    echo "  ${file##*/}  $(megabytes "$file")"; found=1
  done
  (( found )) || echo "  none"
  step "In the bucket"
  code=0
  in_container db-store list || code=$?
  (( code == 0 || code == 3 )) || fail "The bucket could not be read (see above)."
  exit 0
fi

# ── 1. The archive ─────────────────────────────────────────────────────────
name="${archive##*/}"
[[ "$name" =~ $NAME_PATTERN ]] || fail "'$name' is not a name backup-db.sh makes. --list shows them."
if [[ "$given" == */* && ! "$given" -ef "$BACKUP_DIR/$name" ]]; then
  fail "Put the archive in $BACKUP_DIR and give its name alone."
fi
if [[ ! -f "$BACKUP_DIR/$name" ]]; then
  step "Not in $BACKUP_DIR, fetching it from the bucket"
  in_container db-store get "$name" || fail "The archive could not be fetched (see above). Nothing was restored."
fi

# ── 2. The target ──────────────────────────────────────────────────────────
step "Looking at the target"
look="$(in_container db-tools look "$into")" || fail "The target could not be read (see above). Nothing was restored."
field() { sed -n "s/^$1=//p" <<<"$look" | tr -d '\r'; }
host="$(field host)"; database="$(field database)"; live="$(field live)"
documents="$(field documents)"; collections="$(field collections)"
[[ -n "$database" && "$documents" =~ ^[0-9]+$ ]] || fail "The target could not be read. Nothing was restored."

echo
echo "  Archive    $name ($(megabytes "$BACKUP_DIR/$name"))"
echo "  Server     $host ($STACK)"
echo "  Database   $database$([[ "$database" == "$live" ]] && echo ', the one the app uses')"
if (( documents )); then
  echo "  Holds      about $documents documents in $collections collections"
else
  echo "  Holds      nothing"
fi
echo
if (( documents && ! force )); then
  fail "$database is not empty, so nothing was restored. Use an empty database (--into <name>), or --force to add only what is missing."
fi
if (( documents )); then
  warn "--force: every document already there stays as it is, and only missing ones are added. The result is a mix of the two."
fi
if [[ "$database" == "$live" && -n "$("${COMPOSE[@]}" ps -q api 2>/dev/null)" ]]; then
  warn "The api is running on this database. Stop it first, and start it again after."
fi

# ── 3. The confirmation ────────────────────────────────────────────────────
printf 'Type the database name to restore into it: '
answer=""
IFS= read -r answer || true
echo
[[ "${answer%$'\r'}" == "$database" ]] || fail "That is not '$database'. Nothing was restored."

# ── 4. The restore ─────────────────────────────────────────────────────────
step "Restoring into $database"
in_container db-tools restore "$name" "$database" "$force" || fail "The restore did not finish cleanly (see above). $database may hold part of the backup."
ok "Restored into $database"
