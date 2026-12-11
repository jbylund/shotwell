# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# A fingerprint of the rows of a library after a start-up run (startup.sh with ROWS=1), to compare builds that
# started on the same snapshot:
#
#   rows-fingerprint.py SNAPSHOT_DB LIBRARY_DB
#
# For each table, one line: the rows that were in the snapshot (by id), and a hash of all their columns as they
# are after the run; and the rows that the run added, counted. The photos that the run added are hashed by what
# does not depend on the run (the file name, size and dimensions: startup.sh changes the bytes of the file it
# imports at each run).
import hashlib
import sqlite3
import sys

TABLES = ("PhotoTable", "VideoTable", "BackingPhotoTable", "EventTable", "TagTable", "SavedSearchDBTable")
NEW_PHOTO_COLUMNS = ("filename", "filesize", "width", "height")

snapshot = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
library = sqlite3.connect("file:%s?mode=ro" % sys.argv[2], uri=True)


def tables(db):
    return {r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}


have = tables(library) & tables(snapshot)
for table in TABLES:
    if table not in have:
        continue
    largest = snapshot.execute("SELECT MAX(id) FROM %s" % table).fetchone()[0] or 0
    old = hashlib.sha256()
    count_old = 0
    for row in library.execute("SELECT * FROM %s WHERE id <= ? ORDER BY id" % table, (largest,)):
        old.update(repr(row).encode())
        count_old += 1
    added = library.execute("SELECT COUNT(*) FROM %s WHERE id > ?" % table, (largest,)).fetchone()[0]
    line = "%s old=%d old_hash=%s added=%d" % (table, count_old, old.hexdigest()[:16], added)
    if table == "PhotoTable" and added:
        columns = [c[1] for c in library.execute("PRAGMA table_info(PhotoTable)")]
        chosen = [c for c in NEW_PHOTO_COLUMNS if c in columns]
        new = hashlib.sha256()
        for row in library.execute("SELECT %s FROM PhotoTable WHERE id > ? ORDER BY filename" % ", ".join(chosen),
                                   (largest,)):
            new.update(repr(row).encode())
        line += " added_hash=%s" % new.hexdigest()[:16]
    print(line, flush=True)
