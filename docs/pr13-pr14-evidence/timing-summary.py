#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
# Median and spread (min..max) per build and mode of the result files of timing-matrix.sh,
# printed as markdown tables, plus the change of #13 and #14 against master (medians).
#   timing-summary.py RESULT_JSON_DIR
import glob, json, os, statistics as st, sys
rows = {}
for f in sorted(glob.glob(os.path.join(sys.argv[1], "*.json"))):
    if f.endswith(".shotwell.json"):
        continue
    r = json.load(open(f))
    s = r.get("shotwell", {})
    if "wall_s" not in s or not r.get("ok"):
        print("skipped (not ok):", f)
        continue
    lag = s["main_loop_lag"]
    rows.setdefault((r["mode"], r["build"]), []).append({
        "wall": s["wall_s"], "cpu": r["cgroup"].get("container_cpu_s_during_import"),
        "stall_max": lag["max_s"], "stall_total": lag["stall_total_over_20ms_s"],
        "first": s["first_imported_s"]})
builds = ["d-master", "d-13", "d-14"]
metrics = [("wall", "Wall (s)"), ("cpu", "CPU of the container (s)"), ("stall_max", "Longest main-loop stall (s)"),
           ("stall_total", "Main-thread stalls over 20 ms, total (s)"), ("first", "First photo shown (s)")]
def cell(v):
    return "%.2f (%.2f..%.2f)" % (st.median(v), min(v), max(v))
for mode in ("unthrottled", "sd-uhs2", "sd-slow"):
    n = {b: len(rows.get((mode, b), [])) for b in builds}
    print("\n### %s (runs: master %d, #13 %d, #14 %d); median (min..max)\n" % (mode, n["d-master"], n["d-13"], n["d-14"]))
    print("| | master | #13 | #14 | #13 vs master | #14 vs master | #14 vs #13 |")
    print("|---|---|---|---|---|---|---|")
    for key, label in metrics:
        vals = {b: [x[key] for x in rows.get((mode, b), []) if x[key] is not None] for b in builds}
        if not all(vals.values()):
            continue
        m = {b: st.median(vals[b]) for b in builds}
        pct = lambda a, b: "%+.0f%%" % (100 * (m[a] / m[b] - 1)) if m[b] else "n/a"
        print("| %s | %s | %s | %s | %s | %s | %s |" % (label, cell(vals["d-master"]), cell(vals["d-13"]), cell(vals["d-14"]),
              pct("d-13", "d-master"), pct("d-14", "d-master"), pct("d-14", "d-13")))
