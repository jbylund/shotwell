#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# The changes of the monitor scenarios (build-aux/bench/monitor-scenarios.sh). Runs inside the
# shotwell-bench image.
#
#   monitor-scenario.py launches SCENARIO              prints the number of launches of the scenario
#   monitor-scenario.py apply SCENARIO N LIBRARY EXTRA applies what happens to the library folder
#                                                      before launch N (counted from 0)
#
# A scenario is a list of launches, and a launch a list of operations on the files of the library
# folder. The files are picked by position in the sorted list of the JPEG files of the library, so
# that two runs of one corpus change the same files. EXTRA is a folder of files that are not in the
# library (new files come from it).
import os
import shutil
import subprocess
import sys

# the index of the file each operation uses; one file for each, so that operations do not interact
PICK = {
    "move": 0, "rename": 1, "touch": 2, "grow": 3, "same_stamp": 4, "metadata": 5,
    "delete": 6, "duplicate": 7, "move_and_grow": 8, "swap": 9,
}

SCENARIOS = {
    "none": [[]],
    "move": [["move"]],
    "rename": [["rename"]],
    "touch": [["touch"]],
    "grow": [["grow"]],
    "same_stamp": [["same_stamp"]],
    "metadata": [["metadata"]],
    "delete": [["delete"]],
    "delete_restore": [["delete"], ["restore"]],
    "new": [["new"]],
    "duplicate": [["duplicate"]],
    "move_and_grow": [["move_and_grow"]],
    "swap": [["swap"]],
    "grow_many": [["grow_many"]],
    "grow_raw_many": [["grow_raw_many"]],
    "everything": [["move", "rename", "touch", "grow", "same_stamp", "metadata", "delete", "new",
                    "duplicate", "swap"]],
}


def jpegs(library):
    found = []
    for root, _, names in os.walk(library):
        for name in names:
            if name.lower().endswith((".jpg", ".jpeg")):
                found.append(os.path.join(root, name))
    return sorted(found)


def raws(library):
    found = []
    for root, _, names in os.walk(library):
        for name in names:
            if name.lower().endswith((".cr2", ".cr3", ".nef", ".arw", ".orf", ".rw2", ".dng", ".raf", ".pef", ".srw")):
                found.append(os.path.join(root, name))
    return sorted(found)


def pick(files, op):
    # taken from the files the library had when the launch began, so that an earlier operation
    # of the same launch (a move, a rename) does not change which file a later one uses
    return files[PICK[op]]


def keep_stamp(path):
    st = os.stat(path)
    return st.st_atime, st.st_mtime


def apply_op(op, library, extra, state):
    if op == "move":
        src = pick(state["files"], op)
        dest = os.path.join(library, "moved", os.path.basename(src))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        os.rename(src, dest)
    elif op == "rename":
        src = pick(state["files"], op)
        base, ext = os.path.splitext(src)
        os.rename(src, base + "_renamed" + ext)
    elif op == "touch":
        src = pick(state["files"], op)
        st = os.stat(src)
        os.utime(src, (st.st_atime, st.st_mtime + 3600))
    elif op == "grow":
        # other size, same pictures: zero bytes after the end of a JPEG are ignored by decoders
        src = pick(state["files"], op)
        with open(src, "ab") as fh:
            fh.write(b"\0" * 17)
    elif op == "grow_many":
        # twenty photos change size: twenty reimports (a cycle of the monitor does at most 20)
        for src in state["files"][10:30]:
            with open(src, "ab") as fh:
                fh.write(b"\0" * 17)
    elif op == "grow_raw_many":
        # twenty RAW files change size (zero bytes after the end of the data): twenty reimports of a master that is RAW
        for src in raws(library)[5:25]:
            with open(src, "ab") as fh:
                fh.write(b"\0" * 17)
    elif op == "same_stamp":
        # other contents, same size and modification time: the monitor cannot see it by the stamp
        src = pick(state["files"], op)
        stamp = keep_stamp(src)
        subprocess.run(["exiv2", "-M", "set Exif.Image.Orientation 6", src], check=True)
        os.utime(src, stamp)
    elif op == "metadata":
        src = pick(state["files"], op)
        subprocess.run(["exiv2", "-M", "set Exif.Image.Orientation 6",
                        "-M", "set Exif.Photo.DateTimeOriginal 2001:02:03 04:05:06", src], check=True)
    elif op == "delete":
        src = pick(state["files"], op)
        saved = os.path.join(os.path.dirname(library.rstrip("/")), "saved")
        os.makedirs(saved, exist_ok=True)
        st = os.stat(src)
        shutil.copy2(src, os.path.join(saved, "file"))
        with open(os.path.join(saved, "where"), "w") as fh:
            fh.write(src)
        os.remove(src)
    elif op == "restore":
        saved = os.path.join(os.path.dirname(library.rstrip("/")), "saved")
        with open(os.path.join(saved, "where")) as fh:
            dest = fh.read()
        shutil.copy2(os.path.join(saved, "file"), dest)
    elif op == "new":
        os.makedirs(os.path.join(library, "arrivals"), exist_ok=True)
        for root, _, names in os.walk(extra):
            for name in sorted(names):
                shutil.copy2(os.path.join(root, name), os.path.join(library, "arrivals", name))
    elif op == "duplicate":
        src = pick(state["files"], op)
        os.makedirs(os.path.join(library, "copies"), exist_ok=True)
        shutil.copy2(src, os.path.join(library, "copies", os.path.basename(src)))
    elif op == "move_and_grow":
        src = pick(state["files"], op)
        dest = os.path.join(library, "moved_grown", os.path.basename(src))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        os.rename(src, dest)
        with open(dest, "ab") as fh:
            fh.write(b"\0" * 9)
    elif op == "swap":
        # two photos exchange their names
        a = pick(state["files"], op)
        b = state["files"][PICK[op] + 1]
        tmp = a + ".swap"
        os.rename(a, tmp)
        os.rename(b, a)
        os.rename(tmp, b)
    else:
        raise SystemExit("unknown operation " + op)


def main():
    command, scenario = sys.argv[1], sys.argv[2]
    if scenario not in SCENARIOS:
        raise SystemExit("unknown scenario %s; known: %s" % (scenario, " ".join(SCENARIOS)))
    if command == "launches":
        print(len(SCENARIOS[scenario]))
        return
    if command == "list":
        print("\n".join(SCENARIOS))
        return
    launch, library, extra = int(sys.argv[3]), sys.argv[4], sys.argv[5]
    state = {"files": jpegs(library)}
    for op in SCENARIOS[scenario][launch]:
        apply_op(op, library, extra, state)


if __name__ == "__main__":
    main()
