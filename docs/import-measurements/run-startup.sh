#!/bin/bash
# Runs startup.sh in the benchmark container, alone on the machine (the lock of the other benchmarks).
#
#   run-startup.sh snapshot BUILD NAME SIZE
#   run-startup.sh run BUILD NAME [REPEAT]
#   run-startup.sh list
#
# Environment: OUT (results folder, default ./startup-results), IMAGE (shotwell-bench:p8; use
# shotwell-bench:p8dbg with PERF_STARTUP=1), MONITOR, SETTLE_MS, PERF_STARTUP, PERF_MODE, ROWS (1: a fingerprint of the rows after the run), TAGTEST (1: run the scripted test of the tags, benchmark builds only), FINGERPRINT (1: print
# what start-up built, for builds that have the fingerprint of joe/bench-fingerprint), SHOTWELL_BENCHMARK_SQL_PRAGMAS
# (passed to the application).
set -euo pipefail
here="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
image="${IMAGE:-shotwell-bench:p8}"
out="${OUT:-$PWD/startup-results}"
lock=/tmp/shotwell-bench.lock
mkdir -p "$out"; out="$(realpath "$out")"

locked() {
    if command -v flock > /dev/null; then
        flock "$lock" "$@"
    else
        python3 -c 'import fcntl, subprocess, sys
f = open(sys.argv[1], "w")
fcntl.flock(f, fcntl.LOCK_EX)
sys.exit(subprocess.call(sys.argv[2:]))' "$lock" "$@"
    fi
}

priv=(); [ "${PERF_STARTUP:-0}" = 1 ] && priv=(--privileged)
docker_run() {
    locked docker run --rm ${priv[@]+"${priv[@]}"} \
        -e MONITOR="${MONITOR:-1}" -e SETTLE_MS="${SETTLE_MS:-2000}" -e PERF_STARTUP="${PERF_STARTUP:-0}" -e PERF_ALL_THREADS="${PERF_ALL_THREADS:-0}" -e PERF_MODE="${PERF_MODE:-dwarf}" -e FINGERPRINT="${FINGERPRINT:-0}" -e TAGTEST="${TAGTEST:-0}" -e SHOTWELL_BENCHMARK_TAGSCREEN="${TAGSCREEN:-0}" -e SHOTWELL_BENCHMARK_TAGN="${TAGN:-10000}" -e SHOTWELL_BENCHMARK_TAGSTRIDE="${TAGSTRIDE:-1}" -e SHOTWELL_BENCHMARK_WAIT_DISCOVERY="${WAIT_DISCOVERY:-0}" -e ROWS="${ROWS:-0}" -e SHOTWELL_BENCHMARK_SQL_PRAGMAS="${SHOTWELL_BENCHMARK_SQL_PRAGMAS:-}" \
        -v shotwell-bench-builds:/builds -v shotwell-bench-corpus:/corpus:ro -v shotwell-bench-work:/work \
        -v "$here:/scenario:ro" -v "$out:/out" "$image" "$@"
}

if [ "$1" = list ]; then
    docker run --rm -v shotwell-bench-work:/work "$image" sh -c 'for d in /work/startup-snap/*/; do [ -f "$d/info.txt" ] && echo "$(basename "$d"): $(tr "\n" " " < "$d/info.txt")"; done; true'
else
    docker_run bash /scenario/startup.sh "$@"
fi
