#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
"""Checks that the Vala files changed since REF differ only in comment lines and blank lines.

    comments-only.py [REF]

REF defaults to HEAD (the working tree is compared with it). A line of code is compared whole, with any comment at
its end. Prints each file whose code differs and exits with 1 if there is one.
"""
import subprocess
import sys


def code_lines(text):
    lines = []
    in_block = False
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            continue
        if in_block:
            in_block = "*/" not in line
            continue
        if line.startswith("/*"):
            in_block = "*/" not in line[2:]
            continue
        if line.startswith("//"):
            continue
        lines.append(raw.rstrip())
    return lines


def main():
    ref = sys.argv[1] if len(sys.argv) > 1 else "HEAD"
    names = subprocess.run(["git", "diff", "--name-only", ref, "--", "*.vala"], check=True, capture_output=True,
                           text=True).stdout.split()
    bad = 0
    for name in names:
        before = subprocess.run(["git", "show", f"{ref}:{name}"], check=True, capture_output=True, text=True).stdout
        with open(name, encoding="utf-8") as f:
            after = f.read()
        if code_lines(before) != code_lines(after):
            print(f"code differs: {name}")
            bad += 1
    print(f"{len(names)} files changed, {bad} with code changes")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
