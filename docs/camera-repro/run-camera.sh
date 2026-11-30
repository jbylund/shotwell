#!/bin/bash
# in container: run-camera.sh BUILD OUTPREFIX
set -uo pipefail
build="$1"; out="$2"
run_dir="$(mktemp -d /work/camrun.XXXXXX)"
trap 'kill ${weston_pid:-0} 2>/dev/null; rm -rf "$run_dir"' EXIT
export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache" XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"; chmod 0700 "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 --width=1920 --height=1080 > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland
export SHOTWELL_BENCH_CAMERA_DIR=/camera SHOTWELL_BENCH_CAMERA_CSV="$out.csv"
t0=$(date +%s.%N)
timeout "${CAM_TIMEOUT:-1500}" dbus-run-session -- /builds/$build/build/src/shotwell --datadir="$run_dir/data" --no-runtime-monitoring --no-startup-progress > "$out.json" 2> "$out.stderr.log"
echo "exit $? after $(echo "$(date +%s.%N) - $t0" | bc) s" >&2
cp "$XDG_CACHE_HOME/shotwell/shotwell.log" "$out.shotwell.log" 2>/dev/null
