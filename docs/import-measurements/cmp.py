import sqlite3, subprocess, statistics, collections
def load(run):
    c = sqlite3.connect(f'/scenario/results/{run}.keep/photo.db')
    return {r[0].split('/Pictures/',1)[1]: r[1] for r in c.execute('select filename,id from PhotoTable')}
import sys; A, B = sys.argv[1], sys.argv[2]; a, b = load(A), load(B)
common = sorted(set(a) & set(b))
print(f'photos: clean {len(a)}, turbo {len(b)}, common {len(common)}')
for size in (512, 360, 128):
    lines = [f'/scenario/results/{A}.keep/thumbs/thumbs{size}/thumb{a[p]:016x}.jpg /scenario/results/{B}.keep/thumbs/thumbs{size}/thumb{b[p]:016x}.jpg' for p in common]
    out = subprocess.run(['/sb/cmp'], input='\n'.join(lines), capture_output=True, text=True).stdout.split('\n')
    ok = [l.split() for l in out if l.startswith('OK')]; bad = [l for l in out if l and not l.startswith('OK')]
    mad = [float(x[3]) for x in ok]; mx = [int(x[4]) for x in ok]
    mad.sort()
    print(f'{size}px: {len(ok)} compared, {len(bad)} dim-mismatch/error; mean abs diff per channel: median {statistics.median(mad):.2f}, p95 {mad[int(len(mad)*.95)]:.2f}, max {mad[-1]:.2f}; worst pixel diff max {max(mx)}')
    if bad: print('  e.g.', bad[:3])
