import sqlite3, re, sys
for run in sys.argv[1:]:
    c = sqlite3.connect(f'/scenario/results/{run}.keep/photo.db')
    names = {int(i): fn.rsplit('/',1)[1] for i, fn in c.execute('select id, filename from PhotoTable')}
    cols = [r[1] for r in c.execute('pragma table_info(TagTable)')]
    out = {}
    for name, lst in c.execute('select name, photo_id_list from TagTable'):
        ids = sorted(names[int(h, 16)] for h in re.findall(r'thumb([0-9a-f]{16})', lst or ''))
        out[name] = ids
    print(f'== {run}: {len(names)} photos, {len(out)} tags')
    for k in sorted(out): print(f'  {k}: {", ".join(out[k])}')
