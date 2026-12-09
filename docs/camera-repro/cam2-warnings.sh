#!/bin/bash
# Host side. Warnings of runs with and without a cancel, with the exit delayed so that jobs still in flight after
# the cancel can log. Builds dc (control) d1 d3 d4 d5 d6 d7; cards A R P M. Output in $OUT.
#   normal runs: the whole warning set must be equal to the control's
#   cancel runs: the camera warnings (everything except the exiv2 parse noise, whose count depends on how
#   many files were parsed before the cancel) must be equal to the control's
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
OUT="${OUT:-/private/tmp/cam2out/warnings}"; mkdir -p "$OUT"
cardvol() { case "$1" in A) echo shotwell-bench-camera;; R) echo shotwell-bench-camera-realuniq;; P) echo shotwell-bench-camera-pairs;; M) echo shotwell-bench-camera-mixed;; esac; }
cutat() { case "$1" in P) echo 40;; M) echo 30;; *) echo 500;; esac; }
listat() { case "$1" in P) echo 8;; M) echo 5;; *) echo 100;; esac; }
norm() { sed -E 's/^.*\[(WRN|CRT)\] /[\1] /' "$1.shotwell.log" | grep -E '^\[(WRN|CRT)\]' | sed -E 's#/tmp/camrun\.[A-Za-z0-9]+#/tmp/camrun#g; s/\.vala:[0-9]+:/.vala:/' | sort | uniq -c; }
camera_only() { grep -v -E 'Directory |entry 0x|pointer references|Failed to query fs type|Tag |Exif' ; }
if [ -z "${REPORT_ONLY:-}" ]; then
for c in A R P M; do
  for b in ${BUILDS:-dc d1 d3 d4 d5 d6 d7}; do
    [ -f "$OUT/$c-$b.exit" ] || "$here/cam2-run.sh" $b $(cardvol $c) "$OUT" "$c-$b" >/dev/null 2>&1
    [ -f "$OUT/$c-$b-cancel.exit" ] || "$here/cam2-run.sh" $b $(cardvol $c) "$OUT" "$c-$b-cancel" SHOTWELL_BENCH_CANCEL_AFTER=$(cutat $c) SHOTWELL_BENCH_EXIT_DELAY_MS=2500 >/dev/null 2>&1
    [ -f "$OUT/$c-$b-listcancel.exit" ] || "$here/cam2-run.sh" $b $(cardvol $c) "$OUT" "$c-$b-listcancel" SHOTWELL_BENCH_CANCEL_LISTING_MS=$(listat $c) SHOTWELL_BENCH_EXIT_DELAY_MS=2500 >/dev/null 2>&1
  done
done
fi
for c in A R P M; do
  for b in ${BUILDS:-dc d1 d3 d4 d5 d6 d7}; do
    for k in "" -cancel -listcancel; do norm "$OUT/$c-$b$k" > "$OUT/$c-$b$k.warn"; camera_only < "$OUT/$c-$b$k.warn" > "$OUT/$c-$b$k.cam"; done
  done
  for b in ${CMP:-d1 d3 d4 d5 d6 d7}; do
    diff -q "$OUT/$c-$b.warn" "$OUT/$c-dc.warn" >/dev/null && n=same || n=DIFFERENT
    diff -q "$OUT/$c-$b-cancel.cam" "$OUT/$c-dc-cancel.cam" >/dev/null && cc=same || cc=DIFFERENT
    diff -q "$OUT/$c-$b-listcancel.cam" "$OUT/$c-dc-listcancel.cam" >/dev/null && lc=same || lc=DIFFERENT
    echo "$c-$b: normal run warnings $n | cancel (preview pass) camera warnings $cc ($(wc -l < $OUT/$c-$b-cancel.cam) kinds) | cancel (listing) $lc ($(wc -l < $OUT/$c-$b-listcancel.cam) kinds)"
  done
done | tee "$OUT/summary.txt"
