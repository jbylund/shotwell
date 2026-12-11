import subprocess, collections, sys, re
# who calls the hot libc function? aggregate the frames above a leaf in libc (memcpy and friends)
out = subprocess.run(['perf','script','-i',sys.argv[1],'-F','comm,ip,sym,dso','--max-stack','12'], capture_output=True, text=True).stdout
blocks = [b for b in out.split('\n\n') if b.strip()]
leaf_libc = 0; total = len(blocks); chains = collections.Counter(); comms = collections.Counter()
for b in blocks:
    lines = b.strip().split('\n')
    comm = lines[0].split()[0]
    frames = []
    for l in lines[1:]:
        m = re.match(r'\s*[0-9a-f]+\s+(.*?)\s+\(([^)]*)\)\s*$', l)
        if m: frames.append((re.sub(r'\+0x[0-9a-f]+$', '', m.group(1)), m.group(2).split('/')[-1]))
    if not frames or not frames[0][1].startswith('libc.so'): continue
    leaf_libc += 1; comms[comm.split('-')[0] if comm.startswith('pool') else comm] += 1
    above = [f"{s}" for s, d in frames[1:] if not d.startswith('libc.so')][:3]
    chains[' <- '.join(above)] += 1
print(f"{total} samples; {leaf_libc} ({100*leaf_libc/total:.1f}%) have a leaf in libc")
print("by thread kind:", dict(comms.most_common(4)))
for c, n in chains.most_common(14): print(f"  {100*n/leaf_libc:5.1f}%  {c[:150]}")
