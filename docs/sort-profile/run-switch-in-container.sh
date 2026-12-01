#!/bin/bash
# Inside the shotwell-bench:perf image (called by run-switch.sh).
set -euo pipefail
shotwell="/builds/$BUILD/build/src/shotwell"
[ -x "$shotwell" ] || { echo "no build at $shotwell" >&2; exit 2; }
src="/work/$LIB"
[ -d "$src/data/data" ] || { echo "no library at $src" >&2; exit 2; }
# One working copy per source library, reused by every run (the benchmark does not change the photos;
# it may touch photo.db and the cache). The source library stays pristine.
work="/work/sw-work.$LIB"
if [ "${ORIG:-0}" = 1 ]; then
    # run on the library where it was imported, so its file paths match the DB (no rediscovery)
    work="$src"
    [ -e "$src/data/data/photo.db.pristine" ] || cp "$src/data/data/photo.db" "$src/data/data/photo.db.pristine"
elif [ ! -d "$work" ]; then
    cp -a "$src" "$work"
fi

export HOME="$work/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_CACHE_HOME="$HOME/.cache" XDG_DATA_HOME="$HOME/.local/share"
export XDG_RUNTIME_DIR="$work/runtime"
mkdir -p "$XDG_RUNTIME_DIR" "$XDG_CACHE_HOME"
chmod 0700 "$XDG_RUNTIME_DIR"
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1 GDK_BACKEND=x11
export SHOTWELL_BENCH_PAGESWITCH="$ROUNDS" SHOTWELL_BENCH_PAGESWITCH_SETTLE_MS="$SETTLE_MS"

# Page cache is warm for the db and thumbnails after the copy, as it is for a user who has used the library.
cmd=(xvfb-run -a -s "-screen 0 2880x1800x24" dbus-run-session -- "$shotwell"
     --datadir="$work/data" --no-runtime-monitoring --no-startup-progress)
out="/results/$PREFIX"
if [ "$MODE" = perf ]; then
    perf record -F "$PERF_HZ" -e cpu-clock -g --call-graph fp -o "$out.perf.data" -- "${cmd[@]}" \
        > "$out.stdout.log" 2> "$out.stderr.log" || true
else
    "${cmd[@]}" > "$out.stdout.log" 2> "$out.stderr.log" || true
fi
grep -h "BENCH-SWITCH" "$out.stderr.log" "$out.stdout.log" | sed 's/^[^B]*BENCH/BENCH/' | tee "$out.switch.txt"
