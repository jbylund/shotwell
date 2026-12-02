#!/usr/bin/env python3
# A call tree (outermost first) from a `perf script -F time,ip,sym` dump, under a chain of frames.
#
#   proftree.py SCRIPT SECONDS DEPTH MIN_SHARE_PERCENT FRAME [FRAME ...]
#
# Only the samples before the first one whose stack holds library_window_present are used (the
# window is presented, and import_start_s read, right after that call). SECONDS is the time those
# samples stand for (import_start_s), so that each node prints as seconds.
import collections
import sys

sys.argv, args = sys.argv[:2], sys.argv[2:]
exec(open(__file__.replace("proftree.py", "prof.py")).read().split("def main")[0])
samples = read(sys.argv[1])
cut = next((i for i, (_, s) in enumerate(samples) if "library_window_present" in s), len(samples))
stacks = [list(reversed(s)) for _, s in samples[:cut]]
n = len(stacks)
secs, depth, minshare = float(args[0]), int(args[1]), float(args[2])
chain = args[3:]


def rec(path, level):
    c = collections.Counter()
    for r in stacks:
        for i in range(len(r) - len(path)):
            if r[i:i + len(path)] == path:
                c[r[i + len(path)]] += 1
                break
    for k, v in c.most_common(12):
        if 100.0 * v / n < minshare:
            continue
        print("  " * level + "%5.2f s  %s" % (secs * v / n, k))
        if level < depth:
            rec(path + [k], level + 1)


rec(chain, 0)
