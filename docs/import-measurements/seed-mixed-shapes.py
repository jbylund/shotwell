#!/usr/bin/env python3
# Gives the seeded photos of a snapshot different shapes, for measuring the layout of the thumbnails.
# Run on a COPY of a snapshot (the files are relinked), with the application stopped:
#
#   seed-mixed-shapes.py SNAPSHOT_DIR SHAPE_DIR WEIGHTS
#
# SHAPE_DIR holds s0.jpg ... s5.jpg: 600x400, 600x450, 400x600, 500x500, 900x300, 300x900 (landscape
# 3:2, landscape 4:3, portrait 2:3, square, wide panorama, tall panorama). WEIGHTS is six comma
# separated numbers, the share of each shape, e.g. 40,15,25,5,10,5 (a mix) or 0,0,0,0,1,0 (all wide
# panoramas). Each seeded photo (a file under Pictures/seed*) gets a shape drawn from the weights, a
# hard link to one of 8,192 padded variants of that shape's JPEG, and the width, height and file size
# of that file in its row. The other photos are not touched.
import os
import random
import sqlite3
import struct
import sys

snap, shape_dir, weights = sys.argv[1], sys.argv[2], [float(x) for x in sys.argv[3].split(",")]
assert len(weights) == 6
pictures = os.path.join(snap, "Pictures")
rnd = random.Random(7)
bodies, dims = [], []
for s in range(6):
    with open(os.path.join(shape_dir, "s%d.jpg" % s), "rb") as fh:
        body = fh.read()
    bodies.append(body)
    # the size from the first SOF marker
    i = 2
    while True:
        marker = struct.unpack(">H", body[i:i + 2])[0]
        n = struct.unpack(">H", body[i + 2:i + 4])[0]
        if 0xFFC0 <= marker <= 0xFFCF and marker not in (0xFFC4, 0xFFC8, 0xFFCC):
            h, w = struct.unpack(">HH", body[i + 5:i + 9])
            break
        i += 2 + n
    dims.append((w, h))
stamp = 1700000000
vdir = os.path.join(pictures, "shapes-variants")
os.makedirs(vdir, exist_ok=True)
for s in range(6):
    if weights[s] <= 0:
        continue
    for k in range(8192):
        p = os.path.join(vdir, "s%d_%04d.jpg" % (s, k))
        with open(p, "wb") as fh:
            fh.write(bodies[s] + b"\0" * k)
        os.utime(p, (stamp, stamp))
conn = sqlite3.connect(os.path.join(snap, "data", "data", "photo.db"))
rows = conn.execute("select id, filename from PhotoTable").fetchall()
update = []
counts = [0] * 6
for pid, name in rows:
    rel = name.split("/Pictures/", 1)[1]
    if not rel.startswith("seed"):
        continue
    s = rnd.choices(range(6), weights)[0]
    k = rnd.randrange(8192)
    path = os.path.join(pictures, rel)
    os.unlink(path)
    os.link(os.path.join(vdir, "s%d_%04d.jpg" % (s, k)), path)
    counts[s] += 1
    update.append((dims[s][0], dims[s][1], len(bodies[s]) + k, stamp, pid))
with conn:
    conn.executemany("update PhotoTable set width=?, height=?, filesize=?, timestamp=? where id=?", update)
print("reshaped %d photos: %s" % (len(update), counts))
