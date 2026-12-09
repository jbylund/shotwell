#!/bin/bash
# cam-runs.sh A B N SELF: N runs of A against B with the order alternated, then SELF runs of B against itself
set -uo pipefail
cd ~/scratch/shotwell-owners
a="$1"; b="$2"; n="$3"; self="$4"
for i in $(seq 1 "$n"); do
  if [ $((i % 2)) = 1 ]; then x=$a; y=$b; else x=$b; y=$a; fi
  echo "##### run $i: A=$x B=$y"
  docs/camera-repro/cam2-import.sh "$x" "$y" shotwell-bench-camera-pairs 2>&1 | tail -8
done
for i in $(seq 1 "$self"); do
  echo "##### self $i: A=$b B=$b"
  docs/camera-repro/cam2-import.sh "$b" "$b" shotwell-bench-camera-pairs 2>&1 | tail -8
done
