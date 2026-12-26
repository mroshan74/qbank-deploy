#!/usr/bin/env bash
# Runs INSIDE the db-tools container (the mongo image), for backup-db.sh and
# restore-db.sh. Do not run it on the host.
#
#   dump <stack>                    writes the archive, prints its name on stdout
#   look <database, or ''>          what the target holds, as key=value lines
#   restore <archive> <database> <0|1>
#
# The connection string comes from the environment and reaches the tools through
# a config file in this container's own /tmp, so it is never on a command line
# that `ps` shows; it is also cut out of anything the tools print.
set -euo pipefail
umask 077

say() { echo "$*" >&2; }
die() { say "✗ $*"; exit 1; }

[[ -n "${MONGODB_URI:-}" ]] || die "MONGODB_URI is not set."
[[ "$MONGODB_URI" =~ ^(mongodb(\+srv)?://)([^/?]+)(/([^?]*))?(\?(.*))?$ ]] || die "MONGODB_URI is not a MongoDB connection string."
scheme="${BASH_REMATCH[1]}"; authority="${BASH_REMATCH[3]}"
live="${BASH_REMATCH[5]}"; options="${BASH_REMATCH[7]}"
[[ "$live" =~ ^[A-Za-z0-9_-]+$ ]] || die "MONGODB_URI names no database (…mongodb.net/<database>?…)."

# Anything the tools print, without the sign-in.
clean() { sed -uE 's#//[^@/[:space:]]*@#//***@#g'; }

# The tools say several lines a collection: kept in a file, and shown only when
# something went wrong.
show_log() { tail -n 20 /tmp/tool.log >&2 || true; }

# write_config <connection string>: YAML, single-quoted.
write_config() { printf "uri: '%s'\n" "${1//\'/\'\'}" >/tmp/tool.yml; }

# The server's address with no database in it, for mongorestore, which would
# otherwise restore that database alone. A mongodb:// sign-in is checked
# against the database in the string unless told otherwise, so say so.
server_uri() {
  local opts="$options"
  if [[ "$scheme" == mongodb:// && "$authority" == *@* && "$opts" != *authSource=* ]]; then
    opts="${opts:+$opts&}authSource=$live"
  fi
  printf '%s%s/%s' "$scheme" "$authority" "${opts:+?$opts}"
}

# look_at <database>: through a script file, as mongosh takes a connection
# string only as an argument.
look_at() {
  cat >/tmp/look.js <<'JS'
const own = connect(process.env.MONGODB_URI);
const target = own.getSiblingDB(process.env.TARGET_DB);
const names = target
  .getCollectionInfos({ type: 'collection' }, { nameOnly: true })
  .map((c) => c.name)
  .filter((name) => !name.startsWith('system.'));
let documents = 0;
let collections = 0;
for (const name of names) {
  // An app started on an empty database makes its collections and holds
  // nothing in them: that is still empty.
  if (!target.getCollection(name).findOne({}, { _id: 1 })) continue;
  collections += 1;
  documents += Math.max(1, Number(target.getCollection(name).estimatedDocumentCount()));
}
print(`version=${own.version()}`);
print(`documents=${documents}`);
print(`collections=${collections}`);
JS
  TARGET_DB="$1" mongosh --quiet --norc --nodb --file /tmp/look.js 2> >(clean >&2)
}

# The tools come from the image, so they follow its version, not the
# database's.
check_version() {
  local server="${1%%.*}" tools="${MONGO_VERSION%%.*}"
  [[ "$server" == "$tools" ]] || say "! The database is MongoDB $1 and the tools are from the mongo:$tools image. Set the image to mongo:$server in the compose files."
}

case "${1:-}" in
  dump)
    stack="$2"
    before="$(look_at "$live")" || die "The database could not be read."
    check_version "$(sed -n 's/^version=//p' <<<"$before")"
    [[ "$(sed -n 's/^documents=//p' <<<"$before")" != 0 ]] || die "$live is empty, so there is nothing to back up."
    name="$stack-$live-$(date -u +%Y%m%d-%H%M%SZ).archive.gz"
    file="/backups/$name"
    [[ ! -e "$file" ]] || die "$name is already there."
    trap 'rm -f "$file.partial"' EXIT
    write_config "$MONGODB_URI"
    # Through dd, in 4 MB writes: mongodump's own are small, which took four
    # minutes in place of half a one on a Windows folder.
    # The archive goes to dd by way of 3, the messages to the log.
    if ! { mongodump --config=/tmp/tool.yml --gzip --archive 2>&1 >&3 | clean >/tmp/tool.log; } 3>&1 |
      dd of="$file.partial" bs=4M iflag=fullblock status=none; then
      show_log
      die "The archive was not finished."
    fi
    # The whole file read back, before it is given its name.
    gzip -t "$file.partial" || die "The archive does not read back."
    mv "$file.partial" "$file"
    say "  $(sed -nE 's/.*done dumping .*\(([0-9]+) documents?\).*/\1/p' /tmp/tool.log | awk '{ n += $1 } END { print n " documents in " NR " collections" }')"
    echo "$name"
    ;;
  look)
    target="${2:-$live}"
    [[ "$target" =~ ^[A-Za-z0-9_-]{1,38}$ ]] || die "'$target' is not a database name (letters, digits, - and _, 38 at most)."
    case "$target" in admin|local|config) die "$target is MongoDB's own." ;; esac
    held="$(look_at "$target")" || die "The database could not be read."
    check_version "$(sed -n 's/^version=//p' <<<"$held")"
    echo "host=${authority##*@}"
    echo "database=$target"
    echo "live=$live"
    echo "$held"
    ;;
  restore)
    file="/backups/$2"; target="$3"; force="$4"
    gzip -t "$file" || die "The archive is damaged. Nothing was restored."
    write_config "$(server_uri)"
    # No --drop: nothing already in the target is deleted or overwritten. A
    # document already there is refused as a duplicate, one line each, which
    # only --force can meet.
    code=0
    # shellcheck disable=SC2016
    mongorestore --config=/tmp/tool.yml --gzip --archive="$file" \
      --nsFrom='$db$.$collection$' --nsTo="$target.\$collection\$" 2>&1 |
      sed -u '/E11000 duplicate key/d' | clean >/tmp/tool.log || code=$?
    if (( code )); then show_log; die "mongorestore stopped with an error."; fi
    result="$(grep -E '[0-9]+ document\(s\) restored successfully' /tmp/tool.log | tail -1 || true)"
    restored="$(sed -nE 's/.*[^0-9]([0-9]+) document\(s\) restored.*/\1/p' <<<"$result")"
    failed="$(sed -nE 's/.*[^0-9]([0-9]+) document\(s\) failed.*/\1/p' <<<"$result")"
    [[ -n "$restored" && -n "$failed" ]] || die "mongorestore did not say what it restored."
    if grep -m 5 'continuing through error' /tmp/tool.log >&2; then die "Some documents were refused for another reason than being there already."; fi
    if (( failed )); then
      (( force )) || die "$failed documents were refused as duplicates: something wrote to $target meanwhile."
      say "$failed documents were already there and left as they are."
    fi
    (( restored || force )) || die "The archive held no documents."
    held="$(look_at "$target")" || die "The database could not be read afterwards."
    say "$restored documents restored. $target now holds about $(sed -n 's/^documents=//p' <<<"$held") in $(sed -n 's/^collections=//p' <<<"$held") collections."
    ;;
  *) die "Unknown command '${1:-}'." ;;
esac
