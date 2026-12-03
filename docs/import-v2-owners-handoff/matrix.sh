#!/bin/bash
# matrix.sh BASE BUILD [CASES]: the matrix under the bench lock's caller
set -uo pipefail
cd ~/scratch/shotwell-owners
export THUMBNAIL_TOLERANCE=8 SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 TMPDIR=/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad/own/tmp
mkdir -p "$TMPDIR"
base="$1"; build="$2"; shift 2
build-aux/bench/equiv-matrix.sh --baseline "$base" "$build" "$@" 2>&1 | cut -c1-600
