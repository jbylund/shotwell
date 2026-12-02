#!/usr/bin/env python3
# cam2-timing-summary.py timing.tsv : medians per card and build
import sys, statistics as st, collections
d = collections.defaultdict(list)
order = []
for line in open(sys.argv[1]):
    c, r, b, items, il, pp, tot, load = line.rstrip("\n").split("\t")
    k = (c, b)
    if k not in d: order.append(k)
    d[k].append((float(il), float(pp), float(tot), float(load)))
print("%-5s %-8s %3s  %8s  %8s  %8s   %s" % ("card", "build", "n", "init+lst", "preview", "total", "preview min..max / load range"))
for c, b in order:
    v = d[(c, b)]
    print("%-5s %-8s %3d  %7.2fs  %7.2fs  %7.2fs   %.2f..%.2f / %.1f..%.1f" % (c, b, len(v), st.median(x[0] for x in v), st.median(x[1] for x in v), st.median(x[2] for x in v), min(x[1] for x in v), max(x[1] for x in v), min(x[3] for x in v), max(x[3] for x in v)))
