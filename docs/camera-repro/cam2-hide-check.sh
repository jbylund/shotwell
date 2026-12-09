#!/bin/bash
# Host side. docs/camera-repro/cam2-hide-check.sh SEED_BUILD BUILD_A BUILD_B CARD_VOLUME
#
# What "Hide imported" hides, by two builds, on one library: SEED_BUILD imports the card, the library is
# arranged (hide-check-arrange.py: photos in the trash, offline and removed, RAW files matched only by name and
# size, videos in the trash and of another size), and each build then shows the card on a copy of that library
# (at the same path, so that its files are where the rows say) with Hide imported on, and imports what it
# shows. Each item's answer is written at the end of the preview pass and after the import (cam2-hide-check.patch,
# on top of cam2-import.patch and cam2-hide-measure.patch), and the two builds' answers are compared.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
seed="$1"; a="$2"; b="$3"; card="$4"
docker run --rm -v shotwell-bench-builds:/builds:ro -v "$card":/camera:ro -v "$here":/repro:ro \
    -v shotwell-bench-work:/work -e SHOTWELL_BENCH_IMPORT=1 "${SHOTWELL_BENCH_IMAGE:-shotwell-bench:p8}" bash -c '
    set -u
    rm -rf /work/hidecheck-run /work/hidecheck-seed
    KEEP_DIR=/work/hidecheck-run CAM_TIMEOUT=900 /repro/run-camera2.sh '"$seed"' /work/hidecheck-seed.out
    echo "seed '"$seed"': $(cat /work/hidecheck-seed.out.exit) $(cat /work/hidecheck-seed.out.report.json.import.json)"
    python3 -I /repro/hide-check-arrange.py /work/hidecheck-run
    cp -a /work/hidecheck-run /work/hidecheck-seed
    for side in A:'"$a"' B:'"$b"'; do
        tag="${side%%:*}"; build="${side#*:}"
        rm -rf /work/hidecheck-run; cp -a /work/hidecheck-seed /work/hidecheck-run
        KEEP_DIR=/work/hidecheck-run REUSE_DIR=1 SHOTWELL_BENCH_HIDE=1 SHOTWELL_BENCH_HIDE_CHECK=/work/hidecheck-$tag \
            CAM_TIMEOUT=900 /repro/run-camera2.sh "$build" /work/hidecheck-$tag.out
        echo "$tag $build: $(cat /work/hidecheck-$tag.out.exit) $(cat /work/hidecheck-$tag.out.report.json.import.json 2>/dev/null || echo "no import report")"
        for when in before after; do
            f=/work/hidecheck-$tag.$when
            if test -e "$f"; then
                echo "  $when: $(grep -c " imported " "$f") imported, $(grep -c " new " "$f") new, $(tail -1 "$f")"
            else
                echo "  $when: no dump"
            fi
        done
    done
    # the answers (imported or new, and the counts of the view), then the files named as the duplicates
    for when in before after; do
        if cmp -s <(cut -d" " -f1,2 /work/hidecheck-A.$when | sort) <(cut -d" " -f1,2 /work/hidecheck-B.$when | sort); then
            echo "$when answers: SAME"
        else
            echo "$when answers: DIFFERENT"
            diff <(cut -d" " -f1,2 /work/hidecheck-A.$when | sort) <(cut -d" " -f1,2 /work/hidecheck-B.$when | sort) | head -20
        fi
        if cmp -s <(sort /work/hidecheck-A.$when) <(sort /work/hidecheck-B.$when); then
            echo "$when duplicates: SAME"
        else
            echo "$when duplicates: $(diff <(sort /work/hidecheck-A.$when) <(sort /work/hidecheck-B.$when) | grep -c "^<") lines differ"
            diff <(sort /work/hidecheck-A.$when) <(sort /work/hidecheck-B.$when) | head -6
        fi
    done'
