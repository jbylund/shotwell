#!/bin/bash
# Host side. Behaviour matrix for the camera pipeline stack; builds from cam2-build.sh
# (control s1 s3 s4 s5 s5k s3p s3xp). Output in $OUT (default /private/tmp/cam2out/behavior).
#   page dump identical to control: 3 cards x builds
#   scripted cancel (500 items on the JPEG cards, 40 on the pair card)
#   tiny byte budgets (s5k), and the in-flight cancel probe (s3p with step 02, s3xp without)
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
OUT="${OUT:-/private/tmp/cam2out/behavior}"; mkdir -p "$OUT"
run() { "$here/cam2-run.sh" "$@" >/dev/null 2>"$OUT/last.err" || { echo "run failed: $*"; cat "$OUT/last.err"; }; }
cardvol() { case "$1" in A) echo shotwell-bench-camera;; R) echo shotwell-bench-camera-realuniq;; P) echo shotwell-bench-camera-pairs;; esac; }
cutat() { case "$1" in P) echo 40;; *) echo 500;; esac; }
norm() { { cat "$1"; sed -E 's/^.*\[(WRN|CRT)\] /[\1] /' "${1%.stderr.log}.shotwell.log" | grep -E '^\[(WRN|CRT)\]'; } | sed -E 's/^L [0-9]+ //; s/^\(shotwell:[0-9]+\): //; s/[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]+//; s/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]+//; s#/tmp/camrun\.[A-Za-z0-9]+#/tmp/camrun#g; s/shotwell:[0-9]+/shotwell/' | grep -E 'WARNING|CRITICAL|Warning|\[WRN\]|\[CRT\]|\[ERR\]' | sort | uniq -c; }
for c in A R P; do
  for b in control s1 s3 s4 s5; do
    run $b $(cardvol $c) "$OUT" "$c-$b"
    run $b $(cardvol $c) "$OUT" "$c-$b-cancel" SHOTWELL_BENCH_CANCEL_AFTER=$(cutat $c)
  done
  for b in 1 1048576; do
    run s5k $(cardvol $c) "$OUT" "$c-s5k-budget$b" SHOTWELL_BENCH_BYTE_BUDGET=$b
    run s5k $(cardvol $c) "$OUT" "$c-s5k-budget$b-cancel" SHOTWELL_BENCH_BYTE_BUDGET=$b SHOTWELL_BENCH_CANCEL_AFTER=$(cutat $c)
  done
done
for b in s3p s3xp; do run $b $(cardvol A) "$OUT" "A-$b-probe" SHOTWELL_BENCH_PROBE_AT=2000; done
for f in "$OUT"/*.stderr.log; do norm "$f" > "${f%.stderr.log}.warn"; done
{
printf '%-26s %-6s %-6s %-9s %-8s %s\n' run items busy cancelled at_cancel "exit | dump vs control | warnings vs control"
for r in "$OUT"/*.report.json; do
  t=$(basename "$r" .report.json); c=${t%%-*}; base="$OUT/$t"
  items=$(sed -E 's/.*"items": ([0-9]+).*/\1/' "$r"); busy=$(sed -E 's/.*"busy": ([a-z]+).*/\1/' "$r")
  canc=$(sed -E 's/.*"cancelled": ([a-z]+).*/\1/' "$r"); atc=$(sed -E 's/.*"items_at_cancel": (-?[0-9]+).*/\1/' "$r")
  ex=$(cut -d' ' -f1-2 "$base.exit")
  case "$t" in *cancel*|*probe*) ref="$OUT/$c-control-cancel";; *) ref="$OUT/$c-control";; esac
  if [[ "$t" == *cancel* || "$t" == *probe* ]]; then d="-"; else cmp -s "$base.dump" "$OUT/$c-control.dump" && d="dump=same" || d="dump=DIFFERENT"; fi
  diff -q "$base.warn" "$ref.warn" >/dev/null && w="warn=same" || w="warn=DIFFERENT"
  extra=""; [ -f "$r.budget" ] && extra="$(cat "$r.budget")"; [ -f "$r.probe" ] && extra="$(cat "$r.probe")"
  printf '%-26s %-6s %-6s %-9s %-8s %s | %s | %s %s\n' "$t" "$items" "$busy" "$canc" "$atc" "$ex" "$d" "$w" "$extra"
done
} | tee "$OUT/summary.txt"
