import sys,collections,subprocess,re
data=sys.argv[1]; targets=sys.argv[2:]
out=subprocess.run(["perf","script","-i",data],capture_output=True,text=True).stdout
samples=[]; cur=[]
for line in out.split("\n"):
    if line.startswith("\t"):
        m=re.match(r"\s+\S+ (\S+?)(\+0x[0-9a-f]+)? \(",line)
        if m and "(inlined)" not in line: cur.append(m.group(1))
    elif not line.strip():
        if cur: samples.append(cur); cur=[]
if cur: samples.append(cur)
n=len(samples); print("samples",n)
for t in targets:
    c=collections.Counter(); tot=0
    for s in samples:
        if t in s:
            tot+=1; i=s.index(t)
            c[s[i-1] if i>0 else "(self)"]+=1
    print("== %s: %.1f%% (%d)"%(t,100*tot/n,tot))
    for k,v in c.most_common(10): print("   %5.1f%%  %s"%(100*v/n,k))
