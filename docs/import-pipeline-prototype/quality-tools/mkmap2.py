# pairs of thumbnails of the same photo, matched by the stem of the file name: the application's (thumbs<N>/thumb<hex id>.jpg) and the prototype's (thumbs<N>/<seq & ff>/<seq>.jpg)
import os, sqlite3, sys
q = sys.argv[1]
app = sqlite3.connect(q + '/app.test000000.keep/photo.db'); pro = sqlite3.connect(q + '/proto/photo.db')
stem = lambda p: os.path.splitext(os.path.basename(p))[0].lower()
proto = {stem(fn): (rid - 1, size) for rid, fn, size in pro.execute("select id, filename, filesize from PhotoTable")}
rows = []; bad = 0
for pid, fn, size in app.execute("select id, filename, filesize from PhotoTable"):
    k = stem(fn)
    if k not in proto or proto[k][1] != size: bad += 1; continue
    seq = proto[k][0]
    for sz in (512, 360, 128):
        a = '%s/app.test000000.keep/thumbs/thumbs%d/thumb%016x.jpg' % (q, sz, pid)
        p = '%s/proto/thumbs%d/%02x/%08d.jpg' % (q, sz, seq & 0xff, seq)
        if os.path.exists(a) and os.path.exists(p): rows.append((k, sz, a.replace(q, '/q'), p.replace(q, '/q')))
        else: bad += 1
open(q + '/pairs.tsv', 'w').write(''.join('\t'.join(map(str, r)) + '\n' for r in rows))
print(len(rows), 'pairs,', bad, 'problems')
