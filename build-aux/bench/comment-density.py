#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Comment lines per code line of Vala files.

    comment-density.py [--import] [FILE...] [--upstream REF]

A comment line is a line that holds only a comment (`//`, or a line of a `/* */` block); the license block at the
top of a file is not counted. A code line is any other line that is not blank: a line of code with a comment after
it is a code line. With --import, the files are the import's: src/import, src/BatchImport.vala, src/LibraryFiles.vala,
and the Vala files of src/threads and src/util that are not in REF (default upstream/master). Prints one line per file
and the total; with --max-total and --max-file, exits with 1 if a density is above them.
"""
import argparse
import glob
import os
import subprocess
import sys


def count(path):
    comments = code = 0
    in_block = False
    header = True
    with open(path, encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line:
                continue
            if in_block:
                in_block = "*/" not in line
                if not header:
                    comments += 1
                continue
            if line.startswith("/*"):
                in_block = "*/" not in line[2:]
                if not header:
                    comments += 1
                continue
            if line.startswith("//"):
                # a `// SPDX-...` license line at the top is part of the header
                if not (header and "SPDX-" in line):
                    comments += 1
                continue
            header = False
            code += 1
    return comments, code


def import_files(root, upstream):
    files = sorted(glob.glob(os.path.join(root, "src/import/*.vala")))
    files += [os.path.join(root, "src/BatchImport.vala"), os.path.join(root, "src/LibraryFiles.vala")]
    base = subprocess.run(["git", "-C", root, "merge-base", "HEAD", upstream], check=True, capture_output=True,
                          text=True).stdout.strip()
    added = subprocess.run(["git", "-C", root, "diff", "--name-only", "--diff-filter=A", base, "HEAD", "--",
                            "src/threads", "src/util"], check=True, capture_output=True, text=True).stdout.split()
    files += [os.path.join(root, name) for name in sorted(added) if name.endswith(".vala")]
    return files


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("files", nargs="*")
    parser.add_argument("--import", dest="import_files", action="store_true")
    parser.add_argument("--upstream", default="upstream/master")
    parser.add_argument("--max-total", type=float)
    parser.add_argument("--max-file", type=float)
    args = parser.parse_args()

    root = subprocess.run(["git", "rev-parse", "--show-toplevel"], check=True, capture_output=True,
                          text=True).stdout.strip()
    files = list(args.files)
    if args.import_files:
        files += import_files(root, args.upstream)
    if not files:
        parser.error("no files")

    total_comments = total_code = 0
    over = False
    for path in files:
        comments, code = count(path)
        total_comments += comments
        total_code += code
        density = comments / code if code else 0.0
        flag = ""
        if args.max_file is not None and density > args.max_file:
            flag = "  over"
            over = True
        print(f"{density:5.2f} {comments:5d} {code:5d}  {os.path.relpath(path, root)}{flag}")
    density = total_comments / total_code if total_code else 0.0
    flag = ""
    if args.max_total is not None and density > args.max_total:
        flag = "  over"
        over = True
    print(f"{density:5.2f} {total_comments:5d} {total_code:5d}  total ({len(files)} files){flag}")
    return 1 if over else 0


if __name__ == "__main__":
    sys.exit(main())
