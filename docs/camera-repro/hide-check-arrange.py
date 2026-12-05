# In the container: hide-check-arrange.py RUN_DIR
# Arranges the library of a camera import (made with KEEP_DIR=RUN_DIR) for cam2-hide-check.sh, by the row ids, so
# that the camera page has an item for each answer of "Hide imported":
#   photo id % 7 == 1: in the trash;                 2: offline (its file deleted);   3: removed from the library;
#   4, a RAW file: its thumbnail hashes changed, so that only its name and size match;
#   5, a RAW file: the same, and its exposure time one second later, so that nothing matches;
#   video id % 3 == 1: in the trash;                 2: its size one byte more, so that nothing matches.
# Prints what it did.
import glob, os, sqlite3, sys
run = sys.argv[1]
dbs = glob.glob(os.path.join(run, "data", "**", "photo.db"), recursive=True)
assert len(dbs) == 1, dbs
db = sqlite3.connect(dbs[0])
PHOTO_TRASH, PHOTO_OFFLINE, VIDEO_TRASH = 0x4, 0x8, 0x1
done = {}
def note(what):
    done[what] = done.get(what, 0) + 1
for pid, filename, fmt, flags in db.execute("SELECT id, filename, file_format, flags FROM PhotoTable").fetchall():
    r = pid % 7
    is_raw = filename.lower().endswith((".cr2", ".nef", ".orf"))
    if r == 1:
        db.execute("UPDATE PhotoTable SET flags = ? WHERE id = ?", (flags | PHOTO_TRASH, pid)); note("photo trashed")
    elif r == 2:
        db.execute("UPDATE PhotoTable SET flags = ? WHERE id = ?", (flags | PHOTO_OFFLINE, pid))
        os.remove(filename); note("photo offline")
    elif r == 3:
        db.execute("DELETE FROM PhotoTable WHERE id = ?", (pid,)); note("photo removed")
    elif r in (4, 5) and is_raw:
        db.execute("UPDATE PhotoTable SET thumbnail_xxh3 = '0123456789abcdef0123456789abcdef', "
                   "thumbnail_md5 = NULL WHERE id = ?", (pid,))
        if r == 5:
            db.execute("UPDATE PhotoTable SET exposure_time = exposure_time + 1 WHERE id = ?", (pid,))
            note("raw by name and size, other time")
        else:
            note("raw by name and size")
for vid, filesize, flags in db.execute("SELECT id, filesize, flags FROM VideoTable").fetchall():
    r = vid % 3
    if r == 1:
        db.execute("UPDATE VideoTable SET flags = ? WHERE id = ?", (flags | VIDEO_TRASH, vid)); note("video trashed")
    elif r == 2:
        db.execute("UPDATE VideoTable SET filesize = ? WHERE id = ?", (filesize + 1, vid)); note("video other size")
db.commit()
print("arranged:", ", ".join("%s %d" % kv for kv in sorted(done.items())))
