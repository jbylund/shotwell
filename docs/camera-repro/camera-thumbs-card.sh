#!/bin/bash
# Host side (macOS: sips). docs/camera-repro/camera-thumbs-card.sh WORKDIR
#
# Makes the card shotwell-bench-camera-thumbs: the first 40 JPEGs of shotwell-bench-camera-mixed, each with an
# EXIF thumbnail of itself (160 pixels, by sips, inserted by exiv2), so that the camera's preview of an item and
# the thumbnail hash of its row in the library are of the same bytes. The other cards' JPEGs have no EXIF
# thumbnail, so "Hide imported" never matches them by thumbnail (cam2-hide-check.sh).
set -euo pipefail
work="$1"
mkdir -p "$work/in"
docker run --rm -v shotwell-bench-camera-mixed:/c:ro -v "$work/in":/out alpine \
    sh -c 'ls /c/DCIM/100MIX/*.JPG | head -40 | while read f; do cp "$f" /out/; done'
for f in "$work"/in/*.JPG; do sips -Z 160 "$f" --out "${f%.JPG}-thumb.jpg" > /dev/null; done
docker run --rm -v "$work/in":/in:ro -v shotwell-bench-camera-thumbs:/camera "${SHOTWELL_BENCH_IMAGE:-shotwell-bench:p8}" \
    bash -c 'set -e; mkdir -p /camera/DCIM/100THMB; cp /in/*.JPG /camera/DCIM/100THMB/; cd /camera/DCIM/100THMB
        for f in *.JPG; do exiv2 -it -l /in "$f"; done; echo "$(ls | wc -l) files"'
