#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
# Classifies what a cancelled import left in a kept run directory (inside the bench image):
#   master_copy_no_row   a copied RAW/JPEG master with no PhotoTable row (the file copy was done, the
#                        database row was not; happens on master too)
#   dev_file_no_row      a development file (name ends in _embedded.jpg, _shotwell.jpg or is a
#                        camera JPEG sibling) that no BackingPhotoTable row refers to
#   backing_row_no_photo a BackingPhotoTable row that no PhotoTable develop_*_id refers to
#   photos_without_file  PhotoTable rows whose file is missing
#   usage: cancel-classify.py LABEL=RUN_DIR ...
import json, os, re, sqlite3, sys
for arg in sys.argv[1:]:
    label, run = arg.split("=")
    lib = os.path.join(run, "home", "Pictures")
    dbp = None
    for root, dirs, files in os.walk(os.path.join(run, "data")):
        if "photo.db" in files:
            dbp = os.path.join(root, "photo.db")
    if dbp is None:
        print(label, "NO photo.db", "library files:", sum(len(f) for _, _, f in os.walk(lib)) if os.path.isdir(lib) else "no library dir")
        continue
    db = sqlite3.connect(dbp); db.row_factory = sqlite3.Row
    try:
        photos = [dict(r) for r in db.execute("SELECT * FROM PhotoTable")]
        backing = {r["id"]: dict(r) for r in db.execute("SELECT * FROM BackingPhotoTable")}
    except sqlite3.OperationalError as e:
        print(label, "no tables (%s); library files: %d" % (e, sum(len(f) for _, _, f in os.walk(lib))))
        continue
    refd = {p["filename"] for p in photos} | {b["filepath"] for b in backing.values()}
    files = [os.path.join(d, f) for d, _, fs in os.walk(lib) for f in fs]
    dev_re = re.compile(r"_(embedded|shotwell)\.jpg$", re.I)
    orphans = [f for f in files if f not in refd]
    dev = [os.path.basename(f) for f in orphans if dev_re.search(f)]
    master = [os.path.basename(f) for f in orphans if not dev_re.search(f)]
    used = {p[c] for p in photos for c in ("develop_shotwell_id", "develop_camera_id", "develop_embedded_id")}
    brow = [os.path.basename(b["filepath"]) for i, b in backing.items() if i not in used]
    print(label, json.dumps({"photos": len(photos), "backing_rows": len(backing), "files": len(files),
          "dev_file_no_row": len(dev), "master_copy_no_row": len(master), "backing_row_no_photo": len(brow),
          "photos_without_file": sum(1 for p in photos if not os.path.exists(p["filename"]))}))
    if "-v" in os.environ.get("CLASSIFY_FLAGS", ""):
        print("   dev:", sorted(dev)[:40]); print("   brow:", sorted(brow)[:40])
