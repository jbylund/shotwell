#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Makes the corpus sets formats-good, formats-bad and videos in the docker volume shotwell-bench-corpus (see
# formats-corpus-in-container.sh). Needs the sets real3k and s1-n9-* (make-corpus.sh), the set formats (fetch-formats.py of
# docs/import-measurements) and the image shotwell-bench:p9 (Dockerfile.formats).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
docker run --rm -v "${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}:/corpus" -v "$here:/bench:ro" \
    "${SHOTWELL_BENCH_IMAGE:-shotwell-bench:p9}" bash /bench/formats-corpus-in-container.sh
