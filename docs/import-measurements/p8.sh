#!/bin/bash
# P8 of docs/import-pipeline-design.md: does the cost of importing a photo depend on how many photos
# the library already has? Runs inside the shotwell-bench image, with the library monitor ON.
#
#   p8.sh BUILD OUT_PREFIX [SIZES]
#
# One library lives for the whole run. SIZES (default "0 10000 30000 60000 100000") are the numbers of
# photos in the library when a TEST import starts. The test import is always 3,000 photos that are
# in no earlier import (a slice of corpus set lib60k-shuf). Between the tests the library is grown to
# the next size by FILL imports of photos of sets lib60k and lib60k-b (also timed: the fill chunks are
# extra data points). Every import is one launch of "shotwell --benchmark-import DIR" on the same
# data directory, so each import starts with the library as the last one left it.
#
# Mounts: /builds (shotwell-bench-builds), /corpus (shotwell-bench-corpus, read only is fine),
# /work (a scratch volume), /bench (build-aux/bench). Environment: PAD (1: give the staged files different sizes), TEST_N (3000), EVICT (1: evict the
# staged source from the page cache before each import), TEST_SET (corpus set of the test imports, lib60k-shuf), SETTLE_MS (2000), MONITOR (0: no library monitor), KEEP_THUMBS (1: keep the thumbnails and the database of the test imports),
# AGAIN (1: import the files a second time), DUPES (1: a third of the files again under other names), CANCEL_AFTER_MS (cancel the test import after that long), FIX_MTIME (1: give the staged files one modification time), PERF_TEST (1: profile the test imports), PERF_MODE (dwarf or fp), PERF_STACK (bytes of stack a dwarf sample copies, 16384), PERF_SCOPE (main thread, or all), THREADS (1: sample each thread, with PERF_TEST or PROBE_TEST), STACKS (1: snapshots of every thread's stack, eu-stack), STRACE_TEST (1: the test imports under strace, for build-aux/bench/write-split.py; image shotwell-bench:p8strace).
set -euo pipefail
build="$1"; out="$2"; sizes="${3:-0 10000 30000 60000 100000}"
TEST_N="${TEST_N:-3000}"
shotwell="/builds/$build/build/src/shotwell"
[ -x "$shotwell" ] || { echo "no build at $shotwell" >&2; exit 2; }

run_dir="$(mktemp -d /work/p8.XXXXXX)"
weston_pid=
cleanup() { [ -n "$weston_pid" ] && kill "$weston_pid" 2>/dev/null || true; rm -rf "$run_dir"; }
trap cleanup EXIT

export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache" \
       XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
# the library folder must exist when the application starts, or it picks the fallback copy (it asks the folder for its file system type)
mkdir -p "$HOME/Pictures" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
export SHOTWELL_BENCHMARK_SETTLE_MS="${SETTLE_MS:-2000}"
data_dir="$run_dir/data"

weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 \
    --width=1920 --height=1080 > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland

# the file lists (relative to /corpus/sets), in a fixed order
( cd /corpus/sets && { find lib60k/photos -type f | sort; find lib60k-b/photos -type f | sort; } ) > "$run_dir/fill.list"
( cd /corpus/sets && find ${TEST_SET:-lib60k-shuf}/photos -type f | sort ) > "$run_dir/test.list"
fill_pos=0; test_pos=0
stage="$run_dir/stage"
n_total=0
echo "p8: build $build, cpus $(nproc), fill list $(wc -l < "$run_dir/fill.list"), test list $(wc -l < "$run_dir/test.list")" >&2

library_rows() {
    python3 -I - "$data_dir/data/photo.db" <<'EOF'
import sqlite3, sys
try:
    c = sqlite3.connect("file:%s?mode=ro" % sys.argv[1], uri=True)
    print(c.execute("select count(*) from PhotoTable").fetchone()[0])
except Exception:
    print(0)
EOF
}

# import_chunk KIND LIST START COUNT LABEL
import_chunk() {
    local kind="$1" list="$2" start="$3" count="$4" label="$5" again="${6:-}"
    if [ -z "$again" ]; then
    rm -rf "$stage"; mkdir -p "$stage"
    ( cd /corpus/sets && sed -n "$((start + 1)),$((start + count))p" "$run_dir/$list" | xargs -d '\n' cp --parents -t "$stage" )
    if [ "${DUPES:-0}" = 1 ] && [ "$kind" = test ]; then
        # a third of the files again under other names, one that sorts before the name and one that sorts after
        ( cd "$stage" && find . -type f | sort | head -n "$((count / 3))" | while read -r f; do
            d=$(dirname "$f"); b=$(basename "$f")
            cp -p "$f" "$d/0dup_$b"; cp -p "$f" "$d/zdup_$b"
        done )
    fi
    if [ "${PAD:-0}" = 1 ]; then
        # the corpus is one JPEG with other dates, so every file has one size and the monitor's lookup
        # by file size matches the whole library; real files have many sizes. Zero bytes after the end of
        # a JPEG are ignored by the decoders.
        python3 -I - "$stage" "$kind$start" <<'EOF2'
import os, random, sys
rnd = random.Random(sys.argv[2])
for d, _, names in os.walk(sys.argv[1]):
    for name in sorted(names):
        with open(os.path.join(d, name), "ab") as fh:
            fh.write(b"\0" * rnd.randrange(0, 8192))
EOF2
    fi
    # FIX_MTIME=1: every staged file has the same modification time, so that the rows of two runs can be compared
    [ "${FIX_MTIME:-0}" = 1 ] && find "$stage" -type f -exec touch -d @1700000000 {} +
    sync
    [ "${EVICT:-1}" = 1 ] && python3 -I /bench/evict.py "$stage"
    fi
    local before; before="$(library_rows)"
    mkdir -p "$XDG_CACHE_HOME/shotwell"; : > "$XDG_CACHE_HOME/shotwell/shotwell.log"
    local t0 t1 status
    t0=$(date +%s.%N)
    set +e
    local mon=(); [ "${MONITOR:-1}" = 0 ] && mon=(--no-runtime-monitoring)
    unset SHOTWELL_BENCHMARK_CANCEL_AFTER_MS
    [ "$kind" = test ] && [ -n "${CANCEL_AFTER_MS:-}" ] && export SHOTWELL_BENCHMARK_CANCEL_AFTER_MS="$CANCEL_AFTER_MS"
    if [ "$kind" = test ] && [ "${PERF_TEST:-0}" = 1 ]; then
        # the main thread of the test import, DWARF call stacks, software clock (the VM has no PMU)
        dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
            --benchmark-import="$stage" > "$out.$label.json" 2> "$out.$label.stderr.log" &
        local app=$! pid=
        for _ in $(seq 400); do pid=$(pgrep -x shotwell | head -1); [ -n "$pid" ] && break; sleep 0.02; done
        # THREADS=1: each thread's CPU, state and wait channel every THREADS_EVERY_S (0.05 s; threads.py)
        [ "${THREADS:-0}" = 1 ] && python3 -I /scenario/threads.py "$pid" "$out.$label.threads.jsonl" "${THREADS_EVERY_S:-0.05}" &
        # STACKS=1: STACKS_N snapshots of every thread's stack (eu-stack), the first after STACKS_DELAY_S, then every STACKS_EVERY_S
        [ "${STACKS:-0}" = 1 ] && ( sleep "${STACKS_DELAY_S:-1.5}"; i=0; while [ -d "/proc/$pid" ] && [ $i -lt "${STACKS_N:-8}" ]; do
            eu-stack -p "$pid" > "$out.$label.stacks.$i.txt" 2>&1; i=$((i + 1)); sleep "${STACKS_EVERY_S:-0.4}"; done ) &
        # PERF_MODE fp: frame pointer call chains (the kernel strips the pointer authentication bits of
        # arm64 return addresses; dwarf does not); PERF_SCOPE all: every process of the machine, so the worker threads and the glycin loaders are in it (-p did not follow the threads of one run)
        local graph=(--call-graph "dwarf,${PERF_STACK:-16384}") target=(-t "$pid")
        [ "${PERF_MODE:-dwarf}" = fp ] && graph=(-g)
        [ "${PERF_SCOPE:-main}" = all ] && target=(-a)
        perf record -e cpu-clock -F 499 "${graph[@]}" "${target[@]}" -o "$run_dir/perf.data" > "$out.$label.perf.log" 2>&1 &
        local rec=$!
        wait $app; status=$?
        # a system-wide record has no process to end with
        kill -INT $rec
        wait $rec
        cp "$run_dir/perf.data" "$out.$label.perf.data"
        perf report -i "$run_dir/perf.data" --children --stdio -g none --sort sym 2>/dev/null | grep -E '^ +[0-9]' | head -80 > "$out.$label.perf-main-children.txt"
        perf report -i "$run_dir/perf.data" --no-children --stdio -g none --sort dso,sym 2>/dev/null | grep -E '^ +[0-9]' | head -60 > "$out.$label.perf-main-self.txt"
    elif [ "$kind" = test ] && [ "${PROBE_TEST:-0}" = 1 ]; then
        # the memory of the test import: the machine's vmstat and stat before and after, the transparent huge page
        # settings, and the process's smaps_rollup every PROBE_EVERY_S (1 s; reading it holds the process's memory map lock)
        cat /sys/kernel/mm/transparent_hugepage/enabled /sys/kernel/mm/transparent_hugepage/defrag > "$out.$label.thp.txt"
        cat /proc/vmstat > "$out.$label.vmstat0"; cat /proc/stat > "$out.$label.stat0"
        dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
            --benchmark-import="$stage" > "$out.$label.json" 2> "$out.$label.stderr.log" &
        local app=$! pid=
        for _ in $(seq 400); do pid=$(pgrep -x shotwell | head -1); [ -n "$pid" ] && break; sleep 0.02; done
        # THREADS=1: each thread's CPU, state and wait channel every THREADS_EVERY_S (0.05 s; threads.py)
        [ "${THREADS:-0}" = 1 ] && python3 -I /scenario/threads.py "$pid" "$out.$label.threads.jsonl" "${THREADS_EVERY_S:-0.05}" &
        # STACKS=1: STACKS_N snapshots of every thread's stack (eu-stack), the first after STACKS_DELAY_S, then every STACKS_EVERY_S
        [ "${STACKS:-0}" = 1 ] && ( sleep "${STACKS_DELAY_S:-1.5}"; i=0; while [ -d "/proc/$pid" ] && [ $i -lt "${STACKS_N:-8}" ]; do
            eu-stack -p "$pid" > "$out.$label.stacks.$i.txt" 2>&1; i=$((i + 1)); sleep "${STACKS_EVERY_S:-0.4}"; done ) &
        (
            while [ -r "/proc/$pid/smaps_rollup" ]; do
                printf '%s ' "$(date +%s.%N)"; awk '/^(Rss|Anonymous|AnonHugePages):/ {printf "%s %s ", $1, $2}' "/proc/$pid/smaps_rollup"
                awk '/^Threads:/ {printf "%s %s", $1, $2}' "/proc/$pid/status"; echo
                sleep "${PROBE_EVERY_S:-1}"
            done
        ) > "$out.$label.probe.txt" &
        local probe=$!
        wait $app; status=$?
        wait $probe
        cat /proc/vmstat > "$out.$label.vmstat1"; cat /proc/stat > "$out.$label.stat1"
    elif [ "$kind" = test ] && [ "${STRACE_TEST:-0}" = 1 ]; then
        # the writes, opens, unlinks and syncs of every thread, with the file of each descriptor, for
        # build-aux/bench/write-split.py (image shotwell-bench:p8strace)
        dbus-run-session -- strace -f -y -qq -s 0 -o "$out.$label.strace" \
            -e trace=write,pwrite64,writev,pwritev,pwritev2,openat,unlinkat,ftruncate,renameat,renameat2,copy_file_range,sendfile,fsync,fdatasync \
            "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
            --benchmark-import="$stage" > "$out.$label.json" 2> "$out.$label.stderr.log"
        status=$?
    else
        dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
            --benchmark-import="$stage" > "$out.$label.json" 2> "$out.$label.stderr.log"
        status=$?
    fi
    set -e
    t1=$(date +%s.%N)
    cp "$XDG_CACHE_HOME/shotwell/shotwell.log" "$out.$label.shotwell.log"
    if [ "${KEEP_THUMBS:-0}" = 1 ] && [ "$kind" = test ]; then
        mkdir -p "$out.$label.keep"
        cp -r "$(find "$run_dir" -type d -name thumbs | head -1)" "$out.$label.keep/thumbs"
        cp "$data_dir/data/photo.db" "$out.$label.keep/photo.db"
        # every file of the library, with its size, so that a copy that is left over can be seen
        ( cd "$HOME/Pictures" && find . -type f -printf '%P %s\n' | sort ) > "$out.$label.keep/library.list"
    fi
    local after; after="$(library_rows)"
    local wall; wall="$(python3 -c "print(round($t1-$t0,2))")"
    echo "$label kind=$kind library_before=$before library_after=$after files=$count exit=$status process_wall_s=$wall" | tee -a "$out.summary.txt" >&2
    # AGAIN=1: import the same files a second time, into the library the first import made
    if [ "${AGAIN:-0}" = 1 ] && [ "$kind" = test ] && [ -z "$again" ]; then
        import_chunk "$kind" "$list" "$start" "$count" "${label}b" again
    fi
}

: > "$out.summary.txt"
for size in $sizes; do
    # grow the library to $size
    if [ "${SEED:-0}" = 1 ] && [ "$size" -gt 0 ]; then
        # SEED=1: one real import of 300 photos (the build writes its own rows), then the rows and files are made by seed-library.py
        if [ "$(library_rows)" -lt 300 ]; then
            import_chunk fill fill.list "$fill_pos" 300 "fill000000"
            fill_pos=$((fill_pos + 300))
        fi
        python3 -I /scenario/seed-library.py "$data_dir/data/photo.db" "$HOME/Pictures" "/corpus/sets/$(sed -n 1p "$run_dir/fill.list")" "$size" >&2
        sync
    fi
    while :; do
        have="$(library_rows)"
        [ "$have" -ge "$size" ] && break
        need=$((size - have)); [ "$need" -gt 10000 ] && need=10000
        import_chunk fill fill.list "$fill_pos" "$need" "fill$(printf %06d "$((have))")"
        fill_pos=$((fill_pos + need))
    done
    import_chunk test test.list "$test_pos" "$TEST_N" "test$(printf %06d "$size")"
    test_pos=$((test_pos + TEST_N))
done
cp "$data_dir/data/photo.db" "$out.photo.db" 2>/dev/null || true
echo "p8 done" >&2
