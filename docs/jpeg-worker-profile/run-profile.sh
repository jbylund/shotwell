#!/bin/bash
# Host side. Imports the 6,000 unique real JPEGs (docker volume shotwell-bench-camera-realuniq)
# with the profiling build, once plain (harness counters) or under perf (cpu-clock samples).
#
#   run-profile.sh MODE BUILD OUTPREFIX     MODE: plain | perf
#
# Set WARM=1 to read the files once first (warm page cache) instead of evicting them.
# BUILD is a build.sh name (jp-pt08 = joe/import-perf/08 + joe/bench, built with
# -Dbuildtype=debugoptimized -Dc_args=-fno-omit-frame-pointer). OUTPREFIX is a file prefix
# in docs/jpeg-worker-profile/results. Image shotwell-bench:perf = shotwell-bench:latest plus
# the linux-perf package (see README in this directory).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
mode="$1"; build="$2"; prefix="$3"
mkdir -p "$here/results"
docker run --rm -e WARM="${WARM:-0}" -e PERF_HZ="${PERF_HZ:-999}" \
    --cap-add PERFMON --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt systempaths=unconfined \
    -v shotwell-bench-builds:/builds:ro -v shotwell-bench-camera-realuniq:/card:ro -v shotwell-bench-work:/work \
    -v "$here:/prof:ro" -v "$here/results:/results" -v "$here/../../.claude/worktrees/bench-5-glycin/build-aux/bench:/bench:ro" \
    shotwell-bench:perf /prof/run-in-container.sh "$mode" "$build" "/results/$prefix"
