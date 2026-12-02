#!/usr/bin/env python3
# Medians of import_start_s by build and snapshot from STARTUP lines, the change against a baseline,
# and whether every fingerprint equals the baseline's.
#
#   startup-table.py [--max-host PERCENT] BASELINE FILE...
#
# Lines of builds that print no fingerprint are compared on time only. --max-host: a run whose line
# says host=N (the peak %CPU of the other processes of the host during the run) with N at or above
# PERCENT is disturbed; it is listed in brackets and left out of the median.
import collections
import json
import re
import statistics
import sys

args = sys.argv[1:]
max_host = None
if args[0] == "--max-host":
    max_host = float(args[1])
    args = args[2:]
base = args[0]
skipped = collections.defaultdict(list)
times = collections.defaultdict(list)
fps = collections.defaultdict(set)
hosts = collections.defaultdict(list)
for path in args[1:]:
    for line in open(path):
        if not line.startswith("STARTUP"):
            continue
        kv = dict(re.findall(r"(\w+)=(\S+)", re.sub(r" fingerprint=\{.*?\}", "", line)))
        key = (kv["snapshot"], kv["build"])
        if max_host is not None and float(kv.get("host", 0)) >= max_host:
            skipped[key].append(float(kv["import_start_s"]))
            continue
        times[key].append(float(kv["import_start_s"]))
        if "host" in kv:
            hosts[key].append(kv["host"])
        m = re.search(r" fingerprint=(\{.*?\})", line)
        if m:
            fps[key].add(json.dumps(json.loads(m.group(1)), sort_keys=True))

for snap in sorted({s for s, _ in times}):
    b = times.get((snap, base))
    bmed = statistics.median(b) if b else None
    bfp = fps.get((snap, base), set())
    print("snapshot %s" % snap)
    for (s, build), t in sorted(times.items(), key=lambda kv: kv[0][1] != base):
        if s != snap:
            continue
        med = statistics.median(t)
        change = "" if bmed is None or build == base else "%+6.1f%%" % (100.0 * (med - bmed) / bmed)
        f = fps.get((s, build), set())
        if not f:
            same = "no fingerprint"
        elif len(f) > 1:
            same = "FINGERPRINT VARIES between runs"
        elif build == base:
            same = "baseline fingerprint"
        else:
            same = "fingerprint equal" if f == bfp else "FINGERPRINT DIFFERS"
        sk = "".join(" [%.2f]" % x for x in skipped.get((s, build), []))
        print("  %-12s median %6.2f s  %s  n=%d  runs %s%s  %s" % (build, med, change, len(t),
            " ".join("%.2f" % x for x in t), sk, same))
