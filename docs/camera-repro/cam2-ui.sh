#!/bin/bash
# Host side. UI checks in the headless weston session (builds uc u1 u3 u4 u5 from cam2-build.sh with the UI hooks):
#   end state of the page: view count, search filter, hide-imported toggle, select-all sensitivity
#   screenshots of the whole window (mid pass, end, search applied, just before the Cancel button is pressed)
#   the real Cancel button (button.activate()) after N items
#   the view count over time (items appear in batches)
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
OUT="${OUT:-/private/tmp/cam2out/ui}"; mkdir -p "$OUT"
for b in uc u1 u3 u4 u5 q8; do
  "$here/cam2-run.sh" $b shotwell-bench-camera "$OUT" A-$b SHOTWELL_BENCH_UI=1 SHOTWELL_BENCH_UI_SEARCH=img_01 SHOTWELL_BENCH_SHOTS=/out/A-$b >/dev/null 2>&1
  "$here/cam2-run.sh" $b shotwell-bench-camera-pairs "$OUT" P-$b SHOTWELL_BENCH_UI=1 SHOTWELL_BENCH_UI_SEARCH=canon SHOTWELL_BENCH_SHOTS=/out/P-$b >/dev/null 2>&1
  "$here/cam2-run.sh" $b shotwell-bench-camera "$OUT" A-$b-button SHOTWELL_BENCH_UI=1 SHOTWELL_BENCH_UI_BUTTON=1 SHOTWELL_BENCH_CANCEL_AFTER=500 SHOTWELL_BENCH_SHOTS=/out/A-$b-button >/dev/null 2>&1
  "$here/cam2-run.sh" $b shotwell-bench-camera-pairs "$OUT" P-$b-button SHOTWELL_BENCH_UI=1 SHOTWELL_BENCH_UI_BUTTON=1 SHOTWELL_BENCH_CANCEL_AFTER=40 SHOTWELL_BENCH_SHOTS=/out/P-$b-button >/dev/null 2>&1
done
python3 - "$OUT" <<'PY'
import sys, glob, os, csv
out = sys.argv[1]
for card in ("A", "P"):
    for kind in ("", "-button"):
        print("== card %s%s" % (card, kind or ""))
        ref = None
        for b in ("uc", "u1", "u3", "u4", "u5", "q8"):
            base = "%s/%s-%s%s" % (out, card, b, kind)
            ui = open(base + ".report.json.ui").read() if os.path.exists(base + ".report.json.ui") else "(missing)"
            rows = [r for r in csv.DictReader(open(base + ".report.json.timeline"))] if os.path.exists(base + ".report.json.timeline") else []
            counts = [int(r["count"]) for r in rows]
            steps = sorted({b2 - a for a, b2 in zip(counts, counts[1:]) if b2 > a})
            incr = sum(1 for a, b2 in zip(counts, counts[1:]) if b2 > a)
            shots = sorted(os.path.basename(p) for p in glob.glob(base + "-*.png"))
            same = ""
            if ref is None: ref = ui
            else: same = "ui text same as uc" if ui == ref else "ui text DIFFERS"
            print("  %s: %d count changes seen in %d ms; step sizes %s; shots %s; %s" % (b, incr, int(rows[-1]["ms"]) if rows else 0, steps[:6] + (["..."] if len(steps) > 6 else []), shots, same))
            if b == "uc" or same == "ui text DIFFERS":
                for line in ui.strip().splitlines(): print("     " + line)
PY
