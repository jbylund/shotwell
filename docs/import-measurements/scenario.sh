#!/bin/bash
# Runs inside the shotwell-bench image. One import with the library monitor ON and FILLERS empty
# files already in the library folder (so the monitor's map is big, as in a large library).
#   scenario.sh BUILD FILLERS OUT_PREFIX
set -euo pipefail
build="$1"; fillers="$2"; out="$3"
shotwell="/builds/$build/build/src/shotwell"
photos=/photos

run_dir="$(mktemp -d /work/scn.XXXXXX)"
weston_pid=
cleanup() { [ -n "$weston_pid" ] && kill "$weston_pid" 2>/dev/null || true; rm -rf "$run_dir"; }
trap cleanup EXIT

export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache" \
       XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1

# empty filler files, 100 per directory, in the default library folder
if [ "$fillers" -gt 0 ]; then
    python3 -I - "$HOME/Pictures/filler" "$fillers" <<'EOF'
import os, sys
root, n = sys.argv[1], int(sys.argv[2])
for i in range(n):
    d = os.path.join(root, "%05d" % (i // 100))
    if i % 100 == 0:
        os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "f%07d.dat" % i), "w").close()
EOF
fi
echo "fillers: $(find "$HOME/Pictures" -type f 2>/dev/null | wc -l) files in library folder; cpus $(nproc)" >&2

# an import of files that are in the library folder already (no copy): the sample is copied there first,
# outside the timed part, and evicted from the page cache
if [ "${INPLACE:-0}" = 1 ]; then
    mkdir -p "$HOME/Pictures/src"
    cp -r /photos/. "$HOME/Pictures/src/"
    sync
    python3 -I /bench/evict.py "$HOME/Pictures/src"
    photos="$HOME/Pictures/src"
fi
if [ "${TIMELINE:-0}" = 1 ]; then python3 -I /scenario/timeline.py "$out.timeline.txt" & tl=$!; fi
weston --backend=headless --renderer=pixman --socket=wayland-bench --idle-time=0 \
    --width=1920 --height=1080 > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do [ -S "$XDG_RUNTIME_DIR/wayland-bench" ] && break; sleep 0.1; done
export WAYLAND_DISPLAY=wayland-bench GDK_BACKEND=wayland

if [ "${EVICT:-0}" = 1 ]; then
    python3 -I /bench/evict.py /photos
    echo "cached bytes of the source after evict: $(find /photos -type f -print0 | xargs -0 fincore -nb -o RES 2>/dev/null | awk '{s+=$1} END{print s+0}')" >&2
fi
python3 -I /scenario/sampler.py 3 6 > "$out.sample.txt" 2>&1 &
t0=$(date +%s.%N)
set +e
if [ "${PERF:-0}" = 1 ]; then
    runner=(perf record -F 499 -g -o "$run_dir/perf.data" --)
elif [ "${PERF:-0}" = 3 ]; then
    # the whole process tree with DWARF call stacks (libraries without frame pointers; a big file)
    runner=(perf record -F 299 --call-graph dwarf,16384 -o "$run_dir/perf.data" --)
else
    runner=()
fi
if [ "${PERF:-0}" = 2 ]; then
    dbus-run-session -- "$shotwell" --datadir="$run_dir/data" --no-startup-progress \
        --benchmark-import="$photos" > "$out.json" 2> "$out.stderr.log" &
    app=$!
    pid=
    for _ in $(seq 200); do pid=$(pgrep -x shotwell | head -1); [ -n "$pid" ] && break; sleep 0.02; done
    perf record -F 499 --call-graph dwarf,16384 -t "$pid" -o "$run_dir/perf.data" > /dev/null 2>&1 &
    rec=$!
    wait $app; status=$?
    wait $rec || true
else
dbus-run-session -- "${runner[@]}" "$shotwell" --datadir="$run_dir/data" --no-startup-progress \
    --benchmark-import="$photos" > "$out.json" 2> "$out.stderr.log"
status=$?
fi
set -e
t1=$(date +%s.%N)
[ -n "${tl:-}" ] && { sleep 0.6; kill $tl 2>/dev/null; }
echo "exit $status, wall $(python3 -c "print(round($t1-$t0,1))") s" >&2
cp "$XDG_CACHE_HOME/shotwell/shotwell.log" "$out.shotwell.log" 2>/dev/null || true
if [ "${KEEP_THUMBS:-0}" = 1 ]; then
    mkdir -p "$out.keep"
    cp -r "$(find "$run_dir" -type d -name thumbs | head -1)" "$out.keep/thumbs" || true
    cp "$run_dir/data/data/photo.db" "$out.keep/photo.db" || true
fi
if [ "${PERF:-0}" != 0 ]; then
    cp "$run_dir/perf.data" "$out.perf.data" || true
    R="perf report -i $run_dir/perf.data --no-children --stdio -g none"
    { $R --sort pid,dso 2>/dev/null | grep -E '^ +[0-9]' | head -30; } > "$out.perf-pid-dso.txt" || true
    { $R --sort dso 2>/dev/null | grep -E '^ +[0-9]' | head -30; } > "$out.perf-dso.txt" || true
    { $R --sort pid,sym 2>/dev/null | grep -E '^ +[0-9]' | head -80; } > "$out.perf-pid-sym.txt" || true
fi
