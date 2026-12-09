#!/bin/bash
# crash4.sh BUILD: the four crash cases of the last round
set -uo pipefail
B="$1"
cd ~/scratch/shotwell-owners
export SHOTWELL_BENCH_IMAGE=shotwell-bench:p8
c=build-aux/bench/crash-check.sh
for spec in "real3k 700" "rawjpeg600 1500" "real3k 1500 SHOTWELL_BENCHMARK_LAZY_JOBS=1" "rawjpeg600 2000 SHOTWELL_BENCHMARK_LAZY_JOBS=1" "s1-n99-pairs 600 SHOTWELL_BENCHMARK_LAZY_JOBS=1"; do
  set -- $spec
  echo "##### $spec"
  "$c" "$B" "$@" 2>&1 | tail -4
  echo "exit ${PIPESTATUS[0]}"
done
