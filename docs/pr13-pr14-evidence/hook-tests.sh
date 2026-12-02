#!/bin/bash
# Wrong-developer and cancel tests for #14 with the bench-only hooks (builds d-14h = #14 + hooks,
# d-masterh = master + cancel hook; see README.md "Hooks"). Run from the bench worktree:
#   docs/pr13-pr14-evidence/hook-tests.sh OUTDIR
set -uo pipefail
out="${1:?outdir}"; mkdir -p "$out/json"
ev="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bench="$PWD/build-aux/bench"
[ -x "$ev/run-env.sh" ] || python3 -I "$ev/make-run-env.py" "$bench" "$ev/run-env.sh"
kept_of() { /usr/bin/grep "^$1 " "$out/kept.txt" | tail -n 1 | cut -d' ' -f2; }
run() { # label build developer [extra run-env args]
    local label="$1" build="$2" dev="$3"; shift 3
    "$ev/run-env.sh" --keep --mode unthrottled --developer "$dev" --no-decode-bound --out "$out/json" "$@" "$build" \
        > "$out/run-$label.log" 2>&1
    echo "$label exit $?" | tee -a "$out/summary.txt"
    echo "$label $(/usr/bin/grep -o 'kept /work/run\.[A-Za-z0-9]*' "$out/run-$label.log" | tail -n 1 | sed 's/kept //')" >> "$out/kept.txt"
}
docker_py() { docker run --rm -v shotwell-bench-work:/work -v "$ev:/ev:ro" -v "$bench:/bench:ro" shotwell-bench:latest python3 -I "$@"; }
# 1. worker develops with a different developer than the default one
for case in "CAMERA SHOTWELL" "EMBEDDED SHOTWELL" "SHOTWELL EMBEDDED" "SHOTWELL CAMERA"; do
    set -- $case
    run "wrong-def$1-worker$2" d-14h "$1" --env "SHOTWELL_BENCH_WORKER_DEVELOPER=$2"
    echo "=== wrong developer: default $1, worker $2: orphan check" | tee -a "$out/orphan.txt"
    docker_py /ev/orphan-check.py "$(kept_of wrong-def$1-worker$2)" | tee -a "$out/orphan.txt"
done
# 2. cancel at several points
for dev in EMBEDDED SHOTWELL; do
    for ms in 1500 3000 5000 8000; do
        for b in d-masterh d-14h; do
            run "cancel-$b-$dev-$ms" "$b" "$dev" --env "SHOTWELL_BENCH_CANCEL_AFTER_MS=$ms"
            echo "=== cancel after $ms ms: $b $dev: orphan check" | tee -a "$out/orphan.txt"
            docker_py /ev/orphan-check.py "$(kept_of cancel-$b-$dev-$ms)" | tee -a "$out/orphan.txt"
        done
    done
done
