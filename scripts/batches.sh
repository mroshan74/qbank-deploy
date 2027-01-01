#!/usr/bin/env bash
# The batches stack: a second local stack beside the main one, so batches are
# built and checked without touching it (README, "A second stack for batches").
#
#   ./scripts/batches.sh up -d --build            # the whole stack
#   ./scripts/batches.sh up -d --build learner    # one service
#   ./scripts/batches.sh copy-db                  # fill its EMPTY database from
#                                                 # the main stack's, read only
#   ./scripts/batches.sh code                     # the last sign-in code sent
#   ./scripts/batches.sh down                     # stop, keep its data
#
#   http://localhost:8090 admin      http://localhost:8091 learner
#   http://localhost:8092 writer     http://localhost:8093 homepage
#   mongodb://localhost:27028
#
# Anything else is passed to `docker compose` as it is. Settings of its own (a
# development bot's token, when the Telegram roadmap needs one) go in
# .env.batches, which git ignores; .env and .env.local are never read.
set -euo pipefail
cd "$(dirname "$0")/.."

readonly FROM=qbank-local-mongo-1 TO=qbank-batches-mongo-1 DB=qbank

# Its own image tags: a rebuild here never replaces an image the main stack
# runs. Set here, so a value left in the shell cannot point it elsewhere.
export API_TAG=batches WEB_TAG=batches LEARNER_TAG=batches WRITER_TAG=batches HOMEPAGE_TAG=batches
export API_IMAGE=qbank-api WEB_IMAGE=qbank-admin LEARNER_IMAGE=qbank-learner
export WRITER_IMAGE=qbank-writer HOMEPAGE_IMAGE=qbank-homepage
export WEB_PORT=8090 LEARNER_PORT=8091 WRITER_PORT=8092 HOMEPAGE_PORT=8093
export LEARNER_APP_URL=http://localhost:8091 STUDIO_APP_URL=http://localhost:8090
export OPS_ENV_LABEL=batches QUESTION_INTELLIGENCE_QUEUE_ENABLED=false
export COMPOSE_DISABLE_ENV_FILE=1

args=()
[[ -f .env.batches ]] && args+=(--env-file .env.batches)
compose() {
  docker compose ${args[@]+"${args[@]}"} -p qbank-batches \
    -f compose.local.yml -f compose.batches.yml "$@"
}

case "${1:-}" in
  copy-db)
    compose up -d --wait mongo
    held="$(docker exec "$TO" mongosh --quiet "$DB" --eval \
      'db.getCollectionNames().filter((n) => db[n].findOne()).length')"
    if [[ "$held" != 0 ]]; then
      echo "✗ The batches database already holds data, so nothing was copied." >&2
      echo "  To start again: ./scripts/batches.sh down -v, then copy-db." >&2
      exit 1
    fi
    docker exec "$FROM" mongodump --quiet --db "$DB" --archive --gzip |
      docker exec -i "$TO" mongorestore --quiet --archive --gzip
    docker exec "$TO" mongosh --quiet "$DB" --eval \
      'const s = db.stats(); print(`✓ copied ${s.collections} collections, ${s.objects} documents`)'
    ;;
  code)
    compose logs --no-log-prefix --since 15m api | grep -F '[dev OTP]' | tail -3 ||
      echo "No code sent in the last 15 minutes."
    ;;
  *)
    compose "$@"
    ;;
esac
