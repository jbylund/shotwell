#!/bin/bash
# Runs startup.sh in the benchmark container, alone on the machine (the lock of the other benchmarks).
#
#   run-startup.sh snapshot BUILD NAME SIZE
#   run-startup.sh run BUILD NAME [REPEAT]
#   run-startup.sh list
#
# Environment: OUT (results folder, default ./startup-results), IMAGE (shotwell-bench:p8; use
# shotwell-bench:p8dbg with PERF_STARTUP=1), MONITOR, SETTLE_MS, PERF_STARTUP, PERF_MODE, FINGERPRINT (1: print
# what start-up built, for builds that have the fingerprint of joe/bench-fingerprint), WINDOW_PROBE
# (1: the time at which the window is shown, by uprobes; see startup.sh), SEED_TAGS (light or heavy,
# for snapshot: the photos get tags).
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

priv=(); [ "${PERF_STARTUP:-0}" = 1 ] || [ "${WINDOW_PROBE:-0}" = 1 ] && priv=(--privileged)
docker_run() {
    locked docker run --rm ${priv[@]+"${priv[@]}"} \
        -e MONITOR="${MONITOR:-1}" -e SETTLE_MS="${SETTLE_MS:-2000}" -e PERF_STARTUP="${PERF_STARTUP:-0}" -e PERF_MODE="${PERF_MODE:-dwarf}" -e FINGERPRINT="${FINGERPRINT:-0}" -e WINDOW_PROBE="${WINDOW_PROBE:-0}" -e FINGERPRINT_DUMP="${FINGERPRINT_DUMP:-}" -e SHIM="${SHIM:-0}" -e SEED_TAGS="${SEED_TAGS:-}" \
        -v shotwell-bench-builds:/builds -v shotwell-bench-corpus:/corpus:ro -v shotwell-bench-work:/work \
        -v "$here:/scenario:ro" -v "$out:/out" "$image" "$@"
}

if [ "$1" = list ]; then
    docker run --rm -v shotwell-bench-work:/work "$image" sh -c 'for d in /work/startup-snap/*/; do [ -f "$d/info.txt" ] && echo "$(basename "$d"): $(tr "\n" " " < "$d/info.txt")"; done; true'
else
    docker_run bash /scenario/startup.sh "$@"
fi
