#!/usr/bin/env bash
#
# A test stack on the production server: the apps on a domain of their own,
# sharing only Traefik and the server with production. Step by step:
# TEST-STACK.md.
#
#   ./scripts/test-stack.sh init <name> <domain>   # write .env, once
#   ./scripts/test-stack.sh up                     # start it
#   ./scripts/test-stack.sh update                 # pull the images, then start
#   ./scripts/test-stack.sh domain <domain>        # move it to another domain
#   ./scripts/test-stack.sh code                   # the last sign-in codes
#   ./scripts/test-stack.sh down                   # stop it, keep its data
#
# Anything else is passed to `docker compose` as it is (ps, logs -f api ...).
#
# Each stack has a name, a domain and a checkout of its own beside production's:
# /opt/qbank-<name>. Never run deploy.sh, deploy-latest.sh or rollback.sh in
# one: they act on production's containers whichever folder they are started
# from. (check-hosts.sh stops them, as long as .env.example is left alone.)

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

BLUE='\033[0;34m'; GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; NC='\033[0m'
step()  { echo -e "${BLUE}==> $*${NC}"; }
ok()    { echo -e "${GREEN}✓ $*${NC}"; }
warn()  { echo -e "${YELLOW}! $*${NC}"; }
fail()  { echo -e "${RED}✗ $*${NC}" >&2; exit 1; }

readonly TRAEFIK=traefik
readonly HOST_KEYS=(ADMIN_HOST LEARNER_HOST WRITER_HOST)
STACK=""

# The value of KEY in FILE, without a CR, quotes or surrounding spaces. The last
# line wins, as it does for compose.
value_of() {
  sed -n "s/^[[:space:]]*$2[[:space:]]*=//p" "$1" | tail -1 | tr -d '\r' \
    | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^["'\'']//' -e 's/["'\'']$//'
}

# Put KEY=VALUE where .env already has the key, or has it commented out.
set_key() {
  if grep -q "^$1=" .env; then sed -i "s|^$1=.*|$1=$2|" .env
  elif grep -q "^# $1=" .env; then sed -i "s|^# $1=.*|$1=$2|" .env
  else echo "$1=$2" >> .env
  fi
}

# A MongoDB address, as <server>/<database>, without its user and options.
target_of() {
  local rest="${1#*://}"
  rest="${rest%%\?*}"
  [[ "$rest" == */* ]] || rest="$rest/"
  echo "${rest##*@}"
}

check_name() {
  [[ "$1" =~ ^[a-z][a-z0-9]{1,15}$ ]] ||
    fail "'$1' is not a stack name: 2 to 16 small letters and digits, a letter first."
  # Names containers, volumes or image tags already carry.
  case "$1" in
    prod|latest|local|batches|monitoring) fail "'$1' is already in use. Choose another name." ;;
  esac
}

check_domain() {
  [[ "$1" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]] ||
    fail "'$1' is not a domain. Give it bare, such as example.com or qa.example.com."
  [[ "$1" != "$(value_of .env.example HOMEPAGE_HOST)" ]] || fail "$1 is production's domain."
}

set_domain() {
  set_key HOMEPAGE_HOST "$1"
  set_key ADMIN_HOST "studio.$1"
  set_key LEARNER_HOST "prep.$1"
  set_key WRITER_HOST "writer.$1"
  set_key CLIENT_URL "https://studio.$1,https://prep.$1,https://writer.$1"
}

load_stack() {
  [[ -f .env ]] || fail ".env is missing. Write it first: ./scripts/test-stack.sh init <name> <domain>"
  STACK="$(value_of .env STACK_NAME)"
  [[ -n "$STACK" ]] || fail "STACK_NAME is not set in .env. This folder is not a test stack's."
  check_name "$STACK"
  # From .env, whatever the shell holds: compose would take the shell's.
  export STACK_NAME="$STACK"
}

compose() {
  docker compose -p "qbank-$STACK" -f compose.prod.yml -f compose.test.yml "$@"
}

# This .env must share nothing with production's or another test stack's: a
# copied line here writes to the wrong database, or takes another bot's messages.
check_env() {
  step "Checking .env"
  local problems=() key host client_url target other name seen=0
  client_url="$(value_of .env CLIENT_URL)"
  target="$(target_of "$(value_of .env MONGODB_URI)")"

  for key in "${HOST_KEYS[@]}"; do
    host="$(value_of .env "$key")"
    if [[ -z "$host" || "$host" == "$(value_of .env.example "$key")" ]]; then
      problems+=("$key is '${host:-<empty>}': it must be a test hostname.")
      continue
    fi
    tr ',' '\n' <<<"$client_url" | sed -e 's/[[:space:]]//g' -e 's|/$||' \
      | grep -qxF "https://$host" || problems+=("CLIENT_URL does not name https://$host.")
    # A name that does not resolve costs Let's Encrypt attempts for nothing.
    if command -v getent >/dev/null 2>&1 && ! getent ahostsv4 "$host" >/dev/null 2>&1; then
      problems+=("$host does not resolve. Add its A record first.")
    fi
  done

  other="$(target_of "$(value_of .env.example MONGODB_URI)")"
  if [[ "${target%%/*}" == "${other%%/*}" ]]; then
    problems+=("MONGODB_URI is still the example's: put the real address in.")
  elif [[ -z "${target#*/}" ]]; then
    problems+=("MONGODB_URI names no database: end it with /qbank-$STACK.")
  elif [[ "${target#*/}" == "${other#*/}" ]]; then
    problems+=("MONGODB_URI names '${target#*/}', production's database: use qbank-$STACK.")
  fi
  [[ -n "$(value_of .env JWT_SECRET)" ]] || problems+=("JWT_SECRET is empty: openssl rand -hex 32 makes one.")

  # Every other checkout of this repo beside this one: production's and the
  # other test stacks'.
  for other in ../qbank*/.env; do
    [[ -e "$other" && ! "$other" -ef .env && -e "$(dirname "$other")/compose.prod.yml" ]] || continue
    name="$(basename "$(dirname "$other")")"
    if [[ ! -r "$other" ]]; then warn "$name's .env cannot be read, so it was not compared."; continue; fi
    seen=$((seen + 1))
    if [[ "$(value_of "$other" STACK_NAME)" == "$STACK" ]]; then
      problems+=("STACK_NAME '$STACK' is $name's too: each stack needs its own.")
    fi
    if [[ -n "${target#*/}" && "$(target_of "$(value_of "$other" MONGODB_URI)")" == "$target" ]]; then
      problems+=("MONGODB_URI is $name's database.")
    fi
    for key in "${HOST_KEYS[@]}" JWT_SECRET TELEGRAM_BOT_TOKEN TELEGRAM_LOGIN_CLIENT_ID; do
      host="$(value_of .env "$key")"
      if [[ -n "$host" && "$host" == "$(value_of "$other" "$key")" ]]; then
        problems+=("$key is the same as $name's: it needs its own.")
      fi
    done
  done
  (( seen )) || warn "No other stack's checkout beside this one, so nothing was compared with production."

  if (( ${#problems[@]} )); then
    printf '    %s\n' "${problems[@]}" >&2
    fail "Nothing was changed."
  fi
  ok "Stack '$STACK', its own hostnames and database (${target#*/})"
}

on_network() {
  docker network inspect "qbank-$STACK" --format '{{range .Containers}}{{println .Name}}{{end}}' 2>/dev/null \
    | grep -qx "$TRAEFIK"
}

start() {
  docker container inspect "$TRAEFIK" >/dev/null 2>&1 ||
    fail "No container named $TRAEFIK. Bring compose.traefik.yml up first."
  step "Starting"
  compose up -d "$@"

  # Kept until `down`, or until Traefik itself is made again: then run `up` once.
  if ! on_network; then
    docker network connect "qbank-$STACK" "$TRAEFIK"
    ok "Traefik joined qbank-$STACK"
  fi

  local tier deadline learner
  for tier in web learner writer; do
    step "Waiting for $tier to answer"
    deadline=$((SECONDS + 90))
    # 127.0.0.1, not localhost: see deploy.sh.
    until compose exec -T "$tier" wget -q -O /dev/null http://127.0.0.1/api/readyz 2>/dev/null; do
      if (( SECONDS >= deadline )); then
        compose logs --tail 40 api >&2 || true
        fail "$tier did not answer within 90s. The api's last lines are above."
      fi
      sleep 3
    done
  done

  # The learner app's address is written into Studio when it is built.
  learner="https://$(value_of .env LEARNER_HOST)"
  if ! compose exec -T web grep -rqF "$learner" /usr/share/nginx/html/assets; then
    warn "This Studio was built for another domain: the links it hands out do not open $learner."
    warn "Build it again on the PC: ./scripts/test-images.sh $STACK $(value_of .env HOMEPAGE_HOST) admin"
  fi
  ok "Up: https://$(value_of .env ADMIN_HOST)  $learner  https://$(value_of .env WRITER_HOST)"
}

command="${1:-}"
case "$command" in
  ''|-h|--help)
    sed -n '3,20p' "${BASH_SOURCE[0]}" | sed 's/^#\{1,2\} \?//'
    ;;
  init)
    [[ $# == 3 ]] || fail "Usage: ./scripts/test-stack.sh init <name> <domain>"
    [[ ! -e .env ]] || fail ".env is already here, and was left as it is."
    check_name "$2"; check_domain "$3"
    (umask 077; cp .env.example .env)
    set_key STACK_NAME "$2"
    set_domain "$3"
    for key in API_TAG WEB_TAG LEARNER_TAG WRITER_TAG HOMEPAGE_TAG; do set_key "$key" "$2"; done
    sed -i "s|^\(MONGODB_URI=.*/\)[^/?]*?|\1qbank-$2?|" .env
    set_key JWT_SECRET "$(openssl rand -hex 32)"
    set_key OTP_PROVIDER console
    set_key AI_TAGGING_QUEUE_ENABLED false
    set_key QUESTION_INTELLIGENCE_QUEUE_ENABLED false
    # Each stack on one free Atlas cluster shares its 100 operations a second.
    set_key ATTEMPT_WRITES_PER_SECOND 20
    set_key TELEGRAM_BOT_TOKEN ""
    set_key TELEGRAM_LOGIN_CLIENT_ID ""
    set_key TELEGRAM_LOGIN_CLIENT_SECRET ""
    ok "Wrote .env for the stack '$2' on $3"
    echo "  Left to fill in: MONGODB_URI, and the bot's TELEGRAM_* keys (TEST-STACK.md)"
    ;;
  domain)
    [[ $# == 2 ]] || fail "Usage: ./scripts/test-stack.sh domain <domain>"
    load_stack; check_domain "$2"
    set_domain "$2"
    ok "'$STACK' is set to $2, and not started yet"
    echo "  Before ./scripts/test-stack.sh update:"
    echo "    DNS:        A records for studio.$2, prep.$2 and writer.$2"
    echo "    BotFather:  Main Mini App https://prep.$2"
    echo "                Login Widget  https://prep.$2/login/telegram"
    echo "    On the PC:  ./scripts/test-images.sh $STACK $2 admin"
    ;;
  up)
    load_stack; check_env
    start "${@:2}"
    ;;
  update)
    load_stack; check_env
    step "Pulling the images"
    compose pull
    # As deploy-latest.sh does: a tag that never changes needs a stamp, so
    # readyz says which refresh is running and old sign-ins end.
    set_key BUILD_ID "$(date +%y%m%d%H%M)-$STACK"
    start
    ;;
  down)
    load_stack
    # Docker keeps a network that still has a container on it.
    if on_network; then docker network disconnect "qbank-$STACK" "$TRAEFIK"; fi
    compose down "${@:2}"
    ;;
  code)
    load_stack
    compose logs --no-log-prefix --since 15m api | grep -F '[dev OTP]' | tail -3 ||
      echo "No code written in the last 15 minutes."
    ;;
  *)
    load_stack
    compose "$@"
    ;;
esac
