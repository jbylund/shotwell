#!/bin/bash
# Host side. docs/camera-repro/cam2-run.sh BUILD CARD_VOLUME OUTDIR TAG [VAR=value...]
# One headless run of a build from cam2-build.sh against a card volume (mounted read-only).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
build="$1"; card="$2"; outdir="$3"; tag="$4"; shift 4
mkdir -p "$outdir"
envs=()
for kv in "$@"; do envs+=(-e "$kv"); done
docker run --rm -v shotwell-bench-builds:/builds:ro -v "$card":/camera:ro -v "$here":/repro:ro \
    -v "$outdir":/out ${envs[@]+"${envs[@]}"} shotwell-bench:latest /repro/run-camera2.sh "$build" "/out/$tag"
