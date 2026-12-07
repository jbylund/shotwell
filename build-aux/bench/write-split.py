#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
"""The bytes that an import wrote, by kind of file, from the trace of docs/import-measurements/p8.sh with
STRACE_TEST=1 (strace -f -y; image shotwell-bench:p8strace, build-aux/bench/Dockerfile.strace): for each kind its
bytes, its write calls, the files opened for writing, unlinked and synced, and the calls of the main thread (the
first thread of the trace).

    build-aux/bench/write-split.py TRACE
"""
import collections
import re
import sys

CALL = re.compile(r'^(\d+)\s+(?:(\w+)\((.*)|<\.\.\. (\w+) resumed>(.*))$')
RET = re.compile(r'=\s+(-?\d+)')
FD = re.compile(r'^\d+<([^>]*)>')
WRITES = {"write", "pwrite64", "writev", "pwritev", "pwritev2", "copy_file_range", "sendfile"}


def kind(path):
    if path.endswith("photo.db-journal"):
        return "db journal"
    if path.endswith("photo.db"):
        return "db"
    if "/thumbs/" in path:
        return "thumbnails"
    if "/Pictures/" in path:
        return "library copies"
    if path.startswith(("socket:", "pipe:", "anon_inode:", "UNIX")) or "socket" in path:
        return "sockets/pipes"
    if path.startswith("/memfd:") or "memfd" in path:
        return "memfd"
    return "other: " + re.sub(r"\d+", "N", path)[:60]


bytes_by = collections.Counter()
calls_by = collections.Counter()
opens_by = collections.Counter()
unlinks_by = collections.Counter()
syncs_by = collections.Counter()
pending = {}
main_calls_by = collections.Counter()
main_pid = None
for line in open(sys.argv[1], errors="replace"):
    m = CALL.match(line.rstrip("\n"))
    if not m:
        continue
    pid, name, args, rname, rest = m.groups()
    if main_pid is None:
        main_pid = pid
    if name:
        if "<unfinished ...>" in args:
            pending[pid] = (name, args)
            continue
        text = args
    else:
        name, start = pending.pop(pid, (rname, ""))
        text = start + rest
    r = RET.search(text.rsplit(")", 1)[-1] if ")" in text else text)
    ret = int(r.group(1)) if r else -1
    if name in WRITES:
        f = FD.match(text)
        # copy_file_range and sendfile: the second fd is the target
        if name in ("copy_file_range", "sendfile"):
            parts = re.findall(r'\d+<([^>]*)>', text)
            path = parts[1] if name == "copy_file_range" and len(parts) > 1 else (parts[0] if parts else "?")
        else:
            path = f.group(1) if f else "?"
        k = kind(path)
        if ret > 0:
            bytes_by[k] += ret
        calls_by[k] += 1
        if pid == main_pid:
            main_calls_by[k] += 1
    elif name == "openat" and ret >= 0 and ("O_CREAT" in text or "O_WRONLY" in text or "O_RDWR" in text):
        p = re.search(r'"([^"]*)"', text)
        opens_by[kind(p.group(1) if p else "?")] += 1
    elif name == "unlinkat" and ret == 0:
        p = re.search(r'"([^"]*)"', text)
        unlinks_by[kind(p.group(1) if p else "?")] += 1
    elif name in ("fsync", "fdatasync"):
        f = FD.match(text)
        syncs_by[kind(f.group(1) if f else "?")] += 1

total = sum(bytes_by.values())
print(f"{'kind':40} {'MB':>9} {'share':>6} {'calls':>9} {'main':>9} {'opens':>7} {'unlinks':>7} {'syncs':>6}")
for k, b in bytes_by.most_common():
    print(f"{k:40} {b / 1e6:9.1f} {b / total:6.1%} {calls_by[k]:9} {main_calls_by[k]:9} {opens_by[k]:7} {unlinks_by[k]:7} {syncs_by[k]:6}")
print(f"{'total':40} {total / 1e6:9.1f}")
