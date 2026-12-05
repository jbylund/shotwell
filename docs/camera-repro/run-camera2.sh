#!/bin/bash
# In the container: run-camera2.sh BUILD OUTPREFIX
# The camera card is mounted at /camera. Writes OUTPREFIX.report.json, .dump, .stderr.log and
# prints "exit N after S s". SHOTWELL_BENCH_* variables from the environment reach the app. KEEP_DIR=DIR makes
# the run in DIR and keeps its home and data folders there (the library, for build-aux/bench/equiv.py).
set -uo pipefail
build="$1"; out="$2"
if [ -n "${KEEP_DIR:-}" ]; then
    # the run is made in KEEP_DIR, so that the paths in its database are the paths of the kept library
    # REUSE_DIR=1 keeps what is there (a library to run again)
    run_dir="$KEEP_DIR"; if [ -z "${REUSE_DIR:-}" ]; then rm -rf "$run_dir"; mkdir -p "$run_dir"; fi
    trap 'kill ${weston_pid:-0} 2>/dev/null; rm -rf "$run_dir/runtime"' EXIT
else
    run_dir="$(mktemp -d /tmp/camrun.XXXXXX)"
    trap 'kill ${weston_pid:-0} 2>/dev/null; rm -rf "$run_dir"' EXIT
fi
export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache" XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"; chmod 0700 "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 --width=1920 --height=1080 --debug > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland
export SHOTWELL_WARNING=1 SHOTWELL_CRITICAL=1
export SHOTWELL_BENCH_CAMERA_DIR=/camera SHOTWELL_BENCH_REPORT="$out.report.json" SHOTWELL_BENCH_DUMP="$out.dump"
t0=$(date +%s%N)
timeout "${CAM_TIMEOUT:-600}" dbus-run-session -- /builds/$build/build/src/shotwell --datadir="$run_dir/data" --no-runtime-monitoring --no-startup-progress > "$out.stdout.log" 2> "$out.stderr.log"
rc=$?
cp "$XDG_CACHE_HOME/shotwell/shotwell.log" "$out.shotwell.log"
echo "exit $rc after $(( ($(date +%s%N) - t0) / 1000000 )) ms" > "$out.exit"
