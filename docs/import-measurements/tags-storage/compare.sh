#!/bin/bash
# Interleaved comparison of the baseline (schema 25 snapshots cv2t-*) with the tag rows (schema 26 snapshots t26-*):
#   tags-storage/compare.sh ROUNDS
# Output: tags-storage/compare-startup.txt (STARTUP lines) and compare-rss.txt (peak RSS before import, MB, of each run).
# The 10,000-photo operations are run apart (TAGTEST=2 MONITOR=0 TAGN=10000 ./run-startup.sh run BUILD SNAPSHOT 1).
set -u
cd "$(dirname "$0")/.."
export OUT="${OUT:-$PWD/../../startup-results-tags}" FINGERPRINT=0
rounds="${1:-3}"
one() { # BUILD SNAPSHOT
    TAGTEST=0 ./run-startup.sh run "$1" "$2" 1 2>&1 | /usr/bin/grep -E "^STARTUP" >> tags-storage/compare-startup.txt
    python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); print(sys.argv[2], sys.argv[3], d['peak_rss_mb_before_import'])" \
        "$OUT/startup-$2-$1-1.json" "$1" "$2" >> tags-storage/compare-rss.txt
}
for r in $(seq "$rounds"); do
    for n in tags-heavy-100000 tags-light-100000 tags-heavy-300000 tags-heavy-1000000 tags-light-1000000 100000 1000000; do
        one tags-base cv2t-$n
        one tags-s3 t26-$n
    done
done
echo done >> tags-storage/compare-startup.txt
