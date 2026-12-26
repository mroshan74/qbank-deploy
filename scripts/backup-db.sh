#!/usr/bin/env bash
#
# Back up the database: one compressed archive in the backup folder, a copy in
# the private R2 bucket (backup/db/), the last 7 kept in each.
#
#   ./scripts/backup-db.sh [--local] [--no-upload]
#
#   --local       the local stack's database, not the server's
#   --no-upload   the folder only, nothing sent to the bucket
#
# It only reads the database, and the app keeps running. The archive holds
# personal data (names, mobile numbers, password hashes): the folder is this
# account's alone and the bucket must stay private. The bucket is used when the
# R2_* keys are set. If anything fails, no older backup is removed.
# Getting one back: restore-db.sh. The runbook: README, "Back up the database".

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=scripts/db-common.sh
source scripts/db-common.sh

KEEP=7
stack=server
upload=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --local)     stack=local; shift ;;
    --no-upload) upload=0; shift ;;
    -h|--help)   sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^#\{1,2\} \?//'; exit 0 ;;
    *) fail "Unknown argument '$1'. Try --help." ;;
  esac
done
choose_stack "$stack"

if command -v flock >/dev/null 2>&1; then
  exec 9>>"$BACKUP_DIR/.lock"
  flock -n 9 || fail "Another backup is running."
fi
# What a killed run left behind, half a day old or more.
find "$BACKUP_DIR" -maxdepth 1 -name '*.archive.gz.partial' -mmin +720 -delete

step "Backing up the $STACK database to $BACKUP_DIR"
name="$(in_container db-tools dump "$STACK")" || fail "The backup failed (see above). Nothing was kept, and no older backup was removed."
[[ "$name" =~ $NAME_PATTERN && -s "$BACKUP_DIR/$name" ]] || fail "The backup gave no archive. No older backup was removed."
ok "$name ($(megabytes "$BACKUP_DIR/$name"))"

if (( upload )); then
  step "Copying it to the bucket"
  code=0
  in_container db-store put "$name" "$KEEP" || code=$?
  case "$code" in
    0) ok "In the bucket" ;;
    3) warn "No R2_* keys are set, so this machine holds the only copy. Copy it somewhere else." ;;
    *) fail "The bucket step failed (see above). The new archive is in $BACKUP_DIR, and no older one there was removed." ;;
  esac
else
  warn "Not copied to the bucket (--no-upload)."
fi

# This stack's own database only, and only names this script makes. The names
# sort by time, so the oldest come first.
series="${name%-*-*}"
kept=()
for file in "$BACKUP_DIR/$series"-*.archive.gz; do
  [[ "${file##*/}" =~ ^${series}-${STAMP_PATTERN}\.archive\.gz$ ]] && kept+=("$file")
done
for (( i = 0; i < ${#kept[@]} - KEEP; i++ )); do
  rm -f -- "${kept[i]}"
  echo "  Removed ${kept[i]##*/}, past the last $KEEP."
done
ok "Done"
