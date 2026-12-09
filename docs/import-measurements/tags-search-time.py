"""Time the S3 search query on the converted database.

usage: timeq.py DB [REPS]
For each search, the words are matched to tags in Python (the app does this in
memory), the seeds go in a temp table, and one query expands and joins.
Times are of the SQL only, and of the SQL plus reading every row into
per-word sets (a pessimistic stand-in for the app's set build).
"""
import sys, time, sqlite3, statistics

db = sys.argv[1]
reps = int(sys.argv[2]) if len(sys.argv) > 2 else 7
c = sqlite3.connect(f'file:{db}?mode=ro', uri=True)
print('sqlite', sqlite3.sqlite_version, 'cache_size', c.execute('pragma cache_size').fetchone()[0],
      'page_size', c.execute('pragma page_size').fetchone()[0])
tags = c.execute('select id, kw from Tag').fetchall()
c.execute('create temp table seed(w integer, id integer)')

Q = '''
WITH RECURSIVE sub(w, id) AS (
  SELECT w, id FROM seed
  UNION
  SELECT sub.w, Tag.id FROM Tag JOIN sub ON Tag.parent_id = sub.id)
SELECT DISTINCT sub.w, m.media_type, m.media_id
FROM sub JOIN TagMembership m ON m.tag_id = sub.id'''

searches = [['s'], ['05'], ['05-03'], ['05-03-05'], ['00-00-04'], ['zzz'], ['seed', '05-03']]

def seeds_for(words):
    t = time.perf_counter()
    rows = [(w, tid) for w, word in enumerate(words) for tid, kw in tags if word in kw]
    return rows, time.perf_counter() - t

printed = False
for words in searches:
    rows, t_match = seeds_for(words)
    c.execute('delete from seed')
    c.executemany('insert into seed values (?,?)', rows)
    if not printed:
        print('\nEXPLAIN QUERY PLAN:')
        for r in c.execute('explain query plan ' + Q):
            print('  ', r[3])
        printed = True
    sql_t, set_t = [], []
    n_pairs = None
    for i in range(reps):
        t = time.perf_counter()
        n = c.execute(f'select count(*) from ({Q})').fetchone()[0]
        sql_t.append(time.perf_counter() - t)
        t = time.perf_counter()
        sets = [set() for _ in words]
        for w, mt, mid in c.execute(Q):
            sets[w].add((mt, mid))
        set_t.append(time.perf_counter() - t)
        n_pairs = n
    sub = c.execute(f'with recursive sub(w,id) as (select w,id from seed union select sub.w, Tag.id from Tag join sub on Tag.parent_id=sub.id) select count(*) from sub').fetchone()[0]
    def f(x): return f'{min(x)*1000:7.1f} / {statistics.median(x)*1000:7.1f} / {max(x)*1000:7.1f}'
    print(f'\nsearch {" ".join(words)!r}: seeds {len(rows)}, expanded tags {sub}, result pairs {n_pairs}, match scan {t_match*1000:.2f} ms')
    print(f'   SQL only          min/med/max ms: {f(sql_t)}   (first run {sql_t[0]*1000:.1f})')
    print(f'   SQL + set build   min/med/max ms: {f(set_t)}')
