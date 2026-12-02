#!/usr/bin/env python3
"""Inclusive/leaf breakdown of `perf script` output for the page-switch window.

  perf script -i X.perf.data --tid TID --time A,B -F time,ip,sym | python3 -I stackcount.py ROOT [SUB ...]

ROOT: only samples whose stack contains this symbol are counted (e.g. library_window_switch_to_library_page).
SUB:  for each, the share of ROOT samples whose stack also contains it.
Then the top leaf (self) symbols inside the first SUB, as a share of that SUB's samples.
"""
import sys, collections

root = sys.argv[1]
subs = sys.argv[2:]
stacks = []
cur = []
for line in sys.stdin:
    line = line.rstrip('\n')
    if not line.strip():
        if cur:
            stacks.append(cur)
        cur = []
        continue
    parts = line.split(None, 1)
    if len(parts) == 1 and parts[0].endswith(':'):   # header line: just the timestamp
        continue
    cur.append(parts[1].split('+0x')[0].split(' (')[0] if len(parts) > 1 else parts[0])
if cur:
    stacks.append(cur)

total = len(stacks)
in_root = [s for s in stacks if root in s]
print(f"samples in window: {total}; with {root}: {len(in_root)} ({100*len(in_root)/max(total,1):.1f}% of window)")
n = max(len(in_root), 1)
for sub in subs:
    c = sum(1 for s in in_root if sub in s)
    print(f"  {sub:55s} {c:6d}  {100*c/n:5.1f}% of {root}")
if subs:
    inside = [s for s in in_root if subs[0] in s]
    leaf = collections.Counter(s[0] for s in inside)
    print(f"\nleaf symbols inside {subs[0]} ({len(inside)} samples):")
    for sym, c in leaf.most_common(25):
        print(f"  {sym:50s} {100*c/len(inside):5.1f}%")
