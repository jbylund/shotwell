# threads-report.py FILE.threads.jsonl (p8.sh THREADS=1): the import's window (the samples while the process uses more than 2 CPUs), and in
# it: the machine's CPU split (/proc/stat), and for each group of threads (by name): count, CPU in cores, the share of
# samples in each state, and the wait channels of the samples not running
import collections, json, sys
HZ = 100
rows = [json.loads(l) for l in open(sys.argv[1])]
def rate_of(a, b):
    ca = {x[0]: x[3] for x in a["threads"]}
    return sum(x[3] - ca.get(x[0], 0) for x in b["threads"]) / HZ / (b["t"] - a["t"])
rate = [rate_of(a, b) for a, b in zip(rows, rows[1:])]
busy = [i for i, v in enumerate(rate) if v > 2]
lo, hi = busy[0], busy[-1] + 1
a, b = rows[lo], rows[hi]
span = b["t"] - a["t"]
print("window %.2f s (samples %d..%d of %d)" % (span, lo, hi, len(rows)))
names = "user nice system idle iowait irq softirq steal".split()
ca = list(map(int, a["cpu"].split()[1:9])); cb = list(map(int, b["cpu"].split()[1:9]))
d = [y - x for x, y in zip(ca, cb)]; s = sum(d)
print("machine: " + "  ".join("%s %.1f%%" % (n, 100 * v / s) for n, v in zip(names, d)) + "  (= %.1f CPUs)" % (s / HZ / span))
def group(comm):
    return comm.rstrip("0123456789-") or comm
# a thread's CPU in the window: its last sample in the window less its value at the window's start (0 for a thread
# started in it); a thread that ends in the window keeps its last sample
start = {x[0]: x[3] for x in a["threads"]}; last = {}
for r in rows[lo:hi + 1]:
    for x in r["threads"]: last[x[0]] = x
g = collections.defaultdict(lambda: {"tids": set(), "cpu": 0, "states": collections.Counter(), "wchan": collections.Counter(), "n": 0, "per": []})
for tid, e in last.items():
    c = e[3] - start.get(tid, 0)
    G = g[group(e[1])]; G["tids"].add(tid); G["cpu"] += c; G["per"].append(c / HZ / span)
for r in rows[lo:hi + 1]:
    for tid, comm, st, _, wch in r["threads"]:
        G = g[group(comm)]; G["states"][st] += 1; G["n"] += 1
        if st != "R": G["wchan"][wch] += 1
for name, G in sorted(g.items(), key=lambda kv: -kv[1]["cpu"]):
    if not G["n"]: continue
    st = "  ".join("%s %.0f%%" % (k, 100 * v / G["n"]) for k, v in G["states"].most_common())
    wc = ", ".join("%s %.0f%%" % (k, 100 * v / G["n"]) for k, v in G["wchan"].most_common(4))
    per = sorted(G["per"], reverse=True)
    print("%-16s x%-3d %5.2f CPUs  per thread max %.2f min %.2f  | %s | %s" % (name, len(G["tids"]), G["cpu"] / HZ / span, per[0], per[-1], st, wc))
