#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Does the v2 import (SHOTWELL_IMPORT_PIPELINE=v2) give what the old import gives? For each case it makes
# an import with the old pipeline and one with v2 from the same corpus set, keeps both runs, and compares
# them with equiv.py (rows, developments, events, tags, the bytes of the files and of the thumbnails), and compares
# what the import reported: the counts of each result, and for each file its identifiers, its result, what it
# duplicates and its message (the "per_file" list of the benchmark's JSON).
#
#   build-aux/bench/equiv-matrix.sh [--baseline BUILD] BUILD [CASE...]
#   build-aux/bench/equiv-matrix.sh --invariants BUILD [CASE...]
#
# The old import is made with --baseline (default: BUILD itself, which has both while the old one exists), the
# new one with BUILD.
#
# A CASE is SET or SET:NAME=VALUE,NAME=VALUE (variables of the run); without any, the cases below are run.
# THUMBNAIL_TOLERANCE=N in the environment: thumbnails that are not the same bytes are the same if they differ by at most
# N of 255 on average (for the sets of RAW files, whose thumbnails come from the embedded JPEG another way).
# Prints one line for each case and exits with 1 if any of them differs.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
image="${SHOTWELL_BENCH_IMAGE:-shotwell-bench:latest}"
work_volume="${SHOTWELL_BENCH_WORK_VOLUME:-shotwell-bench-work}"
baseline=
invariants=
if [ "${1:-}" = --baseline ]; then baseline="$2"; shift 2; fi
if [ "${1:-}" = --invariants ]; then invariants=1; shift; fi
build="$1"; shift
baseline="${baseline:-$build}"

cases=("$@")
if [ -n "$invariants" ] && [ ${#cases[@]} -eq 0 ]; then
    # imports that are cut short at different moments (design P7): the library must be consistent whenever it is
    cases=(
        "real3k:SHOTWELL_BENCHMARK_CANCEL_AFTER_MS=150" "real3k:SHOTWELL_BENCHMARK_CANCEL_AFTER_MS=700"
        "rawjpeg600:SHOTWELL_BENCHMARK_CANCEL_AFTER_MS=1500" "rawjpeg600:SHOTWELL_BENCHMARK_CANCEL_AFTER_MS=3000"
        "raw600:SHOTWELL_BENCHMARK_CANCEL_AFTER_MS=1500" "formats-good:SHOTWELL_BENCHMARK_CANCEL_AFTER_MS=300"
        "videos:SHOTWELL_BENCHMARK_CANCEL_AFTER_MS=500" "real3k" "rawjpeg600" "raw600" "formats-good" "formats-bad" "videos"
        "ambiguous" "ambiguous:SHOTWELL_BENCHMARK_LAZY_JOBS=1" "dupes" "dupes:SHOTWELL_BENCHMARK_LAZY_JOBS=1"
        # photos in the trash (with and without their file) and offline, brought back by the same files again
        "s1-n99:SHOTWELL_BENCHMARK_REIMPORT=1" "s1-n99:SHOTWELL_BENCHMARK_REIMPORT=1,SHOTWELL_BENCHMARK_LAZY_JOBS=1"
        "s1-n99-pairs:SHOTWELL_BENCHMARK_REIMPORT=1"
    )
fi
if [ ${#cases[@]} -eq 0 ]; then
    cases=(
        s1-n99 s1-n99-pairs corrupt-jpeg synth-video
        "s1-n99:SHOTWELL_FAIL_EVERY=7" "s1-n99:SHOTWELL_SKIP_EVERY=11" "s1-n99-pairs:SHOTWELL_FAIL_EVERY=5"
        "s1-n99:SHOTWELL_HASH_THREADS=1,SHOTWELL_IMPORT_WORKERS=1" "s1-n99:SHOTWELL_HASH_THREADS=8,SHOTWELL_IMPORT_WORKERS=32"
        real3k raw600 rawjpeg600
        "s1-n99:SHOTWELL_BENCHMARK_LAZY_JOBS=1" "s1-n99-pairs:SHOTWELL_BENCHMARK_LAZY_JOBS=1" "real3k:SHOTWELL_BENCHMARK_LAZY_JOBS=1"
        "corrupt-jpeg:SHOTWELL_BENCHMARK_LAZY_JOBS=1" "s1-n99:SHOTWELL_BENCHMARK_LAZY_JOBS=1,SHOTWELL_FAIL_EVERY=7"
        collide "collide:SHOTWELL_BENCHMARK_LAZY_JOBS=1"
        ambiguous "ambiguous:SHOTWELL_BENCHMARK_LAZY_JOBS=1"
        dupes "dupes:SHOTWELL_BENCHMARK_LAZY_JOBS=1"
    )
fi

# run.sh --keep leaves the run in the work volume and says where
run_case() {
    local set="$1" vars="$2" variant="$3" args=() which="$baseline"
    [ "$variant" = v2 ] && { [ -n "${NO_V2_ENV:-}" ] || args+=(--env SHOTWELL_IMPORT_PIPELINE=v2); which="$build"; }
    local pair pairs
    IFS=, read -ra pairs <<< "$vars"
    for pair in ${pairs[@]+"${pairs[@]}"}; do [ -n "$pair" ] && args+=(--env "$pair"); done
    "$here/run.sh" --mode unthrottled --keep --no-decode-bound --set "$set" --out "${TMPDIR:-/tmp}/equiv-matrix-results" \
        ${args[@]+"${args[@]}"} "$which" 2>&1 | awk '/^kept / {dir = $2} /^result: / {json = $2} END {print dir, json}'
}

status=0
for entry in "${cases[@]}"; do
    set="${entry%%:*}"; vars=""
    [ "$entry" != "$set" ] && vars="${entry#*:}"
    if [ -n "$invariants" ]; then
        read -r new new_json <<< "$(run_case "$set" "$vars" v2)"
        if [ -z "$new" ]; then echo "$entry: no run kept"; status=1; continue; fi
        result="$(docker run --rm -v "$work_volume:/work" -v "$here:/bench:ro" -v "$(dirname "$new_json"):/results:ro" "$image" \
            python3 -I /bench/invariants.py "$new" "/results/$(basename "$new_json")" 2>&1)"
        code=$?
        echo "$entry: $( [ $code -eq 0 ] && echo HOLDS || echo BROKEN ) | $(echo "$result" | head -1)"
        [ $code -ne 0 ] && { echo "$result" | tail -n +2 | head -10; status=1; }
        docker run --rm -v "$work_volume:/work" "$image" rm -rf "$new"
        continue
    fi
    read -r old old_json <<< "$(run_case "$set" "$vars" old)"
    read -r new new_json <<< "$(run_case "$set" "$vars" v2)"
    if [ -z "$old" ] || [ -z "$new" ]; then
        echo "$entry: no run kept (old '$old', v2 '$new')"; status=1; continue
    fi
    # what the import reports: how many files were imported, and why the others were not
    report="$(python3 -I - "$old_json" "$new_json" <<'PY'
import json, os, re, sys
a, b = (json.load(open(p))["shotwell"] for p in sys.argv[1:3])
keys = ("imported_files", "associated_files", "failures", "results")
# and the reason of each file that was not imported, by file name ("benchmark: PATH: REASON" of the log of the benchmark)
def reasons(path):
    log = path[:-len(".json")] + ".stderr.log"
    out = []
    if os.path.exists(log):
        for line in open(log, errors="replace"):
            m = re.match(r"benchmark: (/\S.*?): ([A-Z][^:]*?)\s*$", line)
            if m:
                out.append((os.path.basename(m.group(1)), m.group(2).strip()))
    return sorted(out)
ra, rb = reasons(sys.argv[1]), reasons(sys.argv[2])
if ra != rb:
    print("DIFFERENT REASONS: " + "; ".join("%s: %s -> %s" % (n, dict(ra).get(n), dict(rb).get(n)) for n in sorted({x[0] for x in ra} | {x[0] for x in rb}) if dict(ra).get(n) != dict(rb).get(n))[:900])
    sys.exit(1)
same = all(a.get(k) == b.get(k) for k in keys)
# and what was reported for each file (per_file: the identifiers, the file, the result, what it duplicates and the
# message), with the paths of each run in the messages made the same. Units whose names collide in a folder take
# their numbers in the order the workers finish (IMG_0003.ORF and IMG_0003_1.JPG, or IMG_0003_1.ORF and
# IMG_0003.JPG), so a number is taken out of the name of a file when another entry of its folder has the plain stem; the
# entries are compared as a multiset, with their results, duplicates and messages.
NUMBERED = re.compile(r"^(?P<stem>.*)_\d+(?P<ext>\.[^./]*)$")
def stem(path):
    return re.sub(r"\.[^./]*$", "", path)
def per_file(run):
    if "per_file" not in run:
        return None
    entries = []
    for entry in run["per_file"]:
        message = entry.get("message")
        if message:
            message = message.replace(run["library_dir"], "LIB").replace(run["source_dir"], "SRC")
        entries.append(dict(entry, message=message))
    keys = ("src", "dest", "file")
    stems = {stem(e[k]) for e in entries for k in keys if isinstance(e.get(k), str)}
    def unnumbered(path):
        m = NUMBERED.match(path) if isinstance(path, str) else None
        return m.group("stem") + m.group("ext") if m and m.group("stem") in stems else path
    return sorted(json.dumps(dict(e, **{k: unnumbered(e[k]) for k in keys if k in e}), sort_keys=True) for e in entries)
pa, pb = per_file(a), per_file(b)
if pa is None or pb is None:
    print("NO PER-FILE RESULTS in %s" % ("the baseline" if pa is None else "the build"))
    sys.exit(1)
if pa != pb:
    only_a, only_b = sorted(set(pa) - set(pb)), sorted(set(pb) - set(pa))
    print("DIFFERENT PER-FILE RESULTS: %d only in the baseline, %d only in the build; first: %s | %s" % (
        len(only_a), len(only_b), only_a[:1], only_b[:1]))
    sys.exit(1)
print(("same report, %d reasons, %d per file" % (len(ra), len(pa)) if same else "DIFFERENT REPORT") + ": " + ", ".join("%s=%s" % (k, b.get(k)) for k in keys if k != "results") + " " + json.dumps(b.get("results")))
sys.exit(0 if same else 1)
PY
)"
    report_code=$?
    result="$(docker run --rm -e THUMBNAIL_TOLERANCE="${THUMBNAIL_TOLERANCE:-}" -v "$work_volume:/work" -v "$here:/bench:ro" "$image" python3 -I /bench/equiv.py "$old" "$new" 2>&1)"
    code=$?
    [ $report_code -ne 0 ] && code=1
    # with THUMBNAIL_TOLERANCE, how far the thumbnails that are not the same bytes are from each other at most
    moved="$(echo "$result" | grep -o 'the same picture to [0-9.]*' | awk '{print $NF}')"
    echo "$entry: $( [ $code -eq 0 ] && echo SAME || echo DIFFERENT ) | $report |${moved:+ thumbnails within $moved of 255 |} $(echo "$result" | tail -1)"
    [ $code -ne 0 ] && { echo "$result" | head -20; status=1; }
    docker run --rm -v "$work_volume:/work" "$image" rm -rf "$old" "$new"
done
exit $status
