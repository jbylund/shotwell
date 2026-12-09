#!/bin/bash
# Types searches into a build's search box on a copy of a snapshot and prints how long the filter
# took, for a build that has the hook of joe/tags-search-bench (SHOTWELL_BENCH_SEARCH). Runs inside
# the shotwell-bench image, like startup.sh:
#
#   docker run --rm -v shotwell-bench-builds:/builds -v shotwell-bench-work:/work \
#     -v "$PWD/docs/import-measurements:/scenario:ro" -v "$OUT:/out" shotwell-bench:p8 \
#     bash /scenario/tags-search-run.sh BUILD SNAPSHOT 'text|text|...' [DELAY_MS]
#
# Texts are separated by "|"; an empty text clears the box. DELAY_MS is the wait after the window is
# shown, so that start-up has finished (default 120000). The library is on a copy of the snapshot
# (hard links for the files); the monitor is off. One line per text on stdout: filter_ms is the
# time of the call that sets the text (the filter over every photo), idle_ms is the time until the
# main loop was idle again, shown is the number of photos left in the view. TIMEOUT (seconds, default
# 1800) ends a run that is stuck, for example behind a dialog.
set -euo pipefail
build="$1"; name="$2"; texts="$3"; delay="${4:-120000}"
shotwell="/builds/$build/build/src/shotwell"
[ -x "$shotwell" ] || { echo "no build at $shotwell" >&2; exit 2; }
HOME_DIR=/work/startup-home
snap="/work/startup-snap/$name"
[ -d "$snap/Pictures" ] || { echo "no snapshot $name" >&2; exit 2; }
out=/out; mkdir -p "$out"

weston_pid=
trap '[ -n "$weston_pid" ] && kill "$weston_pid" 2>/dev/null || true' EXIT
rm -rf "$HOME_DIR"
export HOME="$HOME_DIR/home" XDG_CONFIG_HOME="$HOME_DIR/home/.config" XDG_CACHE_HOME="$HOME_DIR/home/.cache" \
       XDG_DATA_HOME="$HOME_DIR/home/.local/share" XDG_RUNTIME_DIR="$HOME_DIR/runtime"
mkdir -p "$HOME/Pictures" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
data_dir="$HOME_DIR/data"
cp -al "$snap/Pictures/." "$HOME/Pictures/"
cp -a "$snap/data" "$data_dir"
weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 \
    --width=1920 --height=1080 > "$HOME_DIR/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland

tag="tags-search-$name-$build${TAG_SUFFIX:-}"
export SHOTWELL_BENCH_SEARCH="$texts" SHOTWELL_BENCH_SEARCH_DELAY_MS="$delay"
if [ "${PERF:-0}" = 1 ]; then
    # PERF=1 (needs --privileged): profile the main thread from PERF_DELAY_MS after the start of the
    # process (default: 100000, after start-up and the delay) to its end; PERF_ARGS replaces the options
    # of perf record (default: flat, 499 Hz). Writes $tag.perf.txt, the report by symbol.
    timeout "${TIMEOUT:-1800}" dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress \
        --no-runtime-monitoring > "$out/$tag.json" 2> "$out/$tag.log" &
    app=$!
    pid=
    for _ in $(seq 400); do pid=$(pgrep -x shotwell | head -1 || true); [ -n "$pid" ] && break; sleep 0.05; done
    read -r -a pargs <<< "${PERF_ARGS:--F 499}"
    perf record "${pargs[@]}" -D "${PERF_DELAY_MS:-100000}" -t "$pid" -o "$HOME_DIR/perf.data" > "$out/$tag.perf.log" 2>&1 &
    rec=$!
    wait "$app" || echo "exit status $?" >&2
    kill -INT "$rec" 2>/dev/null || true; wait "$rec" || true
    perf report --stdio --no-children --sort symbol -i "$HOME_DIR/perf.data" 2> "$out/$tag.perf.err" | head -80 > "$out/$tag.perf.txt" || true
else
    timeout "${TIMEOUT:-1800}" dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress \
        --no-runtime-monitoring > "$out/$tag.json" 2> "$out/$tag.log" || echo "exit status $?" >&2
fi
grep -a BENCH_SEARCH "$out/$tag.log" || { echo "no BENCH_SEARCH lines; see $out/$tag.log" >&2; exit 1; }
