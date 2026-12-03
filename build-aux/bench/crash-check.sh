#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Kills an import in the middle, as a crash would stop it, then starts Shotwell again on its library with the
# library monitor on, and checks that what the import had staged is gone and was not imported:
#
#   build-aux/bench/crash-check.sh BUILD SET KILL_AFTER_MS
#
# Prints the staged files before the start, the rows before and after it, and the result of invariants.py on the
# library after it (every file in the library has a row). Exits with 1 if anything staged is left or was imported.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
work_volume="${SHOTWELL_BENCH_WORK_VOLUME:-shotwell-bench-work}"
build="$1"; set="$2"; kill_after="$3"
out="${TMPDIR:-/tmp}/crash-check"
mkdir -p "$out"

in_work() { docker run --rm -v "$work_volume:/work" -v "$here:/bench:ro" "$image" "$@"; }
rows() {
    in_work python3 -I -c 'import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
print(sum(db.execute("SELECT count(*) FROM %s" % t).fetchone()[0] for t in ("PhotoTable", "VideoTable")))' "$1/data/data/photo.db"
}

kept="$("$here/run.sh" --mode unthrottled --keep --no-decode-bound --set "$set" --out "$out" \
    --env SHOTWELL_IMPORT_PIPELINE=v2 --env SHOTWELL_BENCHMARK_KILL_AFTER_MS="$kill_after" "$build" 2>&1 \
    | awk '/^kept / {print $2}')"
[ -n "$kept" ] || { echo "the killed run was not kept"; exit 1; }

staged="$(in_work sh -c 'find "$1/home" -path "*/.shotwell-import/*" -type f | wc -l' sh "$kept")"
before="$(rows "$kept")"

result="$("$here/run.sh" --mode unthrottled --keep --no-decode-bound --set empty --out "$out" \
    --env SHOTWELL_IMPORT_PIPELINE=v2 --env REUSE_RUN_DIR="$kept" --env RUNTIME_MONITORING=1 \
    --env SHOTWELL_BENCHMARK_SETTLE_MS=5000 "$build" 2>&1 | awk '/^result: / {print $2}')"
left="$(in_work sh -c 'find "$1/home" -path "*/.shotwell-import*" | wc -l' sh "$kept")"
after="$(rows "$kept")"
invariants="$(docker run --rm -v "$work_volume:/work" -v "$here:/bench:ro" -v "$(dirname "$result"):/results:ro" \
    "$image" python3 -I /bench/invariants.py "$kept" "/results/$(basename "$result")" 2>&1 | head -3)"
in_work rm -rf "$kept"

echo "staged before the start: $staged files; left after it: $left; rows $before before, $after after"
echo "invariants: $invariants"
[ "$left" -eq 0 ] && [ "$after" -eq "$before" ] && echo "$invariants" | grep -q '"problems": 0'
