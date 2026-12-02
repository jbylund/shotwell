import sqlite3, sys
cols = ['filename','xxh3','thumbnail_xxh3','md5','filesize','width','height','orientation','exposure_time','flags','rating','title']
def load(run):
    c = sqlite3.connect(f'/scenario/results/{run}.keep/photo.db')
    rows = {}
    for r in c.execute('select ' + ','.join(cols) + ' from PhotoTable'):
        d = dict(zip(cols, r)); d['filename'] = d['filename'].split('/Pictures/', 1)[1] if '/Pictures/' in d['filename'] else d['filename']
        rows[d['filename']] = tuple(d[k] for k in cols[1:])
    return rows
a, b = load(sys.argv[1]), load(sys.argv[2])
print(f"{sys.argv[1]}: {len(a)} rows | {sys.argv[2]}: {len(b)} rows")
only_a = sorted(set(a) - set(b)); only_b = sorted(set(b) - set(a))
diff = sorted(k for k in set(a) & set(b) if a[k] != b[k])
print(f"only in first: {len(only_a)} {only_a[:3]} | only in second: {len(only_b)} {only_b[:3]} | same file, different row: {len(diff)} {diff[:3]}")
print("IDENTICAL" if not (only_a or only_b or diff) else "DIFFERENT")
