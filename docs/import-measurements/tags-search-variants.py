"""Variants of the search query: join order forced, DISTINCT dropped, expansion materialised."""
import sys, time, sqlite3, statistics
db = sys.argv[1]; reps = int(sys.argv[2]) if len(sys.argv) > 2 else 7
c = sqlite3.connect(f'file:{db}?mode=ro', uri=True)
tags = c.execute('select id, kw from Tag').fetchall()
c.execute('create temp table seed(w integer, id integer)')
c.execute('create temp table subm(w integer, id integer, primary key (w, id)) without rowid')
CTE = '''WITH RECURSIVE sub(w, id) AS (SELECT w, id FROM seed UNION
  SELECT sub.w, Tag.id FROM Tag JOIN sub ON Tag.parent_id = sub.id) '''
V = {
 'V1 as before (planner order, DISTINCT)': CTE + 'SELECT DISTINCT sub.w, m.media_type, m.media_id FROM sub JOIN TagMembership m ON m.tag_id = sub.id',
 'V2 CROSS JOIN, DISTINCT':               CTE + 'SELECT DISTINCT sub.w, m.media_type, m.media_id FROM sub CROSS JOIN TagMembership m ON m.tag_id = sub.id',
 'V3 CROSS JOIN, no DISTINCT':            CTE + 'SELECT sub.w, m.media_type, m.media_id FROM sub CROSS JOIN TagMembership m ON m.tag_id = sub.id',
}
searches = [['s'], ['05-03'], ['05-03-05'], ['00-00-04'], ['zzz'], ['seed', '05-03']]
def stat(x): return f'{min(x)*1000:7.1f} / {statistics.median(x)*1000:7.1f}'
for words in searches:
    rows = [(w, tid) for w, word in enumerate(words) for tid, kw in tags if word in kw]
    c.execute('delete from seed'); c.executemany('insert into seed values (?,?)', rows)
    print(f'\nsearch {" ".join(words)!r}: seeds {len(rows)}')
    for name, q in V.items():
        sql_t, set_t = [], []
        for i in range(reps):
            t = time.perf_counter(); n = c.execute(f'select count(*) from ({q})').fetchone()[0]; sql_t.append(time.perf_counter()-t)
        plan = [r[3] for r in c.execute('explain query plan ' + q)]
        scan = [p for p in plan if 'TagMembership' in p or ' m ' in p]
        print(f'  {name:42s} rows {n:8d}  SQL min/med ms {stat(sql_t)}   m: {scan[0] if scan else "?"}')
