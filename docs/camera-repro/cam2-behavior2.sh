#!/bin/bash
# Host side. Behaviour matrix for steps 06/07 against the control, with the UI hooks:
#   builds fc (control) f5 f6 f7 f7k (f7 with the budget knobs); cards A R P M (M: JPEGs, videos, RAW+JPEG pairs)
#   page dump vs control, cancel during the preview pass, cancel during the listing, tiny byte budgets
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
OUT="${OUT:-/private/tmp/cam2out/behavior2}"; mkdir -p "$OUT"
run() { "$here/cam2-run.sh" "$@" >/dev/null 2>"$OUT/last.err" || { echo "run failed: $*"; cat "$OUT/last.err"; }; }
cardvol() { case "$1" in A) echo shotwell-bench-camera;; R) echo shotwell-bench-camera-realuniq;; P) echo shotwell-bench-camera-pairs;; M) echo shotwell-bench-camera-mixed;; esac; }
cutat() { case "$1" in P) echo 40;; M) echo 30;; *) echo 500;; esac; }
listat() { case "$1" in P) echo 8;; M) echo 5;; *) echo 100;; esac; }
norm() { { cat "$1"; sed -E 's/^.*\[(WRN|CRT)\] /[\1] /' "${1%.stderr.log}.shotwell.log" | grep -E '^\[(WRN|CRT)\]'; } | sed -E 's/^L [0-9]+ //; s/^\(shotwell:[0-9]+\): //; s/[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]+//; s/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]+//; s#/tmp/camrun\.[A-Za-z0-9]+#/tmp/camrun#g; s/shotwell:[0-9]+/shotwell/' | grep -E 'WARNING|CRITICAL|Warning|\[WRN\]|\[CRT\]|\[ERR\]' | sort | uniq -c; }
for c in A R P M; do
  for b in ${BUILDS:-fc f5 f6 f7}; do
    run $b $(cardvol $c) "$OUT" "$c-$b"
    run $b $(cardvol $c) "$OUT" "$c-$b-cancel" SHOTWELL_BENCH_CANCEL_AFTER=$(cutat $c)
    run $b $(cardvol $c) "$OUT" "$c-$b-listcancel" SHOTWELL_BENCH_CANCEL_LISTING_MS=$(listat $c)
  done
  for bud in 1 1048576; do
    run ${KBUILD:-f7k} $(cardvol $c) "$OUT" "$c-f7k-budget$bud" SHOTWELL_BENCH_BYTE_BUDGET=$bud
    run ${KBUILD:-f7k} $(cardvol $c) "$OUT" "$c-f7k-budget$bud-cancel" SHOTWELL_BENCH_BYTE_BUDGET=$bud SHOTWELL_BENCH_CANCEL_AFTER=$(cutat $c)
  done
done
for f in "$OUT"/*.stderr.log; do norm "$f" > "${f%.stderr.log}.warn"; done
{
printf '%-26s %-6s %-6s %-9s %-8s %s\n' run items busy cancelled at_cancel "exit | dump vs control | warnings vs control"
for r in "$OUT"/*.report.json; do
  t=$(basename "$r" .report.json); c=${t%%-*}; base="$OUT/$t"
  items=$(sed -E 's/.*"items": ([0-9]+).*/\1/' "$r"); busy=$(sed -E 's/.*"busy": ([a-z]+).*/\1/' "$r")
  canc=$(sed -E 's/.*"cancelled": ([a-z]+).*/\1/' "$r"); atc=$(sed -E 's/.*"items_at_cancel": (-?[0-9]+).*/\1/' "$r")
  ex=$(cut -d' ' -f1-2 "$base.exit")
  case "$t" in *listcancel*) ref="$OUT/$c-fc-listcancel";; *cancel*) ref="$OUT/$c-fc-cancel";; *) ref="$OUT/$c-fc";; esac
  if [[ "$t" == *cancel* ]]; then d="-"; else cmp -s "$base.dump" "$OUT/$c-fc.dump" && d="dump=same" || d="dump=DIFFERENT"; fi
  diff -q "$base.warn" "$ref.warn" >/dev/null && w="warn=same" || w="warn=DIFFERENT"
  extra=""; [ -f "$r.budget" ] && extra="$(cat "$r.budget")"
  printf '%-26s %-6s %-6s %-9s %-8s %s | %s | %s %s\n' "$t" "$items" "$busy" "$canc" "$atc" "$ex" "$d" "$w" "$extra"
done
} | tee "$OUT/summary.txt"
