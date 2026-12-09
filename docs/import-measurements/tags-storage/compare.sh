#!/bin/bash
# Interleaved comparison of the baseline (schema 25 snapshots cv2t-*) with the tag rows (schema 26 snapshots t26-*):
#   tags-storage/compare.sh ROUNDS
# Output: tags-storage/compare-startup.txt (STARTUP lines) and compare-ops.txt (TAGTEST lines of the 10,000-photo timings)
set -u
cd "$(dirname "$0")/.."
export OUT="${OUT:-$PWD/../../startup-results-tags}" FINGERPRINT=0
rounds="${1:-3}"
for r in $(seq "$rounds"); do
    for n in tags-heavy-100000 tags-light-100000 tags-heavy-300000 tags-heavy-1000000 tags-light-1000000 100000 1000000; do
        TAGTEST=0 ./run-startup.sh run tags-base cv2t-$n 1 2>&1 | /usr/bin/grep -E "^STARTUP" >> tags-storage/compare-startup.txt
        TAGTEST=0 ./run-startup.sh run tags-s3 t26-$n 1 2>&1 | /usr/bin/grep -E "^STARTUP" >> tags-storage/compare-startup.txt
    done
    TAGTEST=2 ./run-startup.sh run tags-base cv2t-tags-heavy-300000 1 2>&1 | /usr/bin/grep -E "^TAGTEST" >> tags-storage/compare-ops.txt
    TAGTEST=2 ./run-startup.sh run tags-s2 t26a-tags-heavy-300000 1 2>&1 | /usr/bin/grep -E "^TAGTEST" >> tags-storage/compare-ops.txt
    TAGTEST=2 ./run-startup.sh run tags-s3 t26-tags-heavy-300000 1 2>&1 | /usr/bin/grep -E "^TAGTEST" >> tags-storage/compare-ops.txt
done
echo done >> tags-storage/compare-startup.txt
