#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
# Consistency of a kept run directory (run.sh --keep) after a cancelled import:
#   orphan files     files in the library that no PhotoTable / BackingPhotoTable row refers to
#                    (a development left behind by the import worker)
#   missing files    rows whose file is not in the library
#   dangling         PhotoTable develop_*_id that point to no BackingPhotoTable row
# Prints one JSON object; exit status 1 if anything is found.
#   orphan-check.py RUN_DIR      (inside the shotwell-bench image, work volume at /work)
import json, os, sqlite3, sys
run = sys.argv[1].rstrip("/")
lib = os.path.join(run, "home", "Pictures")
db_path = None
for root, dirs, files in os.walk(os.path.join(run, "data")):
    if "photo.db" in files:
        db_path = os.path.join(root, "photo.db")
db = sqlite3.connect(db_path)
db.row_factory = sqlite3.Row
photos = [dict(r) for r in db.execute("SELECT * FROM PhotoTable")]
backing = {r["id"]: dict(r) for r in db.execute("SELECT * FROM BackingPhotoTable")}
referenced = {p["filename"] for p in photos} | {b["filepath"] for b in backing.values()}
on_disk = set()
for d, dirs, files in os.walk(lib):
    for f in files:
        on_disk.add(os.path.join(d, f))
orphans = sorted(on_disk - referenced)
missing = sorted(p for p in referenced if not os.path.exists(p))
dangling = []
for p in photos:
    for col in ("develop_shotwell_id", "develop_camera_id", "develop_embedded_id"):
        bid = p[col]
        if bid not in (None, -1) and bid not in backing:
            dangling.append("%s %s=%s" % (p["filename"], col, bid))
unlinked = sorted(b["filepath"] for b in backing.values()
                  if not any(b["id"] == p[c] for p in photos for c in
                             ("develop_shotwell_id", "develop_camera_id", "develop_embedded_id")))
res = {"photos": len(photos), "backing_rows": len(backing), "library_files": len(on_disk),
       "orphan_files": [os.path.relpath(o, lib) for o in orphans],
       "missing_files": [os.path.relpath(m, lib) for m in missing],
       "dangling": dangling, "backing_rows_no_photo": [os.path.relpath(u, lib) for u in unlinked]}
print(json.dumps(res))
sys.exit(1 if (orphans or missing or dangling or unlinked) else 0)
