#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Equivalence check (plan section 8.3): compares two run directories that run.sh --keep left in
# the work volume, for example one import with a baseline build and one with a change.
#
#   equiv.py RUN_A RUN_B          (inside the shotwell-bench image, work volume at /work)
#
# Compared: the PhotoTable and BackingPhotoTable rows (without ids, import ids and creation
# times), the developments of each photo, the events and their members, the tags, the bytes and
# the permission bits of every file in the library, and the bytes of every thumbnail.
#
# Not compared across runs, but checked within each run: the "timestamp" columns. They are the
# modification times of the files in the library, which are the time of the copy, so they always
# differ between two imports. Each run is checked for timestamp == mtime of the file instead.
#
# Reported separately, because they differ between two imports with the same build: the primary
# photo of an event, and which of the files whose names collide in a folder got which number (the import numbers
# them in the order its workers finish: IMG_0001.JPG, IMG_0001_1.JPG, ...). The files of B whose names differ only
# by that number are given the names of the files of A that have the same bytes, before anything is compared.
#
# The exit status is 1 if anything else differs.

import hashlib
import json
import os
import re
import sqlite3
import stat
import subprocess
import sys

IGNORE_PHOTO = {"id", "import_id", "time_created", "event_id", "editable_id", "timestamp",
                "develop_shotwell_id", "develop_camera_id", "develop_embedded_id",
                "time_reimported", "backlinks"}
IGNORE_VIDEO = {"id", "filename", "import_id", "time_created", "event_id", "timestamp", "backlinks", "time_reimported"}
IGNORE_BACKING = {"id", "time_created", "timestamp"}


def find(run, name):
    for root, dirs, files in os.walk(run):
        if name in files:
            return os.path.join(root, name)
    raise SystemExit("no %s in %s" % (name, run))


class Run:
    def __init__(self, path):
        self.path = path.rstrip("/")
        self.lib = os.path.join(self.path, "home", "Pictures")
        self.db_path = find(os.path.join(self.path, "data"), "photo.db")
        self.data = os.path.join(self.path, "data")
        self.db = sqlite3.connect(self.db_path)
        self.db.row_factory = sqlite3.Row
        self.backing = {r["id"]: r for r in self.rows("BackingPhotoTable")}
        self.photos = self.rows("PhotoTable")
        self.videos = self.rows("VideoTable")
        self.photo_by_id = {r["id"]: r for r in self.photos}
        self.events = self.rows("EventTable")
        self.tags = self.rows("TagTable")
        # names of the library to give to the files of this run (see renumber_collisions())
        self.rename = {}

    def rel(self, p):
        if p is None:
            return None
        for prefix in (self.lib + "/", self.path + "/"):
            if p.startswith(prefix):
                p = p[len(prefix):]
                break
        return self.rename.get(p, p)

    def rows(self, table):
        try:
            return [dict(r) for r in self.db.execute("SELECT * FROM %s" % table)]
        except sqlite3.OperationalError:
            # a table that nothing has created yet (no RAW file was imported: no developments)
            return []


def norm_backing(run, row):
    if row is None:
        return None
    out = {k: v for k, v in row.items() if k not in IGNORE_BACKING}
    out["filepath"] = run.rel(out["filepath"])
    return out


def norm_photo(run, row):
    out = {k: v for k, v in row.items() if k not in IGNORE_PHOTO}
    out["filename"] = run.rel(out["filename"])
    for d in ("develop_shotwell_id", "develop_camera_id", "develop_embedded_id"):
        bid = row[d]
        out[d] = norm_backing(run, run.backing.get(bid)) if bid not in (None, -1) else None
    return out


def photo_file(run, sid):
    # thumbnails and events refer to photos as "thumb%016x"
    if sid and sid.startswith("thumb"):
        p = run.photo_by_id.get(int(sid[5:], 16))
        return run.rel(p["filename"]) if p else "?" + sid
    if sid and sid.startswith("video-"):
        v = next((x for x in run.videos if x["id"] == int(sid[6:], 16)), None)
        return run.rel(v["filename"]) if v else "?" + sid
    return sid


def norm_events(run):
    out = {}
    for e in run.events:
        members = tuple(sorted(run.rel(p["filename"]) for p in run.photos + run.videos if p["event_id"] == e["id"]))
        if e["primary_source_id"]:
            primary = photo_file(run, e["primary_source_id"])
        else:
            p = run.photo_by_id.get(e["primary_photo_id"])
            primary = run.rel(p["filename"]) if p else None
        if not members:
            continue
        out[members] = {"name": e["name"], "comment": e["comment"], "primary": primary}
    return out


def norm_tags(run):
    out = {}
    for t in run.tags:
        ids = [s for s in (t["photo_id_list"] or "").split(",") if s]
        out[t["name"]] = sorted(photo_file(run, s) for s in ids)
    return out


def sha(path):
    with open(path, "rb") as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def tree(root):
    out = {}
    for d, dirs, files in os.walk(root):
        for f in files:
            p = os.path.join(d, f)
            out[os.path.relpath(p, root)] = sha(p)
    return out


# The permission bits of each file of the library, as octal (0644)
def modes(root):
    out = {}
    for d, dirs, files in os.walk(root):
        for f in files:
            p = os.path.join(d, f)
            out[os.path.relpath(p, root)] = "%04o" % stat.S_IMODE(os.lstat(p).st_mode)
    return out


NUMBERED = re.compile(r"^(?P<stem>.*)_\d+(?P<ext>\.[^./]*)?$")


# The name that a library file's name was numbered from (IMG_0001_2.JPG: IMG_0001.JPG), if that name is in the
# library (IMG_0001.JPG is not numbered from IMG.JPG); otherwise the name itself
def collision_group(name, names):
    m = NUMBERED.match(name)
    if m:
        plain = m.group("stem") + (m.group("ext") or "")
        if plain in names:
            return plain
    return name


# Gives B's files whose names collide in a folder (they differ only by the number the import adds) the names of A's
# files that have the same bytes. A group of names is renamed only if each of B's files in it has a file of A with
# the same bytes, one for one; otherwise the group is compared by name. Returns the names that were given, for the
# report.
def renumber_collisions(la, lb, B):
    names = set(la) | set(lb)
    groups_a, groups_b = {}, {}
    for name in la:
        groups_a.setdefault(collision_group(name, names), []).append(name)
    for name in lb:
        groups_b.setdefault(collision_group(name, names), []).append(name)
    given = []
    for key, names_b in groups_b.items():
        names_a = groups_a.get(key, [])
        if len(names_a) < 2 and len(names_b) < 2:
            continue
        if len(names_a) != len(names_b):
            continue
        free = {}
        for name in sorted(names_a):
            free.setdefault(la[name], []).append(name)
        mapping = {}
        for name in sorted(names_b):
            match = free.get(lb[name])
            if not match:
                mapping = None
                break
            mapping[name] = match.pop(0)
        if mapping is None:
            continue
        for name, other in sorted(mapping.items()):
            if other != name:
                B.rename[name] = other
                given.append((name, other))
    given += follow_units(la, lb, B)
    return given


# A unit's files share the stem of its first member: IMG_0002.CR2, IMG_0002.JPG and IMG_0002_CR2_embedded.jpg
UNIT_FILE = re.compile(r"^(?P<stem>.*?)(?P<suffix>(_[A-Za-z0-9]+_embedded)?\.[^./]+)$")


# When the bytes have moved a unit's file to another stem (IMG_0002_1.CR2 of B is IMG_0002.CR2 of A), gives the
# unit's other files of B the same stem: its JPEG and its development, whose bytes may be the same in both units
# (then the bytes alone cannot say which is which), or which are in no collision group (IMG_0002_1_CR2_embedded.jpg).
# A file is renamed only to a file of A with the same bytes, and only if B's names stay one for one. Returns the
# names that were given.
def follow_units(la, lb, B):
    stems = {}
    for name, other in B.rename.items():
        mb, ma = UNIT_FILE.match(name), UNIT_FILE.match(other)
        if not mb or not ma or mb.group("suffix") != ma.group("suffix"):
            continue
        stems.setdefault(mb.group("stem"), set()).add(ma.group("stem"))
    stems = {s: t.pop() for s, t in stems.items() if len(t) == 1}
    follow = {}
    for name in lb:
        m = UNIT_FILE.match(name)
        if name in B.rename or not m or m.group("stem") not in stems:
            continue
        target = stems[m.group("stem")] + m.group("suffix")
        if target != name and la.get(target) == lb[name]:
            follow[name] = target
    renamed = dict(B.rename, **follow)
    if len({renamed.get(n, n) for n in lb}) != len(lb):
        return []
    B.rename.update(follow)
    return sorted(follow.items())


def thumbs(run):
    out = {}
    tdir = os.path.join(run.data, "thumbs")
    for d, dirs, files in os.walk(tdir):
        for f in files:
            name = f.split(".")[0]
            key = os.path.relpath(d, tdir) + "/" + (photo_file(run, name) if name.startswith(("thumb", "video-")) else name)
            out[key] = sha(os.path.join(d, f))
            PATHS[(run.path, key)] = os.path.join(d, f)
    return out


PATHS = {}


# THUMBNAIL_TOLERANCE=N: a thumbnail is the same if it has the size of the other and differs from it by at most
# N of 255 on average (a JPEG that is made by another way of scaling is not the same bytes, and is the same picture)
def close_thumbnails(A, B, tha, thb, report):
    tolerance = float(os.environ["THUMBNAIL_TOLERANCE"])
    pixbuf = subprocess.run(["pkg-config", "--cflags", "--libs", "gdk-pixbuf-2.0"], capture_output=True, text=True,
                            check=True).stdout.split()
    subprocess.check_call(["gcc", "-O2", "-w", "-o", "/tmp/thumbdiff", os.path.join(os.path.dirname(__file__), "thumbdiff.c"),
                           "-ljpeg", "-lm"] + pixbuf)
    worst = 0.0
    for key in sorted(set(tha) | set(thb)):
        if key not in tha or key not in thb:
            report.append("thumbnail %s: only in %s" % (key, "A" if key in tha else "B"))
        elif tha[key] != thb[key]:
            out = subprocess.run(["/tmp/thumbdiff", PATHS[(A.path, key)], PATHS[(B.path, key)]],
                                 capture_output=True, text=True).stdout.split()
            if len(out) != 6 or out[4] == "size" or float(out[4]) > tolerance:
                report.append("thumbnail %s: %s" % (key, " ".join(out) or "unreadable"))
            else:
                worst = max(worst, float(out[4]))
    print("thumbnails: the same picture to %.2f of 255 at most" % worst, file=sys.stderr)


def check_timestamps(run, label, report):
    for r in run.photos:
        if os.path.exists(r["filename"]) and r["timestamp"] != int(os.stat(r["filename"]).st_mtime):
            report.append("%s: PhotoTable[%s] timestamp is not the mtime of the file" % (label, run.rel(r["filename"])))
    for r in run.backing.values():
        if os.path.exists(r["filepath"]) and r["timestamp"] != int(os.stat(r["filepath"]).st_mtime):
            report.append("%s: BackingPhotoTable[%s] timestamp is not the mtime of the file" % (label, run.rel(r["filepath"])))


def diff_maps(label, a, b, report):
    for k in sorted(set(a) | set(b), key=str):
        if k not in a or k not in b:
            report.append("%s %s: only in %s" % (label, k, "A" if k in a else "B"))
        elif a[k] != b[k]:
            if isinstance(a[k], dict) and isinstance(b[k], dict):
                for f in sorted(set(a[k]) | set(b[k])):
                    if a[k].get(f) != b[k].get(f):
                        report.append("%s %s: %s %r != %r" % (label, k, f, a[k].get(f), b[k].get(f)))
            else:
                report.append("%s %s: %r != %r" % (label, k, a[k], b[k]))


def main():
    A, B = Run(sys.argv[1]), Run(sys.argv[2])
    report, nondeterministic = [], []

    la, lb = tree(A.lib), tree(B.lib)
    for name, other in renumber_collisions(la, lb, B):
        nondeterministic.append("library file %s of B has the bytes of %s of A: compared as %s" % (name, other, other))
    lb = {B.rename.get(k, k): v for k, v in lb.items()}
    ma, mb = modes(A.lib), modes(B.lib)
    mb = {B.rename.get(k, k): v for k, v in mb.items()}

    pa = {r["filename"]: r for r in (norm_photo(A, p) for p in A.photos)}
    pb = {r["filename"]: r for r in (norm_photo(B, p) for p in B.photos)}
    diff_maps("PhotoTable", pa, pb, report)

    va = {run_name: row for run_name, row in ((A.rel(v["filename"]), {k: x for k, x in v.items() if k not in IGNORE_VIDEO}) for v in A.videos)}
    vb = {run_name: row for run_name, row in ((B.rel(v["filename"]), {k: x for k, x in v.items() if k not in IGNORE_VIDEO}) for v in B.videos)}
    diff_maps("VideoTable", va, vb, report)

    ba = {r["filepath"]: r for r in (norm_backing(A, x) for x in A.backing.values())}
    bb = {r["filepath"]: r for r in (norm_backing(B, x) for x in B.backing.values())}
    diff_maps("BackingPhotoTable", ba, bb, report)

    ea, eb = norm_events(A), norm_events(B)
    for members in sorted(set(ea) | set(eb)):
        if members not in ea or members not in eb:
            report.append("event with members %s: only in %s" % (list(members), "A" if members in ea else "B"))
            continue
        for f in ("name", "comment"):
            if ea[members][f] != eb[members][f]:
                report.append("event of %s: %s %r != %r" % (members[0], f, ea[members][f], eb[members][f]))
        if ea[members]["primary"] != eb[members]["primary"]:
            nondeterministic.append("event of %s: primary photo %s != %s" % (
                members[0], ea[members]["primary"], eb[members]["primary"]))

    diff_maps("tag", norm_tags(A), norm_tags(B), report)

    diff_maps("library file", la, lb, report)
    diff_maps("library file mode", ma, mb, report)
    tha, thb = thumbs(A), thumbs(B)
    if os.environ.get("THUMBNAIL_TOLERANCE"):
        close_thumbnails(A, B, tha, thb, report)
    else:
        diff_maps("thumbnail", tha, thb, report)

    check_timestamps(A, "A", report)
    check_timestamps(B, "B", report)

    print(json.dumps({
        "a": A.path, "b": B.path,
        "counts": {"photos": [len(pa), len(pb)], "backing": [len(ba), len(bb)],
                   "events": [len(ea), len(eb)], "library_files": [len(la), len(lb)],
                   "thumbnails": [len(tha), len(thb)]},
        "differences": len(report), "nondeterministic": len(nondeterministic)}))
    for line in report:
        print(line)
    for line in nondeterministic:
        print("(differs between runs of one build) " + line)
    sys.exit(1 if report else 0)


main()
