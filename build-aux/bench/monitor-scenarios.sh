#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Does the library monitor of BUILD do what the monitor of the baseline does? For each scenario it makes the same
# library (an import by BUILD of SET, monitor off), changes the library folder on disk the same way (moves, renames,
# changed bytes, new files, duplicates, deletions: build-aux/bench/monitor-scenario.py), starts the baseline and BUILD
# on it with the monitor on, and compares what is left (rows, events, tags, files, thumbnails) with equiv.py.
#
#   build-aux/bench/monitor-scenarios.sh [--baseline BUILD] [--set SET] BUILD [SCENARIO...]
#
# Without scenarios, all of them are run. Prints one line for each and exits with 1 if any differs.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
builds_volume="${SHOTWELL_BENCH_BUILDS_VOLUME:-shotwell-bench-builds}"
corpus_volume="${SHOTWELL_BENCH_CORPUS_VOLUME:-shotwell-bench-corpus}"
work_volume="${SHOTWELL_BENCH_WORK_VOLUME:-shotwell-bench-work}"
baseline=; set_name=real3k
while [ "${1:-}" = --baseline ] || [ "${1:-}" = --set ]; do
    case "$1" in --baseline) baseline="$2";; --set) set_name="$2";; esac
    shift 2
done
build="$1"; shift
baseline="${baseline:-$build}"
scenarios=("$@")
if [ ${#scenarios[@]} -eq 0 ]; then
    scenarios=(none move rename touch grow same_stamp metadata delete delete_restore new duplicate move_and_grow swap everything)
fi
sandbox=(--security-opt seccomp=unconfined --security-opt systempaths=unconfined)

in_container() {
    docker run --rm "${sandbox[@]}" -v "$builds_volume:/builds:ro" -v "$corpus_volume:/corpus:ro" \
        -v "$work_volume:/work" -v "$here:/bench:ro" ${MONITOR_ENV[@]+"${MONITOR_ENV[@]}"} "$image" "$@"
}
MONITOR_ENV=()
for v in MIN_S QUIET_S MAX_S N_FILES AUTO_IMPORT; do [ -n "${!v:-}" ] && MONITOR_ENV+=(-e "$v=${!v}"); done

status=0
for scenario in "${scenarios[@]}"; do
    stamp="$$-$scenario"
    ok=1
    for side in A B; do
        which="$baseline"; [ $side = B ] && which="$build"
        if ! in_container /bench/monitor-scenario-in-container.sh "$build" "$which" "$set_name" "$scenario" "mscn-$stamp-$side" \
            2> "${TMPDIR:-/tmp}/mscn-$stamp-$side.log"; then
            ok=0; echo "$scenario: run $side failed"; tail -5 "${TMPDIR:-/tmp}/mscn-$stamp-$side.log"
        fi
    done
    if [ $ok = 1 ]; then
        result="$(in_container env COMPARE_TIMESTAMP_CHECKS=1 THUMBNAIL_TOLERANCE="${THUMBNAIL_TOLERANCE:-}" python3 -I /bench/equiv.py "/work/mscn-$stamp-A" "/work/mscn-$stamp-B" 2>&1)"
        code=$?
        echo "$scenario: $( [ $code -eq 0 ] && echo SAME || echo DIFFERENT ) | $(echo "$result" | tail -1 | cut -c1-300)"
        [ $code -ne 0 ] && { echo "$result" | head -20; status=1; }
    else
        status=1
    fi
    [ -z "${KEEP:-}" ] && in_container rm -rf "/work/mscn-$stamp-A" "/work/mscn-$stamp-B"
done
exit $status
