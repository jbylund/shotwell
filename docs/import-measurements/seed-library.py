#!/usr/bin/env python3
# Grows the library of a P8 run to N photos without importing them: copies rows of PhotoTable and hard
# links of one JPEG in the library folder. Used by p8.sh with SEED=1. The application must not be running.
#
#   seed-library.py DATABASE PICTURES_DIR TEMPLATE_JPEG N [TAGS]
#
# TAGS (light or heavy, default none) also gives the photos tags, written to TagTable in the format of
# schema 25 (photo_id_list: the source ids of a tag's photos, each followed by a comma); see
# add_tags() for the two profiles. Without TAGS the library is the one this script always made.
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
tags_profile = sys.argv[5] if len(sys.argv) > 5 and sys.argv[5] else None
if tags_profile not in (None, "light", "heavy"):
    sys.exit("TAGS must be light or heavy, not %r" % tags_profile)
rnd = random.Random(target)
conn = sqlite3.connect(db_path)
have = conn.execute("select count(*) from PhotoTable").fetchone()[0]
if have >= target and not tags_profile:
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
new = max(target - have, 0)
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
    rows.append((pid,) + tuple(row[c] for c in columns))
with conn:
    conn.executemany(event_insert, events)
    conn.executemany(insert, rows)
print("seeded %d photos, %d events" % (new, len(events)))


# The tags of a library, a guess (there is no real tagged library to read them from). Tags are given to
# whole events (a place, an occasion) and to single photos (people); which tag is drawn from a list
# whose popularity falls as 1 / rank, so a few tags hold many photos and most hold few.
#   light: 100 flat tags; an event has one tag with probability 0.25, a photo one or two tags of its
#          own with probability 0.25: about 40% of the photos tagged, 1 to 3 tags each.
#   heavy: hierarchical tags of depth 3 (10 top tags, 100 below them, 2,000 leaves), each photo also in
#          the parents of its tags, as AddTagsCommand makes them; an event has 1 to 3 leaves with
#          probability 0.85, a photo one leaf of its own with probability 0.7: about 95% of the photos
#          tagged, about 7 tags each with the parents.
# No tag is both "X" and "/X" (Tag.init merges such pairs). The photos of a tag are written in the
# order of their ids.
def add_tags(conn, profile, rnd):
    import bisect
    import collections
    from array import array

    if profile == "light":
        names = ["Seed tag %03d" % k for k in range(100)]
        leaves = list(range(len(names)))
        parents = [[] for _ in names]
        p_event, event_tags, p_photo, photo_tags = 0.25, (1, 1), 0.25, (1, 2)
    else:
        names, parents, leaves = [], [], []
        for a in range(10):
            top = len(names)
            names.append("/Seed %02d" % a)
            parents.append([])
            for b in range(10):
                mid = len(names)
                names.append("/Seed %02d/Seed %02d-%02d" % (a, a, b))
                parents.append([top])
                for c in range(20):
                    leaves.append(len(names))
                    names.append("/Seed %02d/Seed %02d-%02d/Seed %02d-%02d-%02d" % (a, a, b, a, b, c))
                    parents.append([top, mid])
        p_event, event_tags, p_photo, photo_tags = 0.85, (1, 3), 0.7, (1, 1)
    # popularity by rank; the ranks are shuffled so that the popular leaves are spread over the tree
    order = leaves[:]
    rnd.shuffle(order)
    cumulative, total = [], 0.0
    for rank in range(len(order)):
        total += 1.0 / (rank + 1)
        cumulative.append(total)

    def draw(count):
        picked = set()
        while len(picked) < count:
            picked.add(order[bisect.bisect_left(cumulative, rnd.random() * total)])
        return picked

    by_event = collections.defaultdict(list)
    for pid, event in conn.execute("select id, event_id from PhotoTable order by id"):
        by_event[event].append(pid)
    members = [array("q") for _ in names]
    per_photo = collections.Counter()
    photos = 0
    for event in sorted(by_event, key=lambda e: (e is None, e or 0)):
        shared = draw(rnd.randint(*event_tags)) if rnd.random() < p_event else set()
        for pid in by_event[event]:
            photos += 1
            tags = set(shared)
            if rnd.random() < p_photo:
                tags |= draw(rnd.randint(*photo_tags))
            for t in list(tags):
                tags.update(parents[t])
            for t in tags:
                members[t].append(pid)
            per_photo[len(tags)] += 1
    first = conn.execute("select coalesce(max(id), 0) from TagTable").fetchone()[0] + 1
    rows = []
    for k, name in enumerate(names):
        if len(members[k]) == 0:
            continue
        ids = sorted(members[k])
        rows.append((first + len(rows), name, "".join("thumb%016x," % pid for pid in ids), now))
    with conn:
        conn.executemany("insert into TagTable (id, name, photo_id_list, time_created) values (?, ?, ?, ?)", rows)
    sizes = sorted((len(m) for m in members if len(m)), reverse=True)
    memberships = sum(sizes)
    tagged = photos - per_photo[0]
    depth = collections.Counter(n.count("/") if n.startswith("/") else 1 for k, n in enumerate(names) if len(members[k]))
    print("tags %s: %d tags, %d memberships, %d of %d photos tagged (%.1f%%), %.2f tags per tagged photo" % (
        profile, len(rows), memberships, tagged, photos, 100.0 * tagged / photos, memberships / max(tagged, 1)))
    buckets = [(0, 0), (1, 1), (2, 2), (3, 3), (4, 5), (6, 8), (9, 99)]
    print("tags per photo: " + ", ".join("%s: %.1f%%" % (("%d" % lo) if lo == hi else ("%d-%d" % (lo, hi)) if hi < 99 else ("%d+" % lo),
        100.0 * sum(v for n, v in per_photo.items() if lo <= n <= hi) / photos) for lo, hi in buckets))
    print("largest tags (photos): " + ", ".join(str(x) for x in sizes[:10]) + "; median tag %d photos; tags under 100 photos: %d" % (
        sizes[len(sizes) // 2], sum(1 for x in sizes if x < 100)))
    print("tags by depth: " + ", ".join("%d: %d" % kv for kv in sorted(depth.items())))


if tags_profile:
    conn.row_factory = None
    add_tags(conn, tags_profile, random.Random(target * 7 + (1 if tags_profile == "light" else 2)))
