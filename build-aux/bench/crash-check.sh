#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Kills an import in the middle, as a crash would stop it, then starts Shotwell again on its library with the
# library monitor on, and checks what the killed import left: whether the library has files without a row, and
# whether the start imported any of them:
#
#   build-aux/bench/crash-check.sh BUILD SET KILL_AFTER_MS [NAME=VALUE...]
#
# NAME=VALUE are variables of the killed run (SHOTWELL_BENCHMARK_LAZY_JOBS=1: the camera's stand-in).
#
# Prints the files and the rows of the library before the start, the rows after it, and the result of invariants.py
# on the library after it (every file in the library has a row, but for the known leftover developments). Exits
# with 1 if the start added a row or invariants.py finds a problem.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
work_volume="${SHOTWELL_BENCH_WORK_VOLUME:-shotwell-bench-work}"
build="$1"; set="$2"; kill_after="$3"; shift 3
vars=(); for pair in "$@"; do vars+=(--env "$pair"); done
out="${TMPDIR:-/tmp}/crash-check"
mkdir -p "$out"

in_work() { docker run --rm -v "$work_volume:/work" -v "$here:/bench:ro" "$image" "$@"; }
rows() {
    in_work python3 -I -c 'import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
print(sum(db.execute("SELECT count(*) FROM %s" % t).fetchone()[0] for t in ("PhotoTable", "VideoTable")))' "$1/data/data/photo.db"
}

kept="$("$here/run.sh" --mode unthrottled --keep --no-decode-bound --set "$set" --out "$out" \
    --env SHOTWELL_IMPORT_PIPELINE=v2 --env SHOTWELL_BENCHMARK_KILL_AFTER_MS="$kill_after" ${vars[@]+"${vars[@]}"} \
    "$build" 2>&1 \
    | awk '/^kept / {print $2}')"
[ -n "$kept" ] || { echo "the killed run was not kept"; exit 1; }

files="$(in_work sh -c 'find "$1/home/Pictures" -type f | wc -l' sh "$kept")"
before="$(rows "$kept")"

result="$("$here/run.sh" --mode unthrottled --keep --no-decode-bound --set empty --out "$out" \
    --env SHOTWELL_IMPORT_PIPELINE=v2 --env REUSE_RUN_DIR="$kept" --env RUNTIME_MONITORING=1 \
    --env SHOTWELL_BENCHMARK_SETTLE_MS=5000 "$build" 2>&1 | awk '/^result: / {print $2}')"
after="$(rows "$kept")"
invariants="$(docker run --rm -v "$work_volume:/work" -v "$here:/bench:ro" -v "$(dirname "$result"):/results:ro" \
    "$image" python3 -I /bench/invariants.py "$kept" "/results/$(basename "$result")" 2>&1 | head -3)"
for left in $(echo "$invariants" | awk '/^file without a row: / {print $5}'); do
    in_work sh -c 'ls -l "$1/home/Pictures/$2"' sh "$kept" "$left"
done
in_work rm -rf "$kept"

echo "before the start: $files files in the library, $before rows; after it: $after rows"
echo "invariants: $invariants"
[ "$after" -eq "$before" ] && echo "$invariants" | grep -q '"problems": 0'
