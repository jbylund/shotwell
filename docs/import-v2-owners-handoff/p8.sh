#!/bin/bash
# p8.sh OUT BASE BUILD N: P8 (3,000 files into 100,000), N runs each, order alternated, each run under the bench lock
set -u
S=/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad
R=/Users/joseph.bylund/scratch/shotwell-owners
out="$1"; base="$2"; build="$3"; n="$4"
mkdir -p "$out"
locked() { python3 -c 'import fcntl, subprocess, sys
f = open(sys.argv[1], "w")
fcntl.flock(f, fcntl.LOCK_EX)
sys.exit(subprocess.call(sys.argv[2:]))' /tmp/shotwell-bench.lock "$@"; }
echo "== P8 load at start: $(uptime)"
for i in $(seq 1 "$n"); do
    if [ $((i % 2)) -eq 1 ]; then order="$base $build"; else order="$build $base"; fi
    for b in $order; do
        locked docker run --rm -e SEED=1 -e PAD=1 -e MONITOR=1 -e TEST_N=3000 -v shotwell-bench-builds:/builds \
            -v shotwell-bench-corpus:/corpus:ro -v shotwell-bench-work:/work -v "$R/build-aux/bench":/bench:ro \
            -v "$R/docs/import-measurements":/scenario:ro -v "$out":/out shotwell-bench:p8 \
            bash /scenario/p8.sh $b /out/$b-$i "100000" > "$out/$b-$i.log" 2>&1
        echo "run $i $b exit $? ($(uptime | sed 's/.*load/load/'))"
    done
done
python3 - "$out" <<'PY'
import glob, json, os, statistics, sys
rows = {}
for p in glob.glob(os.path.join(sys.argv[1], "*.test100000.json")):
    b = os.path.basename(p).rsplit("-", 1)[0]
    d = json.load(open(p)); s = d.get("shotwell") or d
    files = (s.get("imported_files") or 0) + (s.get("associated_files") or 0)
    t = d.get("t_import_s") or s.get("wall_s")
    rows.setdefault(b, []).append((1000 * s["main_thread_callbacks_s"] / files, files / t))
for b, r in sorted(rows.items()):
    print("P8 %-12s n=%d main ms/file %.3f (%s)  files/s %.0f (%s)" % (b, len(r), statistics.median(x[0] for x in r),
        " ".join("%.3f" % x[0] for x in r), statistics.median(x[1] for x in r), " ".join("%.0f" % x[1] for x in r)))
PY
echo "== P8 load at end: $(uptime)"
