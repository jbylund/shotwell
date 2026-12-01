#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
# Wall time, container CPU and main-thread numbers of the single unthrottled runs that
# equiv-matrix.sh made (one run per build and developer, two for master). NOT a measurement:
# the Mac was not quiet (1-minute load 3 to 7) and there is no repeat.
#   indicative-from-equiv.py equiv-results/json
import glob, json, os, sys
rows = []
for f in sorted(glob.glob(os.path.join(sys.argv[1], "*.json"))):
    if f.endswith(".shotwell.json"):
        continue
    r = json.load(open(f)); s = r["shotwell"]; lag = s["main_loop_lag"]
    rows.append((s["default_raw_developer"], r["build"], os.path.basename(f)[:15], s["wall_s"],
                 r["cgroup"]["container_cpu_s_during_import"], lag["max_s"], lag["stall_total_over_20ms_s"], s["first_imported_s"]))
print("| Developer | Build | Run (time) | Wall (s) | CPU (s) | Longest stall (s) | Stalls >20 ms total (s) | First photo (s) |")
print("|---|---|---|---|---|---|---|---|")
for d in ("CAMERA", "EMBEDDED", "SHOTWELL"):
    for x in sorted((r for r in rows if r[0] == d), key=lambda r: (["d-master", "d-13", "d-14"].index(r[1]), r[2])):
        print("| %s | %s | %s | %.1f | %.1f | %.2f | %.2f | %.1f |" % x)
