#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# fill-thumbs.sh SNAPSHOT...
#
# A seeded snapshot has thumbnails for a few hundred of its photos only, so the page that opens asks the cache for files
# that are not there and the application logs a critical for each ("Unable to fetch low-quality thumbnail ... No such
# file"). This gives every photo of the snapshot a thumbnail of each size, a hard link to the first one that exists
# (no space, one directory entry each), so that a run is quiet. Photos that have a thumbnail are left alone.
set -euo pipefail

[ $# -ge 1 ] || { echo "usage: fill-thumbs.sh SNAPSHOT..." >&2; exit 2; }
image="${IMAGE:-shotwell-bench:p8}"

for name in "$@"; do
    docker run --rm -i -v shotwell-bench-work:/work "$image" python3 -I - "/work/startup-snap/$name" <<'PY'
import os, sqlite3, sys
snap = sys.argv[1]
db = os.path.join(snap, "data", "data", "photo.db")
ids = [r[0] for r in sqlite3.connect("file:%s?mode=ro" % db, uri=True).execute("select id from PhotoTable")]
made = 0
for size in os.listdir(os.path.join(snap, "data", "thumbs")):
    folder = os.path.join(snap, "data", "thumbs", size)
    have = set(os.listdir(folder))
    model = os.path.join(folder, sorted(have)[0])
    for photo_id in ids:
        file_name = "thumb%016x.jpg" % photo_id
        if file_name not in have:
            os.link(model, os.path.join(folder, file_name))
            made += 1
print("%s: %d photos, %d thumbnails linked" % (os.path.basename(snap), len(ids), made))
PY
done
