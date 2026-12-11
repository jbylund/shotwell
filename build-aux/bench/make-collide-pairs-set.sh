#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Makes the corpus set `collide-pairs` from s1-n99-pairs (make-corpus.sh): RAW+JPEG pairs whose names collide in
# the library, each file a different photo (so none is a duplicate). The dates are those of the photos' metadata.
#
#   a/IMG_0001.CR2  a/IMG_0001.JPG    b/IMG_0001.CR2  b/IMG_0001.JPG   two pairs of one name, one date
#   a/IMG_0002.CR2                    b/IMG_0002.CR2  b/IMG_0002.JPG   a pair whose RAW name is taken
#   a/IMG_0003.JPG                    b/IMG_0003.ORF  b/IMG_0003.JPG   a pair whose JPEG name is taken
#   c/IMG_0004.CR2  c/IMG_0004.JPG                                     a JPEG of another date than its RAW file
#
#   build-aux/bench/make-collide-pairs-set.sh
set -euo pipefail

image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
corpus_volume="${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}"
docker run --rm -v "$corpus_volume:/c" "$image" sh -c 'set -e
P=/c/sets/s1-n99-pairs/photos
D=/c/sets/collide-pairs/photos
mkdir -p "$D/a" "$D/b" "$D/c"
# 2024-08-08
cp -p "$P/c00003_Canon_EOS_100D.CR2" "$D/a/IMG_0001.CR2"
cp -p "$P/c00003_Canon_EOS_100D.JPG" "$D/a/IMG_0001.JPG"
cp -p "$P/c00007_Canon_EOS_100D.CR2" "$D/b/IMG_0001.CR2"
cp -p "$P/c00007_Canon_EOS_100D.JPG" "$D/b/IMG_0001.JPG"
cp -p "$P/c00004_Canon_EOS_200D.CR2" "$D/a/IMG_0002.CR2"
cp -p "$P/c00008_Canon_EOS_200D.CR2" "$D/b/IMG_0002.CR2"
cp -p "$P/c00008_Canon_EOS_200D.JPG" "$D/b/IMG_0002.JPG"
cp -p "$P/c00011_Canon_EOS_100D.JPG" "$D/a/IMG_0003.JPG"
cp -p "$P/c00001_Olympus_E-M1MarkIII.ORF" "$D/b/IMG_0003.ORF"
cp -p "$P/c00001_Olympus_E-M1MarkIII.JPG" "$D/b/IMG_0003.JPG"
# a RAW file of 2024-08-10 with a JPEG of 2024-08-08
cp -p "$P/c00019_Canon_EOS_100D.CR2" "$D/c/IMG_0004.CR2"
cp -p "$P/c00002_Nikon_D600_14bit_lossless.JPG" "$D/c/IMG_0004.JPG"
ls -lR "$D"'
