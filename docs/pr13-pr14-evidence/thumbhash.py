#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
# Prints, for each kept run directory, the sha256 prefix of the thumbnails of the photos whose name
# contains PATTERN, and the development rows of the photo (inside the bench image, work at /work).
#   thumbhash.py PATTERN LABEL=RUN_DIR [LABEL=RUN_DIR ...]
import hashlib, os, sqlite3, sys
pattern = sys.argv[1]
for arg in sys.argv[2:]:
    label, run = arg.split("=")
    db_path = None
    for root, dirs, files in os.walk(os.path.join(run, "data")):
        if "photo.db" in files:
            db_path = os.path.join(root, "photo.db")
    db = sqlite3.connect(db_path); db.row_factory = sqlite3.Row
    backing = {r["id"]: dict(r) for r in db.execute("SELECT * FROM BackingPhotoTable")}
    for p in db.execute("SELECT * FROM PhotoTable"):
        if pattern not in p["filename"]:
            continue
        name = "thumb%016x" % p["id"]
        th = {}
        for size in ("thumbs128", "thumbs360", "thumbs512"):
            for ext in ("jpg", "JPG", "png"):
                f = os.path.join(run, "data", "thumbs", size, name + "." + ext)
                if not os.path.exists(f):
                    f = None
                    for d, _, fs in os.walk(os.path.join(run, "data")):
                        if os.path.basename(d) == size and (name + ".jpg") in fs:
                            f = os.path.join(d, name + ".jpg")
                    if f is None:
                        continue
                th[size] = hashlib.sha256(open(f, "rb").read()).hexdigest()[:8] + " %dB" % os.path.getsize(f)
                break
        dev = {c: (os.path.basename(backing[p[c]]["filepath"]) if p[c] not in (None, -1) else None)
               for c in ("develop_shotwell_id", "develop_camera_id", "develop_embedded_id")}
        print(label, os.path.basename(p["filename"]), th, dev)
