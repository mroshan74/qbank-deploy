#!/usr/bin/env bash
# The server's .env.example and the local stack's .env.local.example name the
# same variables in the same order, commented or not, so a variable is never
# searched for twice. This fails, naming the first difference, when they do
# not. Run it after changing either file.
#
#   ./scripts/check-env-examples.sh
set -euo pipefail
cd "$(dirname "$0")/.."

keys() { sed -nE 's/^#?[[:space:]]?([A-Z][A-Z0-9_]*)=.*/\1/p' "$1"; }

server="$(keys .env.example)"
local_="$(keys .env.local.example)"
dupes="$( (sort <<<"$server" | uniq -d; sort <<<"$local_" | uniq -d) | sort -u)"
if [[ -n "$dupes" ]]; then
  echo "✗ a key is listed twice: $(tr '\n' ' ' <<<"$dupes")" >&2
  exit 1
fi
if [[ "$server" != "$local_" ]]; then
  echo "✗ .env.example and .env.local.example differ:" >&2
  diff <(cat <<<"$server") <(cat <<<"$local_") | sed 's/^/  /' >&2 || true
  echo "  (< .env.example, > .env.local.example; add, remove or move the key in both)" >&2
  exit 1
fi
echo "✓ .env.example and .env.local.example name the same $(wc -l <<<"$server" | tr -d ' ') keys, in the same order"
