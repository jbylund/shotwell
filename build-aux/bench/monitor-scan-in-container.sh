#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Runs inside the shotwell-bench image. What does the start-up scan of the library monitor cost, for a library of N
# photos and U files in the library folder that the library does not have (the monitor looks each up among the photos
# of its size and modification time and hashes the ones that could be moved files)?
#
#   monitor-scan-in-container.sh IMPORT_BUILD RUN_BUILD N U NAME
#
# The library is made by IMPORT_BUILD from the first N files of lib60k (then lib60k-b), padded with zero bytes to other
# sizes as real photos have (p8.sh does the same), monitor off. The U files are the first of lib60k-shuf, padded
# the same way, in the library folder. RUN_BUILD is started with the monitor on and auto-import off, so that only the
# scan is measured, and is closed when it has used no CPU for 5 s in a row. Prints one JSON line to stdout.
set -euo pipefail
import_build="$1"; run_build="$2"; n="$3"; u="$4"; name="$5"
import_app="/builds/$import_build/build/src/shotwell"; run_app="/builds/$run_build/build/src/shotwell"
run_dir="/work/$name"; rm -rf "$run_dir"; mkdir -p "$run_dir"
weston_pid=; app_pid=
cleanup() { [ -n "$app_pid" ] && kill "$app_pid" 2>/dev/null || true; [ -n "$weston_pid" ] && kill "$weston_pid" 2>/dev/null || true; [ "${KEEP_RUN:-0}" = 1 ] || rm -rf "$run_dir"; }
trap cleanup EXIT
export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache" \
       XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
data_dir="$run_dir/data"
mkdir -p "$HOME/Pictures" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"; chmod 0700 "$XDG_RUNTIME_DIR"
if [ "${AUTO_IMPORT:-0}" = 1 ]; then
    export GSETTINGS_BACKEND=keyfile
    mkdir -p "$XDG_CONFIG_HOME/glib-2.0/settings"
    printf "[org/gnome/shotwell/preferences/files]\nauto-import=true\n" > "$XDG_CONFIG_HOME/glib-2.0/settings/keyfile"
else
    export GSETTINGS_BACKEND=memory
fi
export GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1 SHOTWELL_BENCHMARK_SETTLE_MS=1000
weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 --width=1920 --height=1080 > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland

pad() { # DIR SEED: zero bytes after the end of each JPEG, so that the files have many sizes
    python3 -I - "$1" "$2" <<'PY'
import os, random, sys
rnd = random.Random(sys.argv[2])
for d, _, names in os.walk(sys.argv[1]):
    for name in sorted(names):
        with open(os.path.join(d, name), "ab") as fh:
            fh.write(b"\0" * rnd.randrange(0, 8192))
PY
}

if [ "$n" -gt 0 ]; then
    stage="$run_dir/stage"; mkdir -p "$stage"
    ( cd /corpus/sets && { find lib60k/photos -type f | sort; find lib60k-b/photos -type f | sort; } > "$run_dir/fill.list" )
    ( cd /corpus/sets && head -n "$n" "$run_dir/fill.list" | xargs -d '\n' cp --parents -t "$stage" )
    pad "$stage" lib
    dbus-run-session -- "$import_app" --datadir="$data_dir" --no-startup-progress --no-runtime-monitoring \
        --benchmark-import="$stage" > "$run_dir/import.json" 2> "$run_dir/import.stderr.log" \
        || { echo "the import that makes the library failed" >&2; tail -5 "$run_dir/import.stderr.log" >&2; exit 3; }
    rm -rf "$stage"
else
    mkdir -p "$data_dir"
fi
if [ "$u" -gt 0 ]; then
    mkdir -p "$HOME/Pictures/unknown"
    ( cd /corpus/sets && find lib60k-shuf/photos -type f | sort > "$run_dir/unknown.list" )
    ( cd /corpus/sets && head -n "$u" "$run_dir/unknown.list" | xargs -d '\n' cp --parents -t "$HOME/Pictures/unknown" )
    pad "$HOME/Pictures/unknown" unknown
fi
sync

ticks() { awk '{print $14 + $15}' "/proc/$1/stat" 2>/dev/null || echo 0; }
dbus-run-session -- "$run_app" --datadir="$data_dir" --no-startup-progress > "$run_dir/run.stdout.log" 2> "$run_dir/run.stderr.log" &
app_pid=$!
pid=
for _ in $(seq 200); do pid=$(pgrep -x shotwell | head -1 || true); [ -n "$pid" ] && break; sleep 0.05; done
[ -n "$pid" ] || { echo "the application did not start" >&2; exit 4; }
t0=$(date +%s.%N); quiet=0; last=$(ticks "$pid"); t=0
while [ $t -lt "${MAX_S:-900}" ]; do
    sleep 1; t=$((t + 1)); now=$(ticks "$pid")
    if [ $((now - last)) -le 2 ]; then quiet=$((quiet + 1)); else quiet=0; fi
    last=$now
    [ $t -ge 8 ] && [ $quiet -ge 5 ] && break
done
cpu=$(ticks "$pid"); rchar=$(awk '/^rchar/ {print $2}' "/proc/$pid/io")
hz=$(getconf CLK_TCK)
kill -TERM "$pid" || true
for _ in $(seq 100); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
kill -KILL "$pid" 2>/dev/null || true
wait "$app_pid" || true; app_pid=
python3 -I - "$run_build" "$n" "$u" "$t" "$quiet" "$cpu" "$hz" "$rchar" <<'PY'
import json, sys
b, n, u, t, quiet, cpu, hz, rchar = sys.argv[1:9]
# the time until it went quiet is the wall time minus the 5 s of waiting that ended the run
print(json.dumps({"build": b, "photos": int(n), "unknown_files": int(u), "seconds_to_quiet": int(t) - int(quiet),
                  "cpu_s": round(int(cpu) / int(hz), 2), "rchar_mb": round(int(rchar) / 1048576, 1)}))
PY
