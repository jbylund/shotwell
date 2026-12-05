#!/bin/bash
# Host side. docs/camera-repro/cam2-hide-measure.sh OUT SEED_BUILD SEED_CARD CARD N BUILD...
#
# The cost of "Hide imported" on a library that has some of the camera's items. SEED_BUILD imports SEED_CARD and the
# library is arranged (hide-check-arrange.py: photos in the trash, offline and removed); then each BUILD imports
# CARD, N times with the order of the builds turned each time, with Hide imported on, on a fresh copy of that
# library at the same path. Each run starts under a load gate (the 1-minute load average under LOAD_MAX, 5) and
# under the bench lock, and prints its .hide.json (cam2-hide-measure.patch, cam2-hide-measure-index.patch, or
# cam2-hide-measure-batch.patch for the page that asks once a refresh) and .import.json. For a card whose JPEGs have EXIF thumbnails (camera-thumbs-card.sh), so that the page compares the
# previews with the library's thumbnails.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
out="$1"; seed="$2"; seed_card="$3"; card="$4"; n="$5"; shift 5
builds=("$@")
image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:p8}"
mkdir -p "$out"

gate() { while :; do l=$(sysctl -n vm.loadavg | awk '{print $2}'); awk -v l="$l" -v m="${LOAD_MAX:-5}" 'BEGIN{exit !(l < m)}' && break; sleep 10; done; }
locked() { python3 -c 'import fcntl, subprocess, sys
f = open(sys.argv[1], "w")
fcntl.flock(f, fcntl.LOCK_EX)
sys.exit(subprocess.call(sys.argv[2:]))' /tmp/shotwell-bench.lock "$@"; }
show() { if test -e "$1"; then cat "$1"; else echo "no $2 report"; fi; }

docker run --rm -v shotwell-bench-builds:/builds:ro -v "$seed_card":/camera:ro -v "$here":/repro:ro \
    -v shotwell-bench-work:/work -e SHOTWELL_BENCH_IMPORT=1 "$image" bash -c '
    set -u
    rm -rf /work/hidemeasure-run /work/hidemeasure-seed
    KEEP_DIR=/work/hidemeasure-run CAM_TIMEOUT=1200 /repro/run-camera2.sh '"$seed"' /work/hidemeasure-seed.out > /dev/null
    echo "seed '"$seed"': $(cat /work/hidemeasure-seed.out.exit) $(cat /work/hidemeasure-seed.out.report.json.import.json)"
    python3 -I /repro/hide-check-arrange.py /work/hidemeasure-run
    cp -a /work/hidemeasure-run /work/hidemeasure-seed'

for i in $(seq 1 "$n"); do
    order=("${builds[@]}")
    if [ $((i % 2)) -eq 0 ]; then order=(); for ((k = ${#builds[@]} - 1; k >= 0; k--)); do order+=("${builds[k]}"); done; fi
    for b in "${order[@]}"; do
        tag="$b-$i"
        gate; start_load=$(sysctl -n vm.loadavg)
        locked docker run --rm -v shotwell-bench-builds:/builds:ro -v "$card":/camera:ro -v "$here":/repro:ro \
            -v shotwell-bench-work:/work -v "$out":/out -e SHOTWELL_BENCH_IMPORT=1 -e SHOTWELL_BENCH_HIDE=1 "$image" bash -c '
            rm -rf /work/hidemeasure-run; cp -a /work/hidemeasure-seed /work/hidemeasure-run
            KEEP_DIR=/work/hidemeasure-run REUSE_DIR=1 CAM_TIMEOUT=1200 /repro/run-camera2.sh '"$b"' /out/'"$tag" \
            > "$out/$tag.log" 2>&1
        echo "$tag: $(show "$out/$tag.exit" exit) | $(show "$out/$tag.report.json.hide.json" hide) | $(show "$out/$tag.report.json.import.json" import) | load at start $start_load, at end $(sysctl -n vm.loadavg)"
    done
done
