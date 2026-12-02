#!/bin/bash
# Inside shotwell-bench:perf. Like build-aux/bench/run-in-container.sh, minus the lower bounds,
# and with an optional perf record around the whole process tree (glycin's loader processes are
# children of shotwell, so they are followed).
set -euo pipefail
mode="$1"; build="$2"; out="$3"
shotwell="/builds/$build/build/src/shotwell"
photos=/card/DCIM/100REAL
run_dir="$(mktemp -d /work/prof.XXXXXX)"
trap 'kill ${weston_pid:-0} 2>/dev/null || true; rm -rf "$run_dir"' EXIT
export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache" \
       XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"; chmod 0700 "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 --width=1920 --height=1080 \
    > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland
if [ "${WARM:-0}" = 1 ]; then
    # warm page cache: read every file once so the import does not wait for the disk
    find "$photos" -type f -print0 | xargs -0 cat > /dev/null
else
    python3 -I /bench/evict.py "$photos"
fi
echo "load before: $(cat /proc/loadavg)" >&2
cmd=(dbus-run-session -- "$shotwell" --datadir="$run_dir/data" --no-runtime-monitoring --no-startup-progress \
     --benchmark-import="$photos")
t0=$(date +%s.%N)
set +e
if [ "$mode" = perf ]; then
    perf record -e cpu-clock -F "${PERF_HZ:-999}" -g -o "$out.perf.data" -- "${cmd[@]}" > "$out.shotwell.json" 2> "$out.stderr.log"
else
    "${cmd[@]}" > "$out.shotwell.json" 2> "$out.stderr.log"
fi
status=$?
set -e
echo "exit $status after $(python3 -c "import sys,time;print('%.2f'%(time.time()-float(sys.argv[1])))" "$t0") s" >&2
cp "$XDG_CACHE_HOME/shotwell/shotwell.log" "$out.shotwell.log" 2>/dev/null || true
if [ "$mode" = perf ]; then
    perf script -i "$out.perf.data" -F comm,pid,tid,time,ip,sym,dso --no-inline 2>/dev/null | gzip > "$out.script.gz"
fi
