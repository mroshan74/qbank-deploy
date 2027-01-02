#!/usr/bin/env bash
#
# Build a test stack's images from the repos as they are checked out on this
# PC, and push them, tagged with the stack's name. TEST-STACK.md, "Build and
# push the images".
#
#   ./scripts/test-images.sh <name> <domain>               # all four apps
#   ./scripts/test-images.sh <name> <domain> api learner   # only these
#   ./scripts/test-images.sh --no-push <name> <domain> ... # build only
#
# Uncommitted changes are built too. It never touches :latest or a CI tag, so
# production cannot pick one of these up. Pushing needs `docker login ghcr.io`
# with a classic token that has write:packages.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail() { echo "✗ $*" >&2; exit 1; }

push=1
[[ "${1:-}" != --no-push ]] || { push=0; shift; }
if [[ $# -lt 2 || "$1" == -* ]]; then
  sed -n '3,14p' "${BASH_SOURCE[0]}" | sed 's/^#\{1,2\} \?//'
  exit 1
fi
name="$1" domain="$2"; shift 2
# The tag is the stack's name, so it may be neither `latest` nor a commit's.
[[ "$name" =~ ^[a-z][a-z0-9]{1,15}$ && "$name" != latest && ! "$name" =~ ^[0-9a-f]{7}$ ]] ||
  fail "'$name' is not a stack name."
[[ "$domain" =~ ^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$ ]] ||
  fail "'$domain' is not a domain. Give it bare, such as example.com."

apps=("$@"); (( $# )) || apps=(api admin learner writer)
for app in "${apps[@]}"; do
  case "$app" in api|admin|learner|writer) ;; *) fail "'$app' is not one of api, admin, learner, writer." ;; esac
  [[ -f "../qbank-$app/Dockerfile" ]] || fail "../qbank-$app is not here. Run this from the workspace's qbank-deploy."
done

for app in "${apps[@]}"; do
  repo="../qbank-$app"
  image="$(sed -n "s|^[A-Z]*_IMAGE=\(.*/qbank-$app\)\$|\1|p" .env.example):$name"
  commit="$(git -C "$repo" rev-parse --short HEAD)"
  [[ -z "$(git -C "$repo" status --porcelain)" ]] || commit="$commit+changes"
  echo "==> $image from $(git -C "$repo" branch --show-current) ($commit)"
  args=(--build-arg "BUILD_VERSION=$(date -u +%y%m%d%H%M)-$name-$commit")
  # Studio's links to the learner app are fixed when it is built.
  [[ "$app" != admin ]] || args+=(--build-arg "VITE_LEARNER_URL=https://prep.$domain")
  docker build --quiet -t "$image" "${args[@]}" "$repo"
done
if (( push )); then
  for app in "${apps[@]}"; do
    docker push --quiet "$(sed -n "s|^[A-Z]*_IMAGE=\(.*/qbank-$app\)\$|\1|p" .env.example):$name"
  done
  echo "✓ Pushed. On the server: cd /opt/qbank-$name && ./scripts/test-stack.sh update"
else
  echo "✓ Built, not pushed"
fi
