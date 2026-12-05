#!/usr/bin/env python3
# Grows the library of a P8 run to N photos without importing them: copies rows of PhotoTable and hard
# links of one JPEG in the library folder. Used by p8.sh with SEED=1. The application must not be running.
#
#   seed-library.py DATABASE PICTURES_DIR TEMPLATE_JPEG N
#
# The rows are copies of the rows the build itself wrote for its first real import, so the columns
# are the build's own; what changes is the file name, the size (8,192 sizes, as the padded corpus has
# them), the date (random, over 20 years, so that the order of the dates is unrelated to the order of
# the rows), the MD5 (unique), the event (about 30 photos each) and the time of creation. The files
# are hard links of 8,192 variants of the template, with one modification time, which is the row's
# timestamp. There are no thumbnails of the new photos.
import os
import random
import sqlite3
import sys

db_path, pictures, template, target = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
rnd = random.Random(target)
conn = sqlite3.connect(db_path)
have = conn.execute("select count(*) from PhotoTable").fetchone()[0]
if have >= target:
    sys.exit(0)
conn.row_factory = sqlite3.Row
sample = dict(conn.execute("select * from PhotoTable order by id limit 1").fetchone())
max_id = conn.execute("select max(id) from PhotoTable").fetchone()[0]
max_event = conn.execute("select coalesce(max(id), 0) from EventTable").fetchone()[0]
import_id = sample["import_id"]
now = sample["time_created"]

seed_dir = os.path.join(pictures, "seed%d" % target)
variants = os.path.join(seed_dir, "variants")
os.makedirs(variants, exist_ok=True)
with open(template, "rb") as fh:
    body = fh.read()
stamp = 1700000000
sizes = []
for k in range(8192):
    p = os.path.join(variants, "v%04d.jpg" % k)
    with open(p, "wb") as fh:
        fh.write(body + b"\0" * k)
    os.utime(p, (stamp, stamp))
    sizes.append(len(body) + k)

columns = [c for c in sample if c != "id"]
insert = "insert into PhotoTable (id, %s) values (%s)" % (", ".join(columns), ", ".join("?" * (len(columns) + 1)))
event_insert = "insert into EventTable (id, name, primary_photo_id, time_created, primary_source_id, comment) values (?, NULL, ?, ?, ?, NULL)"
new = target - have
rows, events = [], []
per_event = 30
for n in range(new):
    pid = max_id + 1 + n
    event = max_event + 1 + n // per_event
    if n % per_event == 0:
        events.append((event, pid, now, "thumb%016x" % pid))
    k = rnd.randrange(8192)
    day = "%04d/%02d/%02d" % (2000 + rnd.randrange(20), 1 + rnd.randrange(12), 1 + rnd.randrange(28))
    folder = os.path.join(seed_dir, day)
    os.makedirs(folder, exist_ok=True)
    name = os.path.join(folder, "seed_%07d.jpg" % pid)
    os.link(os.path.join(variants, "v%04d.jpg" % k), name)
    row = dict(sample)
    row.update(filename=name, filesize=sizes[k], timestamp=stamp, exposure_time=946684800 + rnd.randrange(20 * 365 * 86400),
               event_id=event, time_created=now, import_id=import_id)
    if sample["md5"] is not None:
        # only for builds that write an MD5; the v2 import writes none
        row["md5"] = "%032x" % rnd.getrandbits(128)
    # contents and a thumbnail of its own, as in a real library: the import's index has an entry for each photo
    for column in ("xxh3", "thumbnail_xxh3"):
        if sample.get(column) is not None:
            row[column] = "%032x" % rnd.getrandbits(128)
    rows.append((pid,) + tuple(row[c] for c in columns))
with conn:
    conn.executemany(event_insert, events)
    conn.executemany(insert, rows)
print("seeded %d photos, %d events" % (new, len(events)))
