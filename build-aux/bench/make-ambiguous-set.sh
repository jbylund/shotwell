#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Makes the corpus set `ambiguous` from s1-n99-pairs (make-corpus.sh): names that are ambiguous for pairing a RAW
# file with the JPEG of its camera, next to a plain pair, all in one folder:
#
#   IMG_1.CR2  IMG_1.JPG  IMG_1.JPEG    one RAW file and two JPEGs (another shot's JPEG as IMG_1.JPEG)
#   IMG_2.CR2  IMG_2.NEF  IMG_2.JPG     two RAW files (another camera's as IMG_2.NEF) and one JPEG
#   IMG_3.CR2  IMG_3.JPG                a pair
#
#   build-aux/bench/make-ambiguous-set.sh
set -euo pipefail

image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
corpus_volume="${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}"
docker run --rm -v "$corpus_volume:/c" "$image" sh -c 'set -e
P=/c/sets/s1-n99-pairs/photos
D=/c/sets/ambiguous/photos/a
mkdir -p "$D"
cp -p "$P/c00003_Canon_EOS_100D.CR2" "$D/IMG_1.CR2"
cp -p "$P/c00003_Canon_EOS_100D.JPG" "$D/IMG_1.JPG"
cp -p "$P/c00007_Canon_EOS_100D.JPG" "$D/IMG_1.JPEG"
cp -p "$P/c00011_Canon_EOS_100D.CR2" "$D/IMG_2.CR2"
cp -p "$P/c00002_Nikon_D600_14bit_lossless.NEF" "$D/IMG_2.NEF"
cp -p "$P/c00011_Canon_EOS_100D.JPG" "$D/IMG_2.JPG"
cp -p "$P/c00015_Canon_EOS_100D.CR2" "$D/IMG_3.CR2"
cp -p "$P/c00015_Canon_EOS_100D.JPG" "$D/IMG_3.JPG"
ls -l "$D"'
