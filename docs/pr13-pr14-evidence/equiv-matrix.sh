#!/bin/bash
# Equivalence matrix for fork PRs #13 and #14: imports the 99-shot set with each default RAW
# developer on master, #13 and #14 (kept run directories), then compares them with equiv.py.
# Run from the bench-5-glycin worktree (it has build-aux/bench):
#   docs/pr13-pr14-evidence/equiv-matrix.sh OUTDIR
# Builds d-master, d-13, d-14 must exist (build.sh --overlay joe/bench NAME REF, see README.md).
# Works with bash 3.2 (macOS): the kept run directories are looked up in $OUT/kept.txt.
set -uo pipefail
out="${1:?outdir}"; mkdir -p "$out"
bench="$PWD/build-aux/bench"
set_name="${SET:-s1-n99}"
kept_of() { /usr/bin/grep "^$1 $2 " "$out/kept.txt" | tail -n 1 | cut -d' ' -f3; }
for dev in CAMERA EMBEDDED SHOTWELL; do
    for b in d-master d-master2 d-13 d-14; do
        build=${b%2}
        log="$out/run-$b-$dev.log"
        "$bench/run.sh" --keep --mode unthrottled --set "$set_name" --developer "$dev" \
            --no-decode-bound --out "$out/json" "$build" > "$log" 2>&1
        echo "$b $dev exit $?" | tee -a "$out/summary.txt"
        echo "$b $dev $(/usr/bin/grep -o 'kept /work/run\.[A-Za-z0-9]*' "$log" | tail -n 1 | sed 's/kept //')" >> "$out/kept.txt"
    done
done
for dev in CAMERA EMBEDDED SHOTWELL; do
    for pair in "d-master d-master2" "d-master d-13" "d-master d-14" "d-13 d-14"; do
        set -- $pair
        echo "=== $dev: $1 vs $2" | tee -a "$out/equiv.txt"
        docker run --rm -v shotwell-bench-work:/work -v "$bench:/bench:ro" shotwell-bench:latest \
            python3 -I /bench/equiv.py "$(kept_of $1 $dev)" "$(kept_of $2 $dev)" >> "$out/equiv.txt" 2>&1
        echo "exit $?" | tee -a "$out/equiv.txt"
    done
done
