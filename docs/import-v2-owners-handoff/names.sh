#!/bin/bash
# names.sh BASE BUILD: the names and modes of the files in the library after each case, BASE against BUILD
set -uo pipefail
S=/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad
cd ~/scratch/shotwell-owners/build-aux/bench
export SHOTWELL_BENCH_IMAGE=shotwell-bench:p8
base="$1"; build="$2"
one() { local set="$1"; shift; ./run.sh --mode unthrottled --keep --no-decode-bound --set "$set" --out $S/own/tmp/names "$@" 2>&1 | awk '/^kept / {print $2}'; }
list() { docker run --rm -v shotwell-bench-work:/work shotwell-bench:p8 sh -c "cd $1/home/Pictures && find . -type f -printf '%p %m\n' | sort"; }
for c in collide-pairs collide-pairs:SHOTWELL_BENCHMARK_LAZY_JOBS=1 ambiguous ambiguous:SHOTWELL_BENCHMARK_LAZY_JOBS=1 collide collide:SHOTWELL_BENCHMARK_LAZY_JOBS=1; do
  for w in 1 0; do
    set_="${c%%:*}"; args=()
    [ "$c" != "$set_" ] && args+=(--env "${c#*:}")
    [ "$w" = 1 ] && args+=(--env SHOTWELL_IMPORT_WORKERS=1 --env SHOTWELL_HASH_THREADS=1)
    a="$(one "$set_" "${args[@]}" "$base")"
    b="$(one "$set_" "${args[@]}" "$build")"
    echo "##### $c workers=$([ $w = 1 ] && echo 1 || echo default)"
    list "$a" > $S/own/tmp/names-a.txt; list "$b" > $S/own/tmp/names-b.txt
    echo "$(wc -l < $S/own/tmp/names-a.txt) files in $base, $(wc -l < $S/own/tmp/names-b.txt) in $build"
    diff $S/own/tmp/names-a.txt $S/own/tmp/names-b.txt && echo "names and modes: the same"
    [ "$set_" = collide-pairs ] && { echo "-- $build:"; cat $S/own/tmp/names-b.txt; }
    echo "kept: $a $b"
  done
done
