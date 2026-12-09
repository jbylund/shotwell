"""Build Tag + TagMembership (S3 form: terminal tags only) from a snapshot's TagTable.

usage: convert.py SNAPSHOT_PHOTO_DB OUT_DB
The snapshot is opened read-only and immutable; OUT_DB is written fresh.
"""
import os, re, sys, time, sqlite3, unicodedata
from collections import defaultdict

src, out = sys.argv[1], sys.argv[2]
if os.path.exists(out):
    os.remove(out)

t0 = time.time()
c = sqlite3.connect(f'file:{src}?mode=ro&immutable=1', uri=True)
rows = c.execute('select id, name, photo_id_list from TagTable').fetchall()
print(f'TagTable rows: {len(rows)}  ({time.time()-t0:.1f}s)')

path_to_id = {name: tid for tid, name, _ in rows}
parent = {}
for tid, name, _ in rows:
    if name.startswith('/') and name.count('/') > 1:
        p = name.rsplit('/', 1)[0]
        parent[tid] = path_to_id.get(p)  # None if the parent row is missing
    else:
        parent[tid] = None
missing = sum(1 for tid, name, _ in rows if name.startswith('/') and name.count('/') > 1 and parent[tid] is None)
print(f'tags with a missing parent row: {missing}')

def anc(tid):
    s = set()
    p = parent[tid]
    while p is not None:
        s.add(p)
        p = parent[p]
    return s
ancestors = {tid: anc(tid) for tid, _, _ in rows}
depth = defaultdict(int)
for tid, _, _ in rows:
    depth[len(ancestors[tid])] += 1
print('tags by depth:', dict(sorted(depth.items())))

def keyword(name):
    base = name.rsplit('/', 1)[1] if '/' in name else name
    base = base.lower()
    return ''.join(ch for ch in unicodedata.normalize('NFD', base) if unicodedata.category(ch) != 'Mn')

pat = re.compile(r'(thumb|video-)([0-9a-f]{16})')
by_media = defaultdict(list)
total = 0
t1 = time.time()
for tid, name, lst in rows:
    for kind, h in pat.findall(lst or ''):
        by_media[(0 if kind == 'thumb' else 1, int(h, 16))].append(tid)
        total += 1
print(f'memberships parsed: {total}  photos/videos with a tag: {len(by_media)}  ({time.time()-t1:.1f}s)')

kept = []
parent_missing = 0
for key, tids in by_media.items():
    s = set(tids)
    drop = set()
    for t in s:
        a = ancestors[t]
        drop |= a
        if not a <= s:
            parent_missing += 1
    for t in s - drop:
        kept.append((t, key[0], key[1]))
print(f'photos holding a tag without all its ancestors: {parent_missing}')
kept.sort()
print(f'terminal memberships: {len(kept)}  ({len(kept)/total:.1%} of {total})')

o = sqlite3.connect(out)
o.executescript('''
PRAGMA journal_mode=DELETE;
CREATE TABLE Tag(id INTEGER PRIMARY KEY, parent_id INTEGER, name TEXT, kw TEXT);
CREATE INDEX Tag_parent ON Tag(parent_id);
CREATE TABLE TagMembership(tag_id INTEGER, media_type INTEGER, media_id INTEGER,
  PRIMARY KEY(tag_id, media_type, media_id)) WITHOUT ROWID;
''')
o.executemany('insert into Tag values (?,?,?,?)',
              [(tid, parent[tid], name, keyword(name)) for tid, name, _ in rows])
o.executemany('insert into TagMembership values (?,?,?)', kept)
o.execute('CREATE INDEX TagMembership_media ON TagMembership(media_type, media_id, tag_id)')
o.commit()
o.execute('analyze')
o.commit()
print(f'done in {time.time()-t0:.1f}s; size {os.path.getsize(out)/1e6:.0f} MB')
