#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Makes the corpus set `dupes` from s1-n99-pairs (make-corpus.sh): files whose contents come twice in one import,
# so that the report of the later one names the earlier one:
#
#   a/IMG_1.JPG               b/IMG_5.JPG               the same JPEG
#   a/IMG_2.CR2  a/IMG_2.JPG  b/IMG_6.CR2  b/IMG_6.JPG  the same pair
#   a/IMG_3.JPG                                         a JPEG once
#
#   build-aux/bench/make-dupes-set.sh
set -euo pipefail

image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
corpus_volume="${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}"
docker run --rm -v "$corpus_volume:/c" "$image" sh -c 'set -e
P=/c/sets/s1-n99-pairs/photos
D=/c/sets/dupes/photos
mkdir -p "$D/a" "$D/b"
cp -p "$P/c00005_Olympus_E-M1MarkIII.JPG" "$D/a/IMG_1.JPG"
cp -p "$P/c00005_Olympus_E-M1MarkIII.JPG" "$D/b/IMG_5.JPG"
cp -p "$P/c00019_Canon_EOS_100D.CR2" "$D/a/IMG_2.CR2"
cp -p "$P/c00019_Canon_EOS_100D.JPG" "$D/a/IMG_2.JPG"
cp -p "$P/c00019_Canon_EOS_100D.CR2" "$D/b/IMG_6.CR2"
cp -p "$P/c00019_Canon_EOS_100D.JPG" "$D/b/IMG_6.JPG"
cp -p "$P/c00023_Canon_EOS_100D.JPG" "$D/a/IMG_3.JPG"
ls -lR "$D"'
