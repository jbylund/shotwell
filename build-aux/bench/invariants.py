#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# What must hold of a library after any import, finished or cancelled (design P7), whatever the timing: checks one run
# that run.sh --keep left in the work volume.
#
#   invariants.py RUN [REPORT.json]        (inside the shotwell-bench image, work volume at /work)
#
# - every row of a photo, of a development and of a video has its file, and every file of the library is a master or a
#   development of a row (the developed JPEG of a DNG file that nothing refers to is reported on its own: both
#   imports make it, see docs/import-v2-equivalence.md)
# - every photo and video has its three thumbnails, and there is no thumbnail of anything else
# - with REPORT, the import report of the benchmark: every file of the corpus has a result
# - no journal of an import is left in the data directory (an import that ends, finished or cancelled, deletes its
#   journal; one that is left is taken at the next start for what a killed process left)
# Exit status 1 if any of them fails.
import json, os, sqlite3, sys

run = sys.argv[1].rstrip("/")
lib = os.path.join(run, "home", "Pictures")
db = None
thumbs = None
for root, dirs, files in os.walk(run):
    if "photo.db" in files and db is None:
        db = os.path.join(root, "photo.db")
    if os.path.basename(root) == "thumbs" and thumbs is None:
        thumbs = root
c = sqlite3.connect(db)

def rows(sql):
    try:
        return [r for r in c.execute(sql)]
    except sqlite3.OperationalError:
        return []

masters = {r[0] for r in rows("select filename from PhotoTable")} | {r[0] for r in rows("select filename from VideoTable")}
developments = {r[0] for r in rows("select filepath from BackingPhotoTable")}
referenced = masters | developments
on_disk = set()
for d, _, names in os.walk(lib):
    for n in names:
        on_disk.add(os.path.join(d, n))

problems = []
for p in sorted(referenced - on_disk):
    problems.append("row without a file: " + os.path.relpath(p, lib))
unreferenced = sorted(on_disk - referenced)
known = [p for p in unreferenced if p.endswith("_embedded.jpg")]
for p in unreferenced:
    if p not in known:
        problems.append("file without a row: " + os.path.relpath(p, lib))

ids = {"thumb%016x" % r[0] for r in rows("select id from PhotoTable")} | {"video-%016x" % r[0] for r in rows("select id from VideoTable")}
found = {}
for d, _, names in os.walk(thumbs):
    for n in names:
        found.setdefault(n.split(".")[0], []).append(os.path.basename(d))
for i in sorted(ids):
    if len(found.get(i, [])) != 3:
        problems.append("%s has %d thumbnails" % (i, len(found.get(i, []))))
for i in sorted(set(found) - ids):
    problems.append("thumbnails of nothing: " + i)

if len(sys.argv) > 2:
    j = json.load(open(sys.argv[2]))["shotwell"]
    # the JPEG of a pair whose RAW file is not imported has no result of its own
    if j["associated_files"] == 0 and j["imported_files"] + j["failures"] < j["corpus_files"] and j["results"]["aborted"] == 0:
        problems.append("%d files of %d have no result" % (j["corpus_files"] - j["imported_files"] - j["failures"], j["corpus_files"]))

# the journals of imports (ImportJournal): none is left by an import that ended
journals = [os.path.join(root, f) for root, _, files in os.walk(os.path.join(run, "data")) for f in files
            if f.startswith("import-") and f.endswith(".journal")]
for p in journals:
    problems.append("journal of an import left: " + os.path.relpath(p, run))

print(json.dumps({"photos": len(rows("select id from PhotoTable")), "videos": len(rows("select id from VideoTable")),
                  "developments": len(developments), "library_files": len(on_disk), "known_unreferenced_developments": len(known),
                  "problems": len(problems)}))
for p in problems[:30]:
    print(p)
sys.exit(1 if problems else 0)
