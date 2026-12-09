#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Makes the corpus set of photos with keywords, for the tags that an import makes (postprocess_imported_media()).
# Each file is a copy of one small JPEG of lib60k with its own Exif.Photo.ImageUniqueID, so no two have the same
# contents:
#
#   tags-mixed   400 photos in 4 folders, in runs of 10 of a kind:
#                  a hierarchical tag (Xmp.lr.hierarchicalSubject "People|Pn") with its flat keyword "Pn",
#                  the flat keyword "Pn" alone (the tag is in the index once a photo before it made "/People/Pn"),
#                  the flat keyword "Placen" alone (before any photo made "/Places/Placen"),
#                  a hierarchical tag "Places|Placen" with "Placen", and a flat keyword "Extran"
#
# The folder walk does not sort, so the photos come in the order of the folders on the disk.
#
#   build-aux/bench/make-tags-set.sh
set -euo pipefail

image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
corpus_volume="${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}"
docker run --rm -i -v "$corpus_volume:/c" "$image" python3 -I - <<'EOF'
import os, shutil, subprocess

TEMPLATE = "/c/sets/lib60k/photos/DCIM/2010-01/IMG_000000.JPG"
root = "/c/sets/tags-mixed/photos"
shutil.rmtree("/c/sets/tags-mixed", ignore_errors=True)
for i in range(400):
    person, place, kind = i % 10, i % 7, (i // 10) % 4
    path = "%s/DCIM/%03d/IMG_%05d.JPG" % (root, 100 + i % 4, i)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    shutil.copyfile(TEMPLATE, path)
    flat, hierarchical = [], None
    if kind == 0:
        flat, hierarchical = ["P%d" % person], "People|P%d" % person
    elif kind == 1:
        flat = ["P%d" % person]
    elif kind == 2:
        flat = ["Place%d" % place]
    else:
        flat, hierarchical = ["Place%d" % place, "Extra%d" % (i % 3)], "Places|Place%d" % place
    cmd = ["exiv2", "-M", "set Exif.Photo.ImageUniqueID tags%08d" % i]
    cmd += sum((["-M", "add Iptc.Application2.Keywords String %s" % k] for k in flat), [])
    if hierarchical is not None:
        cmd += ["-M", "set Xmp.lr.hierarchicalSubject XmpBag %s" % hierarchical]
    subprocess.run(cmd + [path], check=True)
    os.utime(path, (1700000000, 1700000000))

print("tags-mixed: %d files" % sum(len(f) for _, _, f in os.walk(root)))
EOF
