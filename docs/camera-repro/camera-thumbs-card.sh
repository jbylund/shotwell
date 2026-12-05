#!/bin/bash
# Host side (macOS: sips). docs/camera-repro/camera-thumbs-card.sh WORKDIR [SOURCE_VOLUME DEST_VOLUME COUNT]
#
# Makes a card whose JPEGs have an EXIF thumbnail of themselves (160 pixels, by sips, inserted by exiv2), so that
# the camera's preview of an item and the thumbnail hash of its row in the library are of the same bytes: the first
# COUNT JPEGs of SOURCE_VOLUME, in DEST_VOLUME's /DCIM/100THMB. The default is shotwell-bench-camera-thumbs, 40 of
# shotwell-bench-camera-mixed. The other cards' JPEGs have no EXIF thumbnail, so "Hide imported" never matches them
# by thumbnail (cam2-hide-check.sh).
set -euo pipefail
work="$1"; source="${2:-shotwell-bench-camera-mixed}"; dest="${3:-shotwell-bench-camera-thumbs}"; count="${4:-40}"
mkdir -p "$work/in"
docker run --rm -v "$source":/c:ro -v "$work/in":/out alpine \
    sh -c 'find /c/DCIM -name "*.JPG" | sort | head -'"$count"' | while read f; do cp "$f" /out/; done'
for f in "$work"/in/*.JPG; do sips -Z 160 "$f" --out "${f%.JPG}-thumb.jpg" > /dev/null; done
docker run --rm -v "$work/in":/in:ro -v "$dest":/camera "${SHOTWELL_BENCH_IMAGE:-shotwell-bench:p8}" \
    bash -c 'set -e; mkdir -p /camera/DCIM/100THMB; cp /in/*.JPG /camera/DCIM/100THMB/; cd /camera/DCIM/100THMB
        for f in *.JPG; do exiv2 -it -l /in "$f"; done; echo "$(ls | wc -l) files"'
