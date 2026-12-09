#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Makes the corpus set jpeg24: photos at the resolution of a camera, for an import whose cost is decoding JPEGs
# (lib60k's photos are 357x233). Each file is a copy of one 6000x4000 JPEG, 2.5 MB, the largest preview of a Canon
# EOS 200D RAW of set s1-n99-pairs (24 MP, the resolution of the Canon EOS R50), with its own
# Exif.Photo.ImageUniqueID, so no two have the same contents, and its own date in 2026, in folders of 250. A camera's
# JPEG at its highest quality is larger than this preview.
#
#   build-aux/bench/make-jpeg24-set.sh [N]      N files, 3000 by default (about 7.1 GB; about 5 s of import)
#
# Import it with docs/import-measurements/p8.sh and TEST_SET=jpeg24 TEST_N=3000.
set -euo pipefail

n="${1:-3000}"
image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
corpus_volume="${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}"
docker run --rm -i -v "$corpus_volume:/c" "$image" python3 -I - "$n" <<'EOF'
import datetime as dt, os, random, shutil, subprocess, sys

TEMPLATE = "/c/sets/s1-n99-pairs/photos/c00004_Canon_EOS_200D.JPG"
ROOT = "/c/sets/jpeg24"
EXIF_DATES = ("Exif.Photo.DateTimeOriginal", "Exif.Photo.DateTimeDigitized", "Exif.Image.DateTime")

if os.path.exists(ROOT):
    sys.exit("%s exists; remove it first" % ROOT)
n = int(sys.argv[1])
rnd = random.Random(24)
start = dt.datetime(2026, 1, 1)
for i in range(n):
    path = os.path.join(ROOT, "photos/DCIM/%03d" % (i // 250), "IMG_%05d.JPG" % i)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    shutil.copyfile(TEMPLATE, path)
    stamp = (start + dt.timedelta(seconds=rnd.randrange(300 * 86400))).strftime("%Y:%m:%d %H:%M:%S")
    cmd = ["exiv2", "-M", "set Exif.Photo.ImageUniqueID jpeg24%010d" % i]
    cmd += sum((["-M", "set %s %s" % (tag, stamp)] for tag in EXIF_DATES), [])
    subprocess.run(cmd + [path], check=True)
print("jpeg24: %d files" % n)
EOF
