import subprocess, collections, sys, re
out = subprocess.run(['perf','script','-i',sys.argv[1],'--hide-call-graph','-F','tid,comm,ip,sym,dso'], capture_output=True, text=True).stdout
T = collections.Counter(); S = collections.defaultdict(collections.Counter); C = {}
for line in out.split('\n'):
    m = re.match(r'\s*(\S+)\s+(\d+)\s+[0-9a-f]+\s+(.*?)\s+\(([^)]*)\)\s*$', line)
    if not m: continue
    comm, tid, sym, dso = m.group(1), m.group(2), m.group(3), m.group(4).split('/')[-1]
    sym = re.sub(r'\+0x[0-9a-f]+$', '', sym)
    T[tid] += 1; C[tid] = comm
    S[tid][(dso, '(inner loop)' if sym.startswith('0x') else sym)] += 1
tot = sum(T.values())
print(f"total samples {tot}; busiest threads:")
for tid, n in T.most_common(4):
    print(f"\n tid {tid} ({C[tid]}): {n} samples = {100*n/tot:.1f}% of all  (= {n/499:.1f} s of CPU)")
    byd = collections.Counter()
    for (d, s), c in S[tid].items(): byd[d] += c
    print("   by library: " + ", ".join(f"{d} {100*c/n:.0f}%" for d, c in byd.most_common(6)))
    for (d, s), c in S[tid].most_common(8): print(f"   {100*c/n:5.1f}%  {d}:{s[:70]}")
# a typical worker for comparison
w = T.most_common()[len(T)//2]
print(f"\n median thread: tid {w[0]} ({C[w[0]]}) {w[1]/499:.1f} s of CPU")
