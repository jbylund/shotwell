#!/usr/bin/env python3
# Aggregates a `perf script` dump (gz) of the JPEG import. Samples are cpu-clock at PERF_HZ (999).
#   analyze.py results/perf-1.script.gz [--top N]
import collections, gzip, re, sys

HZ = 999.0
path = sys.argv[1]
top = int(sys.argv[sys.argv.index('--top') + 1]) if '--top' in sys.argv else 25

head = re.compile(r'^(\S.*?)\s+(\d+)/(\d+)\s+([\d.]+):')
frame = re.compile(r'^\s+([0-9a-f]+)\s+(.*)\s+\((.*)\)$')

def samples():
    cur = None
    with gzip.open(path, 'rt', errors='replace') as f:
        for line in f:
            m = head.match(line)
            if m:
                if cur: yield cur
                cur = {'comm': m.group(1), 'pid': int(m.group(2)), 'tid': int(m.group(3)), 'frames': []}
                continue
            m = frame.match(line)
            if m and cur is not None:
                cur['frames'].append((m.group(2).strip(), m.group(3)))
    if cur: yield cur

def dso_short(d): return d.split('/')[-1] if d else '?'

by_comm = collections.Counter(); by_leaf_dso = collections.Counter(); by_leaf_sym = collections.Counter()
by_thread = collections.Counter(); by_proc = collections.Counter()
rows = []
for s in samples():
    rows.append(s)
n = len(rows)
print('samples %d = %.1f s CPU' % (n, n / HZ))
for s in rows:
    by_comm[s['comm']] += 1
    by_proc[(s['pid'], s['comm'])] += 1
    by_thread[(s['comm'], s['tid'] == s['pid'])] += 1
print('\n-- by comm (thread name / process) --')
for k, v in by_comm.most_common(top): print('%7.1f s %5.1f%%  %s' % (v / HZ, 100 * v / n, k))
# leaf = first frame that is not an unresolved kernel address
def leaf(s):
    for sym, dso in s['frames']:
        if dso != '[unknown]':
            return sym, dso
    return '[kernel/unresolved]', '[kernel]'
print('\n-- by leaf dso (all) --')
c = collections.Counter(dso_short(leaf(s)[1]) for s in rows)
for k, v in c.most_common(top): print('%7.1f s %5.1f%%  %s' % (v / HZ, 100 * v / n, k))
print('\n-- by leaf symbol (all) --')
c = collections.Counter('%s [%s]' % (leaf(s)[0], dso_short(leaf(s)[1])) for s in rows)
for k, v in c.most_common(top): print('%7.1f s %5.1f%%  %s' % (v / HZ, 100 * v / n, k))
