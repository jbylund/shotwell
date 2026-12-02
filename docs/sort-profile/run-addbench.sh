#!/bin/bash
# run-addbench.sh WORKTREE_WITH_NEW_SORTEDLIST OUTDIR [LIMIT...]
# Builds addbench against upstream/master's SortedList (renamed OldSortedList) and the SortedList of WORKTREE
# (REWRITE_COST_PER_MOVE replaced by each LIMIT), in the shotwell-bench:p8 image, and runs it for N = 1000, 10000, 100000.
set -euo pipefail
new_tree="$1"; out="$2"; shift 2
limits=("${@:-64}")
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$out"
git -C "$new_tree" show upstream/master:src/SortedList.vala | sed 's/SortedList/OldSortedList/g; s/Comparator/OldComparator/g' > "$out/OldSortedList.vala"
for lim in "${limits[@]}"; do
    sed "s/REWRITE_COST_PER_MOVE = [0-9]*/REWRITE_COST_PER_MOVE = $lim/" "$new_tree/src/SortedList.vala" > "$out/SortedList.vala"
    docker run --rm -v "$out:/o" -v "$here:/h:ro" shotwell-bench:p8 sh -c \
        "cd /o && valac --pkg gee-0.8 --pkg gio-2.0 -X -O2 -X -w -X -Wno-error=incompatible-pointer-types -o addbench-$lim /h/addbench.vala OldSortedList.vala SortedList.vala"
    for n in ${SIZES:-1000 10000 100000}; do
        docker run --rm -v "$out:/o" shotwell-bench:p8 /o/addbench-$lim "limit$lim" $n >> "$out/results.tsv"
    done
done
