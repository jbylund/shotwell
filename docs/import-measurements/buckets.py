import subprocess, collections, sys, re
out = subprocess.run(['perf','script','-i',sys.argv[1],'--hide-call-graph','-F','comm,ip,sym,dso'], capture_output=True, text=True).stdout
def group(comm):
    if comm == 'shotwell': return 'shotwell main thread'
    if comm.startswith('pool-'): return 'shotwell import workers'
    if comm.startswith(('blocking-','zbus','async-io','gly','glycin','futures','tokio')): return 'glycin loader (thumbnail encode)'
    return 'other ('+comm[:12]+')'
G = collections.defaultdict(collections.Counter); T = collections.Counter()
for line in out.split('\n'):
    mm = re.match(r'\s*(\S+)\s+[0-9a-f]+\s+(.*?)\s+\(([^)]*)\)\s*$', line)
    if not mm: continue
    comm, sym, dso = mm.group(1), mm.group(2), mm.group(3).split('/')[-1]
    g = group(comm); T[g] += 1
    sym = re.sub(r'\+0x[0-9a-f]+$', '', sym)
    if dso == '[kernel.kallsyms]' and sym.startswith('0x'): sym = '[kernel]'
    G[g][(dso, sym)] += 1
tot = sum(T.values())
for g, n in T.most_common(4):
    print(f"\n== {g}: {100*n/tot:.1f}% of all samples")
    byd = collections.Counter()
    for (d, s), c in G[g].items(): byd[d] += c
    print("   by library: " + ", ".join(f"{d} {100*c/n:.0f}%" for d, c in byd.most_common(7)))
    by_sym = collections.Counter()
    for (d, s), c in G[g].items():
        key = f"{d}:{s}" if not s.startswith('0x') else f"{d}:(inner loop)"
        by_sym[key] += c
    for k, c in by_sym.most_common(7): print(f"   {100*c/n:5.1f}%  {k[:90]}")
