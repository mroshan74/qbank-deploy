# shellcheck shell=bash
# What backup-db.sh and restore-db.sh share: which stack, the folder the
# archives are in, and the two one-off containers that do the work. Sourced,
# never run.

BLUE='\033[0;34m'; GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; NC='\033[0m'
step()  { echo -e "${BLUE}==> $*${NC}"; }
ok()    { echo -e "${GREEN}✓ $*${NC}"; }
warn()  { echo -e "${YELLOW}! $*${NC}"; }
fail()  { echo -e "${RED}✗ $*${NC}" >&2; exit 1; }

# The only names these scripts make, and so the only ones they ever remove:
# <server|local>-<database>-<UTC date>-<UTC time>Z.archive.gz
STAMP_PATTERN='[0-9]{8}-[0-9]{6}Z'
NAME_PATTERN="^(server|local)-[A-Za-z0-9_-]+-${STAMP_PATTERN}\.archive\.gz\$"

# A setting as compose reads it: the shell's, then .env.local's (the local
# stack only), then .env's.
setting() {
  local key="$1" file value
  if [[ -n "${!key:-}" ]]; then printf '%s' "${!key}"; return; fi
  for file in $ENV_FILES; do
    [[ -f "$file" ]] || continue
    value="$(sed -n "s/^${key}=//p" "$file" | tail -1 | tr -d '\r' | sed "s/^[\"']//; s/[\"']$//")"
    if [[ -n "$value" ]]; then printf '%s' "$value"; return; fi
  done
}

# choose_stack <server|local>: sets STACK, COMPOSE and BACKUP_DIR. Call it from
# the repo's folder.
choose_stack() {
  STACK="$1"
  local default_dir
  if [[ "$STACK" == local ]]; then
    COMPOSE=(bash scripts/local.sh)
    ENV_FILES=".env.local .env"
    default_dir="../qbank-db-backups"
  else
    [[ -f .env ]] || fail "$PWD/.env is missing. On your own machine, add --local for the local stack."
    COMPOSE=(docker compose -f compose.prod.yml -p qbank)
    ENV_FILES=".env"
    default_dir="backups"
  fi

  local dir
  dir="$(setting BACKUP_DIR)"
  dir="${dir:-$default_dir}"
  # Personal data: this account's alone, from the first file on.
  umask 077
  mkdir -p "$dir" || fail "The backup folder $dir cannot be made."
  chmod 700 "$dir" || fail "The backup folder $dir is not this account's."
  [[ -w "$dir" ]] || fail "The backup folder $dir cannot be written to."
  BACKUP_DIR="$(cd "$dir" && pwd)"
  # Git Bash: the path Docker Desktop knows.
  if command -v cygpath >/dev/null 2>&1; then BACKUP_DIR="$(cygpath -m "$BACKUP_DIR")"; fi
  export BACKUP_DIR
}

# in_container <db-tools|db-store> <command> [args]: one one-off container, as
# this account, so the archives belong to it. Neither gets this terminal's
# input.
in_container() {
  "${COMPOSE[@]}" --progress quiet --profile backup run --rm -T --user "$(id -u):$(id -g)" "$@" </dev/null
}

megabytes() { awk -v b="$(wc -c <"$1")" 'BEGIN { printf "%.1f MB", b / 1048576 }'; }
