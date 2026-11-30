#!/bin/bash
# Integration test of the XXH3 migration in the shotwell-bench container (headless, real imports).
#
#   docs/composite/itest.sh OLD_BUILD NEW_BUILD [SET]
#
# OLD_BUILD and NEW_BUILD are names given to build-aux/bench/build.sh (from the ../shotwell-bench
# worktree): OLD_BUILD is a build before the schema change, NEW_BUILD the build under test.
# SET is a corpus set (default s1-n11). Every scenario runs against one data directory that
# the old build made and the new build then opens, so the upgrade path is the real one.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
[ $# -ge 2 ] || { sed -n 2,9p "$0" >&2; exit 2; }

exec docker run --rm -e ITEST_SCENARIOS -e ITEST_OTHER_SET -e MONITOR_CASES -e MONITOR_LOG -e CONVERT_TIMEOUT -e BIG_SET -e MONITOR_DUMP -e MONITOR_SECONDS \
    -v shotwell-bench-builds:/builds -v shotwell-bench-corpus:/corpus -v shotwell-bench-work:/work \
    -v "$here:/itest:ro" shotwell-bench:latest bash /itest/itest-inner.sh "$1" "$2" "${3:-s1-n11}"
