#!/bin/bash
# Build the shotwell-fork .deb from a checkout, in the builder image.
#
#   .github/deb/build.sh SOURCE_DIR OUT_DIR [VERSION_SUFFIX]
#
# Builds the image (.github/deb/Dockerfile) if it is not there.
set -euo pipefail
src=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
image=${SHOTWELL_DEB_IMAGE:-shotwell-deb-builder:latest}
here=$(cd "$(dirname "$0")" && pwd)
docker image inspect "$image" >/dev/null 2>&1 \
    || docker build -t "$image" "$here"
docker run --rm -e VERSION_SUFFIX="${3:-}" -v "$src":/src:ro -v "$out":/out \
    -v "$here/build-deb.sh":/build-deb.sh:ro "$image" bash /build-deb.sh
