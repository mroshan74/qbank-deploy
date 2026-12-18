#!/usr/bin/env bash
# Measure how question paper PDFs (qbank-api decision 0095) run on this box,
# before the first deploy that draws them on the server. Run it on the server.
#
#   ./scripts/measure-paper-pdfs.sh <api image tag>     e.g. ./scripts/measure-paper-pdfs.sh 1a2b3c4
#
# It starts a throwaway container from that API image, held to the CPU and
# memory the running api container has, and runs `bench-paper-files.js` in it:
# made-up papers, no database, nothing sent, its files removed at the end. The
# running stack is untouched. About a minute. Paste everything it prints back.
#
# How to read it is in README.md, "Measure the server for paper PDFs".
set -euo pipefail

TAG="${1:?Give the API image tag to measure, e.g. the commit you are about to deploy}"
IMAGE="ghcr.io/mroshan74/qbank-api:${TAG}"
# One CPU, as the api container gets when every app is busy, and the memory
# the API and its drawing process may use together.
CPUS="${BENCH_CPUS:-1}"
MEMORY="${BENCH_MEMORY:-700m}"

echo "== The box"
nproc
free -m
echo
echo "== What the stack uses now"
docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}' || true
echo
echo "== The bench: ${IMAGE}, ${CPUS} CPU, ${MEMORY}"
docker pull --quiet "${IMAGE}" >/dev/null
docker run --rm --name qbank-paper-bench \
  --cpus="${CPUS}" --memory="${MEMORY}" --memory-swap="${MEMORY}" \
  --network none \
  "${IMAGE}" node dist/scripts/bench-paper-files.js "${PAPERS:-12}" "${COPIES:-300}"
echo
echo "== The box after"
free -m
