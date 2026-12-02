import sys, sqlite3, subprocess
def load(run):
    c = sqlite3.connect(f'/scenario/results/{run}.keep/photo.db')
    return {r[0].split('/Pictures/',1)[1]: r[1] for r in c.execute('select filename,id from PhotoTable')}
A, B = sys.argv[1], sys.argv[2]; a, b = load(A), load(B); common = sorted(set(a) & set(b))
pa = lambda p: f'/scenario/results/{A}.keep/thumbs/thumbs512/thumb{a[p]:016x}.jpg'
pb = lambda p: f'/scenario/results/{B}.keep/thumbs/thumbs512/thumb{b[p]:016x}.jpg'
out = subprocess.run(['/sb/cmp'], input='\n'.join(f'{pa(p)} {pb(p)}' for p in common), capture_output=True, text=True).stdout.split('\n')
d = sorted((float(l.split()[3]), p) for l, p in zip(out, common) if l.startswith('OK'))
for tag, (val, p) in (('worst', d[-1]), ('median', d[len(d)//2])):
    print(tag, round(val, 2), p)
    subprocess.run(['/sb/sbs', pa(p), pb(p), f'/scenario/results/sbs-{tag}.png'])
