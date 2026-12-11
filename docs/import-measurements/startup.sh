#!/bin/bash
# Start-up time of the application against the size of the library. Runs inside the
# shotwell-bench image; run-startup.sh starts it. See ../.agents.d/startup-measurement.md.
#
#   startup.sh snapshot BUILD NAME SIZE   make a library of SIZE photos with BUILD and keep it as NAME
#   startup.sh run BUILD NAME [REPEAT]    start BUILD on a copy of snapshot NAME, REPEAT times
#   startup.sh migrate BUILD NAME NEW     open snapshot NAME with BUILD once and keep the library, in the schema of
#                                         BUILD, as snapshot NEW
#
# A snapshot is the library folder and the data directory (database, thumbnails) of a library that
# one build made: a real import of 300 photos, so that the build writes its own rows, and then the
# rows and files that seed-library.py makes. Every build that is measured starts on the same copy of
# the same snapshot. The paths in the database are absolute, so the library always lives under
# $HOME_DIR (a fixed directory): only one run can use it at a time, which the lock of
# run-startup.sh makes sure of.
#
# A run copies the snapshot (hard links for the files, a copy of the database), starts the
# application with the library monitor as MONITOR says (default 1) and one file to import, and
# prints one line: import_start_s is the time from the start of the process to the start of that
# import, the library being ready. Environment: MONITOR (1), SETTLE_MS (2000), PERF_STARTUP (1:
# record the main thread from the start of the process to the start of the import; needs
# --privileged and an image with perf), PERF_MODE (dwarf or fp), ROWS (1: also print a fingerprint of the rows of
# the library after the run, to compare builds: rows-fingerprint.py).
set -euo pipefail
mode="$1"; build="$2"; name="$3"
shotwell="/builds/$build/build/src/shotwell"
[ -x "$shotwell" ] || { echo "no build at $shotwell" >&2; exit 2; }
HOME_DIR=/work/startup-home
SNAPS=/work/startup-snap
out=/out
mkdir -p "$out"

weston_pid=
cleanup() { [ -n "$weston_pid" ] && kill "$weston_pid" 2>/dev/null || true; }
trap cleanup EXIT

environment() {
    rm -rf "$HOME_DIR"
    export HOME="$HOME_DIR/home" XDG_CONFIG_HOME="$HOME_DIR/home/.config" XDG_CACHE_HOME="$HOME_DIR/home/.cache" \
           XDG_DATA_HOME="$HOME_DIR/home/.local/share" XDG_RUNTIME_DIR="$HOME_DIR/runtime"
    mkdir -p "$HOME/Pictures" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
    chmod 0700 "$XDG_RUNTIME_DIR"
    export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
    export SHOTWELL_BENCHMARK_SETTLE_MS="${SETTLE_MS:-2000}" SHOTWELL_BENCHMARK_FINGERPRINT="${FINGERPRINT:-0}" SHOTWELL_BENCHMARK_TAGTEST="${TAGTEST:-0}"
    data_dir="$HOME_DIR/data"
}

start_display() {
    weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 \
        --width=1920 --height=1080 > "$HOME_DIR/weston.log" 2>&1 &
    weston_pid=$!
    for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
    export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland
}

stop_display() {
    kill "$weston_pid" 2>/dev/null || true
    wait "$weston_pid" 2>/dev/null || true
    weston_pid=
}

( cd /corpus/sets && find lib60k/photos -type f | sort > /tmp/fill.list )
( cd /corpus/sets && find lib60k-shuf/photos -type f | sort > /tmp/test.list )

case "$mode" in
snapshot)
    size="$4"
    snap="$SNAPS/$name"
    environment
    start_display
    stage="$HOME_DIR/stage"; mkdir -p "$stage"
    head -n 300 /tmp/fill.list > /tmp/first300.list
    ( cd /corpus/sets && xargs -d '\n' cp --parents -t "$stage" < /tmp/first300.list )
    dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress --no-runtime-monitoring \
        --benchmark-import="$stage" > "$out/snapshot-$name.import.json" 2> "$out/snapshot-$name.import.log"
    python3 -I /scenario/seed-library.py "$data_dir/data/photo.db" "$HOME/Pictures" \
        "/corpus/sets/$(head -n 1 /tmp/fill.list)" "$size"
    sync
    stop_display
    rm -rf "$snap"; mkdir -p "$snap"
    mv "$HOME/Pictures" "$snap/Pictures"
    mv "$data_dir" "$snap/data"
    rows="$(python3 -I -c "import sqlite3,sys; print(sqlite3.connect('file:%s?mode=ro' % sys.argv[1], uri=True).execute('select count(*) from PhotoTable').fetchone()[0])" "$snap/data/data/photo.db")"
    printf 'build=%s\nsize=%s\nrows=%s\ndate=%s\n' "$build" "$size" "$rows" "$(date -u +%FT%TZ)" > "$snap/info.txt"
    rm -rf "$HOME_DIR"
    echo "snapshot $name: $rows photos made by $build" >&2
    ;;
run)
    repeat="${4:-1}"
    snap="$SNAPS/$name"
    [ -d "$snap/Pictures" ] || { echo "no snapshot $name (have: $(ls "$SNAPS" 2>&1 | tr '\n' ' '))" >&2; exit 2; }
    for i in $(seq "$repeat"); do
        environment
        t0=$(date +%s.%N)
        cp -al "$snap/Pictures/." "$HOME/Pictures/"
        cp -a "$snap/data" "$data_dir"
        t1=$(date +%s.%N)
        stage="$HOME_DIR/stage"; mkdir -p "$stage"
        ( cd /corpus/sets && cp --parents "$(head -n 1 /tmp/test.list)" "$stage" )
        python3 -I -c "import os,sys; open(sys.argv[1], 'ab').write(os.urandom(4096))" "$(find "$stage" -type f | head -n 1)"
        start_display
        mon=(); [ "${MONITOR:-1}" = 0 ] && mon=(--no-runtime-monitoring)
        tag="startup-$name-$build-$i"
        t2=$(date +%s.%N)
        if [ "${PERF_STARTUP:-0}" = 1 ]; then
            dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
                --benchmark-import="$stage" > "$out/$tag.json" 2> "$out/$tag.log" &
            app=$!
            pid=
            for _ in $(seq 400); do pid=$(pgrep -x shotwell | head -1 || true); [ -n "$pid" ] && break; sleep 0.02; done
            graph=(--call-graph dwarf,16384); [ "${PERF_MODE:-dwarf}" = fp ] && graph=(-g)
            # the main thread (-t), or every thread of the process (-p)
            perf_target=(-t); [ "${PERF_ALL_THREADS:-0}" = 1 ] && perf_target=(-p)
            perf record -e cpu-clock -F 499 "${graph[@]}" "${perf_target[@]}" "$pid" -o "$HOME_DIR/perf.data" > "$out/$tag.perf.log" 2>&1 &
            rec=$!
            wait $app || true
            kill -INT $rec; wait $rec || true
            cp "$HOME_DIR/perf.data" "$out/$tag.perf.data"
        else
            dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
                --benchmark-import="$stage" > "$out/$tag.json" 2> "$out/$tag.log" || true
        fi
        t3=$(date +%s.%N)
        stop_display
        python3 -I - "$snap/data/data/photo.db" "$data_dir/data/photo.db" "$build" "$name" "$i" <<'EOF2'
import os, sqlite3, sys
def used(path):
    c = sqlite3.connect("file:%s?mode=ro" % path, uri=True)
    pages = c.execute("pragma page_count").fetchone()[0]
    free = c.execute("pragma freelist_count").fetchone()[0]
    size = c.execute("pragma page_size").fetchone()[0]
    return os.path.getsize(path), (pages - free) * size
before, after = used(sys.argv[1]), used(sys.argv[2])
print("DBSIZE build=%s snapshot=%s run=%s file_before=%d used_before=%d file_after=%d used_after=%d" % (
    sys.argv[3], sys.argv[4], sys.argv[5], before[0], before[1], after[0], after[1]), flush=True)
EOF2
        if [ "${ROWS:-0}" = 1 ]; then
            python3 -I /scenario/rows-fingerprint.py "$snap/data/data/photo.db" "$data_dir/data/photo.db" \
                | sed "s/^/ROWS build=$build run=$i /"
        fi
        python3 -I - "$out/$tag.json" "$build" "$name" "$i" "$t0" "$t1" "$t2" "$t3" "${MONITOR:-1}" <<'EOF'
import json, sys
path, build, name, i, t0, t1, t2, t3, monitor = sys.argv[1:]
try:
    d = json.load(open(path)); d = d.get("shotwell", d)
    start = d["import_start_s"]
except Exception as e:
    start = float("nan")
print("STARTUP build=%s snapshot=%s run=%s monitor=%s import_start_s=%.2f copy_s=%.1f process_s=%.1f" % (
    build, name, i, monitor, start, float(t1) - float(t0), float(t3) - float(t2)), flush=True)
if d.get("tag_test"):
    print("TAGTEST build=%s snapshot=%s run=%s %s" % (build, name, i, json.dumps(d["tag_test"], sort_keys=True)), flush=True)
if d.get("startup_fingerprint"):
    print("FINGERPRINT build=%s snapshot=%s run=%s %s" % (build, name, i, json.dumps(d["startup_fingerprint"], sort_keys=True)), flush=True)
EOF
        rm -rf "$HOME_DIR"
    done
    ;;
migrate)
    # a snapshot that BUILD has opened, which upgrades its database: the same library in the schema of BUILD, kept as
    # snapshot DST; the one photo that the run imports is in it
    dst="$4"
    snap="$SNAPS/$name"
    [ -d "$snap/Pictures" ] || { echo "no snapshot $name" >&2; exit 2; }
    environment
    cp -al "$snap/Pictures/." "$HOME/Pictures/"
    cp -a "$snap/data" "$data_dir"
    stage="$HOME_DIR/stage"; mkdir -p "$stage"
    ( cd /corpus/sets && cp --parents "$(head -n 1 /tmp/test.list)" "$stage" )
    python3 -I -c "import os,sys; open(sys.argv[1], 'ab').write(os.urandom(4096))" "$(find "$stage" -type f | head -n 1)"
    start_display
    dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress --no-runtime-monitoring \
        --benchmark-import="$stage" > "$out/migrate-$dst.json" 2> "$out/migrate-$dst.log" || true
    stop_display
    sync
    rm -rf "$SNAPS/$dst"; mkdir -p "$SNAPS/$dst"
    mv "$HOME/Pictures" "$SNAPS/$dst/Pictures"
    mv "$data_dir" "$SNAPS/$dst/data"
    rows="$(python3 -I -c "import sqlite3,sys; print(sqlite3.connect('file:%s?mode=ro' % sys.argv[1], uri=True).execute('select count(*) from PhotoTable').fetchone()[0])" "$SNAPS/$dst/data/data/photo.db")"
    printf 'build=%s\nsize=%s\nrows=%s\ndate=%s\nfrom=%s\n' "$build" "$(grep ^size= "$snap/info.txt" | cut -d= -f2)" "$rows" "$(date -u +%FT%TZ)" "$name" > "$SNAPS/$dst/info.txt"
    rm -rf "$HOME_DIR"
    echo "snapshot $dst: $rows photos, $name opened by $build" >&2
    ;;
*) echo "usage: startup.sh snapshot BUILD NAME SIZE | run BUILD NAME [REPEAT] | migrate BUILD NAME NEW" >&2; exit 2 ;;
esac
