#!/bin/bash
# Host side. Runs the page-switch benchmark (SHOTWELL_BENCH_PAGESWITCH) on a COPY of a kept
# bench library, in the shotwell-bench:perf image under Xvfb (2880x1800, like upstream MR 129).
#
#   run-switch.sh MODE BUILD LIBDIR OUTPREFIX [ROUNDS]
#     MODE    plain | perf   (perf = perf record, cpu-clock 999 Hz, call graphs via frame pointers)
#     BUILD   a build.sh name in the shotwell-bench-builds volume (needs BenchmarkPageSwitch)
#     LIBDIR  kept run directory in the shotwell-bench-work volume, e.g. run.6TRj8A (never modified:
#             it is copied once to sw-work.LIBDIR, which every run reuses; ORIG=1 runs on LIBDIR itself
#             after saving photo.db as photo.db.pristine)
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
mode="$1"; build="$2"; lib="$3"; prefix="$4"; rounds="${5:-6}"
mkdir -p "$here/results"
docker run --rm -e MODE="$mode" -e BUILD="$build" -e LIB="$lib" -e PREFIX="$prefix" -e ROUNDS="$rounds" \
    ${FILTERCHECK:+-e SHOTWELL_BENCH_FILTERCHECK=1} ${SORTCHECK:+-e SHOTWELL_BENCH_SORTCHECK=1} ${SORTTIME:+-e SHOTWELL_BENCH_SORTTIME=1} ${SORTLOOP:+-e SHOTWELL_BENCH_SORTLOOP=1} ${SHAREDCHECK:+-e SHOTWELL_BENCH_SHAREDCHECK=1} ${CONFIGWRITES:+-e SHOTWELL_BENCH_CONFIGWRITES=1} ${STRONGCHECK:+-e SHOTWELL_BENCH_STRONGCHECK=1} ${COUNTS:+-e SHOTWELL_BENCH_COUNTS=1} ${CURSOR:+-e SHOTWELL_BENCH_CURSOR=1} ${CURSOR_NOCHANGE:+-e SHOTWELL_BENCH_CURSOR_NOCHANGE=1} ${EVENTSCHECK:+-e SHOTWELL_BENCH_EVENTSCHECK=1} -e ORIG="${ORIG:-0}" -e PERF_HZ="${PERF_HZ:-999}" -e SETTLE_MS="${SETTLE_MS:-10000}" \
    --cap-add PERFMON --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt systempaths=unconfined \
    -v shotwell-bench-builds:/builds:ro -v shotwell-bench-work:/work \
    -v "$here:/prof:ro" -v "$here/results:/results" \
    shotwell-bench:perf bash /prof/run-switch-in-container.sh
