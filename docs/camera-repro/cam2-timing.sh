#!/bin/bash
# Host side. Interleaved timing runs: cam2-timing.sh CARD_LETTER ROUNDS "BUILD..." OUTDIR
# Appends "card round build items init_listing preview_pass total load1" to OUTDIR/timing.tsv
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
c="$1"; rounds="$2"; builds="$3"; out="$4"; mkdir -p "$out"
case "$c" in A) vol=shotwell-bench-camera;; R) vol=shotwell-bench-camera-realuniq;; P) vol=shotwell-bench-camera-pairs;; esac
for r in $(seq 1 "$rounds"); do
  load=$(uptime | sed -E 's/.*load averages?: ([0-9.]+).*/\1/')
  for b in $builds; do
    "$here/cam2-run.sh" $b $vol "$out/raw" "$c-$b-$r" >/dev/null 2>&1
    j="$out/raw/$c-$b-$r.report.json"
    python3 - "$j" "$c" "$r" "$b" "$load" >> "$out/timing.tsv" <<'PY'
import json,sys
j=json.load(open(sys.argv[1])); c,r,b,l=sys.argv[2:6]
print("\t".join([c,r,b,str(j["items"]),str(j["init_listing_s"]),str(j["preview_pass_s"]),str(j["total_s"]),l]))
PY
  done
done
