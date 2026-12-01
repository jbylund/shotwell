#!/bin/bash
# SPDX-FileCopyrightText: 2026 Shotwell contributors
# SPDX-License-Identifier: LGPL-2.1-or-later
#
# Runs inside the shotwell-bench image (called by monitor-scenarios.sh). One scenario of the library monitor:
#
#   monitor-scenario-in-container.sh IMPORT_BUILD RUN_BUILD SET SCENARIO RUN_NAME
#
# 1. a library is made by an import of SET with IMPORT_BUILD (monitor off), the same for both builds that are compared
# 2. for each launch of the scenario: the changes of monitor-scenario.py are made to the library folder, then
#    RUN_BUILD is started with the library monitor on (it scans the folder, reimports, auto-imports) and is closed
#    when it has done nothing for a while
# 3. the run is kept in /work/RUN_NAME (library folder, data directory, thumbnails): equiv.py compares two of them
set -euo pipefail

import_build="$1"; run_build="$2"; set_name="$3"; scenario="$4"; name="$5"
corpus="/corpus/sets/$set_name/photos"
import_app="/builds/$import_build/build/src/shotwell"
run_app="/builds/$run_build/build/src/shotwell"
[ -x "$import_app" ] || { echo "no build at $import_app" >&2; exit 2; }
[ -x "$run_app" ] || { echo "no build at $run_app" >&2; exit 2; }
[ -d "$corpus" ] || { echo "no corpus at $corpus" >&2; exit 2; }

run_dir="/work/$name"
rm -rf "$run_dir"; mkdir -p "$run_dir"
weston_pid=; app_pid=
cleanup() {
    [ -n "$app_pid" ] && kill "$app_pid" 2>/dev/null || true
    [ -n "$weston_pid" ] && kill "$weston_pid" 2>/dev/null || true
}
trap cleanup EXIT

export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache" \
       XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
data_dir="$run_dir/data"
# the library folder must exist when the application starts
mkdir -p "$HOME/Pictures" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"
# AUTO_IMPORT=1 (the default of the scenarios): the monitor imports the files that it finds that the library does not have,
# which the application does only if the user has turned it on
if [ "${AUTO_IMPORT:-1}" = 1 ]; then
    export GSETTINGS_BACKEND=keyfile
    mkdir -p "$XDG_CONFIG_HOME/glib-2.0/settings"
    printf "[org/gnome/shotwell/preferences/files]\nauto-import=true\n" > "$XDG_CONFIG_HOME/glib-2.0/settings/keyfile"
else
    export GSETTINGS_BACKEND=memory
fi
export GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
export SHOTWELL_BENCHMARK_SETTLE_MS=1000

weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 \
    --width=1920 --height=1080 > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland

# the first N_FILES files of the set make the library (the same for every run), the three after them are the files
# that arrive while the monitor is running
photos="$run_dir/stage"; extra="$run_dir/arrivals-source"
mkdir -p "$photos" "$extra"
n_files="${N_FILES:-60}"
( cd "$corpus" && find . -type f | sort | head -n "$n_files" | xargs -d '\n' cp -p --parents -t "$photos" )
( cd "$corpus" && find . -type f | sort | sed -n "$((n_files + 1)),$((n_files + 3))p" | xargs -d '\n' cp -p --parents -t "$extra" )

# 1. the library
dbus-run-session -- "$import_app" --datadir="$data_dir" --no-startup-progress --no-runtime-monitoring \
    --benchmark-import="$photos" > "$run_dir/import.json" 2> "$run_dir/import.stderr.log" \
    || echo "the import that makes the library reported failures (files that cannot be imported are left out): $(grep -c . "$run_dir/import.stderr.log") lines in import.stderr.log" >&2
sync

# the CPU time of a process and its threads, in clock ticks
cpu_ticks() { awk '{print $14 + $15}' "/proc/$1/stat" 2>/dev/null || echo 0; }

# 2. the launches
launches=$(python3 -I /bench/monitor-scenario.py launches "$scenario")
for launch in $(seq 0 $((launches - 1))); do
    python3 -I /bench/monitor-scenario.py apply "$scenario" "$launch" "$HOME/Pictures" "$extra"
    sync
    mkdir -p "$XDG_CACHE_HOME/shotwell"; : > "$XDG_CACHE_HOME/shotwell/shotwell.log"
    dbus-run-session -- "$run_app" --datadir="$data_dir" --no-startup-progress \
        > "$run_dir/launch$launch.stdout.log" 2> "$run_dir/launch$launch.stderr.log" &
    app_pid=$!
    # the application is a child of dbus-run-session: look for the shotwell process itself
    pid=
    for _ in $(seq 200); do pid=$(pgrep -x shotwell | head -1 || true); [ -n "$pid" ] && break; sleep 0.05; done
    [ -n "$pid" ] || { echo "the application did not start" >&2; tail -5 "$run_dir/launch$launch.stderr.log" >&2; exit 4; }
    # done when it has used no CPU for QUIET_S seconds in a row, but not before MIN_S seconds, and at the latest at MAX_S
    quiet=0; last=$(cpu_ticks "$pid"); t=0
    while [ $t -lt "${MAX_S:-180}" ]; do
        sleep 1; t=$((t + 1))
        now=$(cpu_ticks "$pid")
        if [ $((now - last)) -le 2 ]; then quiet=$((quiet + 1)); else quiet=0; fi
        last=$now
        [ $t -ge "${MIN_S:-8}" ] && [ $quiet -ge "${QUIET_S:-5}" ] && break
    done
    echo "launch $launch: quiet after $t s" >&2
    # the bytes the application has read since it started, which is what a scan and a reimport cost the disk
    awk '/^rchar/ {printf "launch '"$launch"': rchar %.1f MB\n", $2 / 1048576}' "/proc/$pid/io" >&2 || true
    # CPU of the main thread (the thread whose id is the process id) and of the whole process, in seconds
    awk -v hz="$(getconf CLK_TCK)" '{printf "launch '"$launch"': main thread cpu %.2f s\n", ($14 + $15) / hz}' "/proc/$pid/task/$pid/stat" >&2 || true
    awk -v hz="$(getconf CLK_TCK)" '{printf "launch '"$launch"': process cpu %.2f s\n", ($14 + $15) / hz}' "/proc/$pid/stat" >&2 || true
    kill -TERM "$pid" || true
    for _ in $(seq 100); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$pid" 2>/dev/null; then echo "launch $launch: did not close on TERM, killed" >&2; kill -KILL "$pid"; fi
    wait "$app_pid" || true; app_pid=
    cp "$XDG_CACHE_HOME/shotwell/shotwell.log" "$run_dir/launch$launch.shotwell.log" || true
done
echo "kept $run_dir" >&2
