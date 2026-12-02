#!/usr/bin/env python3
# Inclusive shares and direct children from a `perf script -F time,ip,sym` dump of the main thread.
#
#   prof.py SCRIPT [--until FUNC] [--top N] [--kids FUNC ...] [--seconds S]
#
# --until FUNC: keep only the samples before the first sample whose stack holds FUNC (for
#   example library_window_present: the window is presented and BenchmarkImport.start runs
#   right after it, so the samples before it are import_start_s).
# --seconds S: print the seconds of each share as share times S (for example import_start_s).
# Frames marked "(inlined)" are kept as frames; a function that appears twice in one stack is
# counted once for that stack.
import collections
import re
import sys


def read(path):
    samples, cur, t = [], [], None
    for line in open(path, errors="replace"):
        if line.startswith("\t") or line.startswith(" "):
            m = re.match(r"\s+[0-9a-f]+ (\S+)", line)
            if m:
                cur.append(m.group(1))
        elif line.strip():
            if cur:
                samples.append((t, cur))
            cur = []
            t = float(line.split(":")[0])
    if cur:
        samples.append((t, cur))
    return samples


def main():
    args = sys.argv[1:]
    path = args.pop(0)
    until, top, kids, secs = None, 60, [], None
    while args:
        a = args.pop(0)
        if a == "--until":
            until = args.pop(0)
        elif a == "--top":
            top = int(args.pop(0))
        elif a == "--seconds":
            secs = float(args.pop(0))
        elif a == "--kids":
            while args and not args[0].startswith("--"):
                kids.append(args.pop(0))
    samples = read(path)
    if until:
        cut = next((i for i, (_, s) in enumerate(samples) if until in s), len(samples))
        span = samples[cut - 1][0] - samples[0][0] if cut else 0
        print("cut at %s: %d of %d samples, %.2f s of samples" % (until, cut, len(samples), span))
        samples = samples[:cut]
    n = len(samples)
    fmt = lambda v: "%5.1f%%" % (100.0 * v / n) + ("  %5.2f s" % (secs * v / n) if secs else "")
    if not kids:
        inc = collections.Counter()
        self_ = collections.Counter()
        for _, s in samples:
            for f in set(s):
                inc[f] += 1
            self_[s[0]] += 1
        print("samples", n)
        print("-- inclusive")
        for f, v in inc.most_common(top):
            print("  %s  %s" % (fmt(v), f))
        print("-- self")
        for f, v in self_.most_common(30):
            print("  %s  %s" % (fmt(v), f))
    for k in kids:
        c = collections.Counter()
        tot = 0
        for _, s in samples:
            if k in s:
                tot += 1
                i = s.index(k)
                c[s[i - 1] if i > 0 else "(self)"] += 1
        print("== %s: %s (%d)" % (k, fmt(tot), tot))
        for f, v in c.most_common(14):
            print("    %s  %s" % (fmt(v), f))


main()
