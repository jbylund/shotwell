#!/bin/bash
# Start-up time of the application against the size of the library. Runs inside the
# shotwell-bench image; run-startup.sh starts it. See ../.agents.d/startup-measurement.md.
#
#   startup.sh snapshot BUILD NAME SIZE   make a library of SIZE photos with BUILD and keep it as NAME
#   startup.sh run BUILD NAME [REPEAT]    start BUILD on a copy of snapshot NAME, REPEAT times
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
# import, the library being ready. FINGERPRINT=1 adds what start-up built (see below). Environment:
# MONITOR (1), SETTLE_MS (2000), FINGERPRINT (0), PERF_STARTUP (1:
# record the main thread from the start of the process to the start of the import; needs
# --privileged and an image with perf), PERF_MODE (dwarf or fp), WINDOW_PROBE (1: uprobes on
# main, bench_counters_init, library_window_present and GTK's gsk_renderer_render, recorded
# system-wide with the exec of the process; adds window_s, the time from BenchCounters.init, the
# clock of import_start_s, to the call of present(), first_frame_s, to the first frame rendered
# after it, and exec_to_main_s; needs --privileged; the probes are removed after the run), SHIM
# (1: log the registrations of fundamental types and their threads, see below), SEED_TAGS (light or
# heavy: a snapshot whose photos have tags, see seed-library.py).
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
    export SHOTWELL_BENCHMARK_SETTLE_MS="${SETTLE_MS:-2000}"
    export SHOTWELL_BENCHMARK_FINGERPRINT="${FINGERPRINT:-0}"
    [ -n "${FINGERPRINT_DUMP:-}" ] && export SHOTWELL_BENCHMARK_FINGERPRINT_DUMP="/out/$FINGERPRINT_DUMP"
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
        "/corpus/sets/$(head -n 1 /tmp/fill.list)" "$size" "${SEED_TAGS:-}"
    sync
    stop_display
    rm -rf "$snap"; mkdir -p "$snap"
    mv "$HOME/Pictures" "$snap/Pictures"
    mv "$data_dir" "$snap/data"
    rows="$(python3 -I -c "import sqlite3,sys; print(sqlite3.connect('file:%s?mode=ro' % sys.argv[1], uri=True).execute('select count(*) from PhotoTable').fetchone()[0])" "$snap/data/data/photo.db")"
    printf 'build=%s\nsize=%s\nrows=%s\ntags=%s\ndate=%s\n' "$build" "$size" "$rows" "${SEED_TAGS:-none}" "$(date -u +%FT%TZ)" > "$snap/info.txt"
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
        rm -f "$out/$tag.win.txt"
        # SHIM=1: g_type_register_shim.c (built as /builds/shim.so) logs each registration of a
        # fundamental type with its thread to $tag.shim.txt
        pre=(); [ "${SHIM:-0}" = 1 ] && { rm -f "$out/$tag.shim.txt"; pre=(env LD_PRELOAD=/builds/shim.so SHIM_LOG="$out/$tag.shim.txt"); }
        t2=$(date +%s.%N)
        if [ "${WINDOW_PROBE:-0}" = 1 ]; then
            mountpoint -q /sys/kernel/tracing || mount -t tracefs nodev /sys/kernel/tracing
            group="win$(date +%N)"
            gtk="$(ldd "$shotwell" | grep -o '/[^ ]*libgtk-4[^ ]*')"
            perf probe -q -f -x "$shotwell" -a "$group:main=main" -a "$group:bench_init=bench_counters_init" \
                -a "$group:present=library_window_present"
            perf probe -q -f -x "$gtk" -a "$group:render=gsk_renderer_render"
            perf record -a -e "$group:*" -e sched:sched_process_exec -o "$HOME_DIR/win.data" > "$out/$tag.win.log" 2>&1 &
            rec=$!
            sleep 1
            dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
                --benchmark-import="$stage" > "$out/$tag.json" 2> "$out/$tag.log" || true
            kill -INT $rec; wait $rec || true
            perf script -i "$HOME_DIR/win.data" -F comm,pid,time,event > "$out/$tag.win.txt" 2>> "$out/$tag.win.log" || true
            perf probe -q -d "$group:*" || true
        elif [ "${PERF_STARTUP:-0}" = 1 ]; then
            dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
                --benchmark-import="$stage" > "$out/$tag.json" 2> "$out/$tag.log" &
            app=$!
            pid=
            for _ in $(seq 400); do pid=$(pgrep -x shotwell | head -1 || true); [ -n "$pid" ] && break; sleep 0.02; done
            graph=(--call-graph dwarf,16384); [ "${PERF_MODE:-dwarf}" = fp ] && graph=(-g)
            perf record -e cpu-clock -F 499 "${graph[@]}" -t "$pid" -o "$HOME_DIR/perf.data" > "$out/$tag.perf.log" 2>&1 &
            rec=$!
            # the CPU time of every thread of the application, once a second, with the name of the thread
            ( while kill -0 "$pid" 2>/dev/null; do
                  echo "T $(date +%s.%N)"
                  for t in /proc/"$pid"/task/*; do
                      [ -r "$t/stat" ] && echo "$(basename "$t") $(cat "$t/comm" 2>/dev/null) $(cut -d' ' -f3,14,15 "$t/stat" 2>/dev/null)"
                  done
                  sleep 1
              done > "$out/$tag.threads.txt" ) &
            sampler=$!
            wait $app || true
            wait $sampler 2>/dev/null || true
            kill -INT $rec; wait $rec || true
            cp "$HOME_DIR/perf.data" "$out/$tag.perf.data"
        else
            dbus-run-session -- ${pre[@]+"${pre[@]}"} "$shotwell" --datadir="$data_dir" --no-startup-progress "${mon[@]}" \
                --benchmark-import="$stage" > "$out/$tag.json" 2> "$out/$tag.log" || true
        fi
        t3=$(date +%s.%N)
        stop_display
        python3 -I - "$out/$tag.json" "$build" "$name" "$i" "$t0" "$t1" "$t2" "$t3" "${MONITOR:-1}" "$out/$tag.win.txt" <<'EOF'
import json, os, sys
path, build, name, i, t0, t1, t2, t3, monitor, win = sys.argv[1:]
try:
    d = json.load(open(path)); d = d.get("shotwell", d)
    start = d["import_start_s"]
except Exception as e:
    start = float("nan")
    d = {}
fingerprint = d.get("startup_fingerprint")
line = "STARTUP build=%s snapshot=%s run=%s monitor=%s import_start_s=%.2f copy_s=%.1f process_s=%.1f" % (
    build, name, i, monitor, start, float(t1) - float(t0), float(t3) - float(t2))
if os.path.exists(win):
    # perf script lines: COMM PID TIME: EVENT: ; keep the events of the shotwell process
    ev = []
    for l in open(win):
        p = l.split()
        if len(p) >= 4 and p[0] == "shotwell":
            ev.append((float(p[2].rstrip(":")), p[3].rstrip(":").split(":")[-1]))
    first = lambda e, after=0.0: next((t for t, n in ev if n == e and t >= after), None)
    t_exec, t_main, t_init, t_present = first("sched_process_exec"), first("main"), first("bench_init"), first("present")
    t_frame = first("render", t_present) if t_present is not None else None
    if t_init is not None and t_present is not None:
        line += " window_s=%.2f" % (t_present - t_init)
    if t_init is not None and t_frame is not None:
        line += " first_frame_s=%.2f" % (t_frame - t_init)
    if t_exec is not None and t_main is not None:
        line += " exec_to_main_s=%.3f" % (t_main - t_exec)
if fingerprint:
    line += " fingerprint=" + json.dumps(fingerprint, sort_keys=True, separators=(",", ":"))
print(line, flush=True)
EOF
        rm -rf "$HOME_DIR"
    done
    ;;
*) echo "usage: startup.sh snapshot BUILD NAME SIZE | run BUILD NAME [REPEAT]" >&2; exit 2 ;;
esac
