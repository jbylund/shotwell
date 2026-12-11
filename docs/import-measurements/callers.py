import subprocess, collections, sys
target = sys.argv[1]
out = subprocess.run(['perf','script','-i',sys.argv[2],'--comm','shotwell','-F','ip,sym'],
                     capture_output=True, text=True).stdout
chains = collections.Counter(); total = 0
for b in [b for b in out.split('\n\n') if b.strip()]:
    syms = [(l.split(None,1)[1].strip() if len(l.split(None,1))>1 else '?') for l in b.strip().split('\n')]
    if target not in syms: continue
    total += 1
    i = max(j for j, s in enumerate(syms) if s == target)   # outermost occurrence = nearest to the caller
    above = [s for s in syms[i+1:] if not s.startswith(('g_','_g_','Exiv2','gexiv2','0x','__','ffi_','gtk_','[')) ][:4]
    chains[' <- '.join(above)] += 1
print(f"{target}: {total} samples")
for c, n in chains.most_common(8): print(f"  {n:4d}  {c[:160]}")
