#!/bin/bash
# Scrolls a build's library page through steps and, at each, prints the layout report and saves a
# screenshot, for a build with the hook of joe/layout-virtual (SHOTWELL_BENCH_SCROLL). Runs inside the
# shotwell-bench image like tags-search-run.sh:
#
#   docker run --rm [-e SHOTWELL_BENCH_NOVIRTUAL=1] -v shotwell-bench-builds:/builds -v shotwell-bench-work:/work \
#     -v "$PWD/docs/import-measurements:/scenario:ro" -v "$OUT:/out" shotwell-bench:p8 \
#     bash /scenario/layout-scroll-run.sh BUILD SNAPSHOT 'step|step|...' [DELAY_MS]
#
# A step is a fraction of the scroll range (0.5) or pixels from where the page is (+300, -300).
# Screenshots go to /out/shots-SNAPSHOT-BUILD<TAG_SUFFIX>/NN.png.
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

tag="layout-scroll-$name-$build${TAG_SUFFIX:-}"
shots="$out/shots-$name-$build${TAG_SUFFIX:-}"; mkdir -p "$shots"
if [ -n "${OPS:-}" ]; then export SHOTWELL_BENCH_OPS=1; elif [ -n "${NAV:-}" ]; then export SHOTWELL_BENCH_NAV=1; else export SHOTWELL_BENCH_SCROLL="$texts"; fi   # NAV=1: the interaction checks instead of the steps
export SHOTWELL_BENCH_SEARCH_DELAY_MS="$delay" SHOTWELL_BENCH_SHOTS="$shots"
timeout "${TIMEOUT:-600}" dbus-run-session -- "$shotwell" --datadir="$data_dir" --no-startup-progress \
    --no-runtime-monitoring > "$out/$tag.json" 2> "$out/$tag.log" || echo "exit status $?" >&2
grep -a "BENCH_OP\|BENCH_NAV\|BENCH_SCROLL\|BENCH_SHOT\|BENCH_REFLOW" "$out/$tag.log" || { echo "no BENCH_SCROLL lines; see $out/$tag.log" >&2; exit 1; }
