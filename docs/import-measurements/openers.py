import subprocess, collections, sys, re
out = subprocess.run(['perf','script','-i',sys.argv[1],'-F','comm,ip,sym,dso','--max-stack','40'], capture_output=True, text=True).stdout
blocks = [b for b in out.split('\n\n') if b.strip()]
chains = collections.Counter(); n_open = 0
for b in blocks:
    lines = b.strip().split('\n')
    frames = []
    for l in lines[1:]:
        m = re.match(r'\s*[0-9a-f]+\s+(.*?)\s+\(([^)]*)\)\s*$', l)
        if m: frames.append(re.sub(r'\+0x[0-9a-f]+$', '', m.group(1)))
    if 'gexiv2_metadata_open_path' not in frames: continue
    n_open += 1
    i = frames.index('gexiv2_metadata_open_path')
    above = [f for f in frames[i+1:] if not f.startswith(('g_','_g_','0x','[','__','gexiv2','Exiv2'))][:5]
    chains[' <- '.join(above)] += 1
print(f"{len(blocks)} samples, {n_open} inside gexiv2_metadata_open_path ({100*n_open/len(blocks):.1f}% of all samples)")
for c, n in chains.most_common(8): print(f"  {100*n/n_open:5.1f}%  {c[:200]}")
