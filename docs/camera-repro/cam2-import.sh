#!/bin/bash
# Host side. docs/camera-repro/cam2-import.sh BUILD_A BUILD_B CARD_VOLUME [VAR=value...]
#
# Imports every file of a card (a gPhoto disk: camera of the mounted volume) with BUILD_A and with BUILD_B, both
# made by cam2-build.sh with cam2-import.patch (SHOTWELL_BENCH_IMPORT=1: the preview pass, then Import All, and
# the exit when the import is complete), and compares the two libraries with build-aux/bench/equiv.py. The runs
# are kept in the work volume as /work/cam2-import-A and -B. Prints the manifest of each import and the result
# of the comparison.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
bench="$(cd "$here/../../build-aux/bench" && pwd)"
a="$1"; b="$2"; card="$3"; shift 3
envs=(-e SHOTWELL_BENCH_IMPORT=1)
for kv in "$@"; do envs+=(-e "$kv"); done
docker run --rm -v shotwell-bench-builds:/builds:ro -v "$card":/camera:ro -v "$here":/repro:ro -v "$bench":/bench:ro \
    -v shotwell-bench-work:/work "${envs[@]}" "${SHOTWELL_BENCH_IMAGE:-shotwell-bench:p8}" bash -c '
    set -u
    for side in A:'"$a"' B:'"$b"'; do
        tag="${side%%:*}"; build="${side#*:}"
        KEEP_DIR=/work/cam2-import-$tag CAM_TIMEOUT=900 /repro/run-camera2.sh "$build" /work/cam2-import-$tag.out
        echo "$tag $build: $(cat /work/cam2-import-$tag.out.exit) $(cat /work/cam2-import-$tag.out.report.json.import.json 2>/dev/null || echo "no import report")"
    done
    python3 -I /bench/equiv.py /work/cam2-import-A /work/cam2-import-B'
