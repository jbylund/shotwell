# rank.py: exact two-sided Mann-Whitney test of two samples (all splits of the pooled values, counted), with means
# rank.py "a1 a2 ..." "b1 b2 ..."
import statistics, sys
a = [float(x) for x in sys.argv[1].split()]; b = [float(x) for x in sys.argv[2].split()]
pool = a + b
ranks = {}
order = sorted(range(len(pool)), key=lambda i: pool[i])
i = 0
while i < len(order):
    j = i
    while j + 1 < len(order) and pool[order[j + 1]] == pool[order[i]]: j += 1
    for k in range(i, j + 1): ranks[order[k]] = (i + j) / 2 + 1
    i = j + 1
r = [ranks[i] for i in range(len(pool))]
def u(idx): return sum(r[i] for i in idx) - len(idx) * (len(idx) + 1) / 2
ua = u(range(len(a))); mean_u = len(a) * len(b) / 2
# the exact distribution of U over all splits, counted by subset size and doubled rank sum
r2 = [int(round(2 * x)) for x in r]
count = [dict() for _ in range(len(a) + 1)]; count[0][0] = 1
for x in r2:
    for k in range(len(a) - 1, -1, -1):
        for s, c in count[k].items(): count[k + 1][s + x] = count[k + 1].get(s + x, 0) + c
off = len(a) * (len(a) + 1) / 2
total = sum(count[len(a)].values())
p = sum(c for s, c in count[len(a)].items() if abs(s / 2 - off - mean_u) >= abs(ua - mean_u) - 1e-9) / total
print("A mean %.4g median %.4g n=%d | B mean %.4g median %.4g n=%d | U=%.1f p=%.4f (exact, two-sided)" % (
    statistics.mean(a), statistics.median(a), len(a), statistics.mean(b), statistics.median(b), len(b), ua, p))
