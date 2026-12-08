# stacks-report.py DEPTH FILE... (p8.sh STACKS=1): eu-stack snapshots; for each thread, its named frames (the frames
# with no name left out) from the top; counts the stacks by their first DEPTH named frames over every snapshot, and
# prints the most common
import collections, re, sys
depth = int(sys.argv[1]); c = collections.Counter(); n = 0
for p in sys.argv[2:]:
    cur = None; frames = {}
    for line in open(p):
        m = re.match(r"TID (\d+):", line)
        if m: cur = m.group(1); frames[cur] = []; continue
        m = re.match(r"#\d+\s+0x[0-9a-f]+\s+(\S+)", line)
        if m and cur: frames[cur].append(m.group(1))
    for tid, f in frames.items():
        c[" < ".join(f[:depth])] += 1; n += 1
print("thread-snapshots", n)
for k, v in c.most_common(25):
    print("%5d %5.1f%%  %s" % (v, 100 * v / n, k))
