#!/usr/bin/env bash
# The local stack, with its settings: `docker compose -f compose.local.yml`
# given your .env (if you keep one) and then .env.local (if you keep one), so
# the OpenAI key, the queue switches and the rest survive every rebuild with
# nothing exported in a shell. A value in .env.local wins over .env.
#
#   ./scripts/local.sh up -d --build                 # the whole stack
#   ./scripts/local.sh up -d --build api             # one service
#   ./scripts/local.sh up -d --build --no-deps web   # a frontend alone
#   ./scripts/local.sh --profile seed run --rm seed  # the first-run seed
#
# Anything after the script's name is passed to `docker compose` as it is.
set -euo pipefail
cd "$(dirname "$0")/.."

args=()
[[ -f .env ]] && args+=(--env-file .env)
[[ -f .env.local ]] && args+=(--env-file .env.local)
exec docker compose ${args[@]+"${args[@]}"} -f compose.local.yml "$@"
