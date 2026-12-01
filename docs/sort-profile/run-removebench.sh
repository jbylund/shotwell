#!/bin/bash
# run-removebench.sh WORKTREE_WITH_NEW_SORTEDLIST OUTDIR
# Builds removebench against upstream/master's SortedList (renamed OldSortedList) and the SortedList of
# WORKTREE, in the shotwell-bench:p8 image, and runs it for N = 1000, 10000, 100000 (SIZES to change).
set -euo pipefail
new_tree="$1"; out="$2"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$out"
git -C "$new_tree" show upstream/master:src/SortedList.vala | sed 's/SortedList/OldSortedList/g; s/Comparator/OldComparator/g' > "$out/OldSortedList.vala"
cp "$new_tree/src/SortedList.vala" "$out/SortedList.vala"
docker run --rm -v "$out:/o" -v "$here:/h:ro" shotwell-bench:p8 sh -c \
    "cd /o && valac --pkg gee-0.8 --pkg gio-2.0 -X -O2 -X -w -X -Wno-error=incompatible-pointer-types -o removebench /h/removebench.vala OldSortedList.vala SortedList.vala"
: > "$out/results.tsv"
for n in ${SIZES:-1000 10000 100000}; do
    docker run --rm -v "$out:/o" shotwell-bench:p8 /o/removebench "${LABEL:-run}" $n "${REPEATS:-5}" >> "$out/results.tsv"
done
cat "$out/results.tsv"
