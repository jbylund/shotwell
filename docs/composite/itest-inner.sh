#!/bin/bash
# Runs inside the container; see itest.sh.
set -euo pipefail

old="$1"; new="$2"; set_name="$3"
photos="/corpus/sets/$set_name/photos"
[ -d "$photos" ] || { echo "no corpus at $photos" >&2; exit 2; }

run_dir="$(mktemp -d /work/itest.XXXXXX)"
weston_pid=""
cleanup() {
    [ -n "$weston_pid" ] && kill "$weston_pid"
    rm -rf "$run_dir"
}
trap cleanup EXIT

export HOME="$run_dir/home" XDG_CONFIG_HOME="$run_dir/home/.config" XDG_CACHE_HOME="$run_dir/home/.cache"
export XDG_DATA_HOME="$run_dir/home/.local/share" XDG_RUNTIME_DIR="$run_dir/runtime"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"
export G_MESSAGES_DEBUG=all GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
data_dir="$run_dir/data"

weston --backend=headless --renderer=pixman --socket=wayland-itest --idle-time=0 \
    --width=1920 --height=1080 > "$run_dir/weston.log" 2>&1 &
weston_pid=$!
for _ in $(seq 100); do
    [ -S "$XDG_RUNTIME_DIR/wayland-itest" ] && break
    sleep 0.1
done
[ -S "$XDG_RUNTIME_DIR/wayland-itest" ] || { cat "$run_dir/weston.log" >&2; echo "weston did not start" >&2; exit 3; }
export WAYLAND_DISPLAY=wayland-itest GDK_BACKEND=wayland

failures=0
check() {  # check DESCRIPTION EXPECTED ACTUAL
    if [ "$2" == "$3" ]; then
        echo "  ok   $1 ($3)"
    else
        echo "  FAIL $1: expected $2, got $3"
        failures=$((failures + 1))
    fi
}

# import BUILD DIR: imports DIR with copy-to-library into the data directory
import() {
    local build="$1" dir="$2" status=0
    SHOTWELL_BENCHMARK_SETTLE_MS=500 dbus-run-session -- "/builds/$build/build/src/shotwell" \
        --datadir="$data_dir" --no-runtime-monitoring --no-startup-progress \
        --benchmark-import="$dir" > "$run_dir/import.json" 2> "$run_dir/import.err" || status=$?
    echo "  ($build exit $status)"
    if [ "$status" -ne 0 ] && [ -z "${ITEST_QUIET:-}" ]; then tail -5 "$run_dir/import.err"; fi
}

# convert BUILD: gives the rows of the library their XXH3 (--convert-hashes) and quits
convert() {
    local build="$1" status=0
    timeout "${CONVERT_TIMEOUT:-120}" dbus-run-session -- "/builds/$build/build/src/shotwell" --datadir="$data_dir" \
        --no-runtime-monitoring --no-startup-progress --convert-hashes \
        > "$run_dir/convert.out" 2> "$run_dir/convert.err" || status=$?
    echo "  ($build --convert-hashes exit $status)"
}

# hash_list LIBRARY_DIR COLUMN [TABLE]: the sorted values of a column of a library, as one string
hash_list() {
    python3 -I - "$1/data/photo.db" "$2" "${3:-PhotoTable}" <<'PY'
import sqlite3, sys
con = sqlite3.connect('file:%s?mode=ro' % sys.argv[1], uri=True)
print(','.join(sorted(str(r[0]) for r in con.execute('SELECT %s FROM %s' % (sys.argv[2], sys.argv[3])))))
PY
}

# the number of file sizes that LegacyHashes found on the last start ("-1" if it did not say)
legacy_sizes() {
    local line
    line="$(grep -h 'file sizes have photos, videos or tombstones that have no XXH3' "$XDG_CACHE_HOME/shotwell/shotwell.log" | tail -1)"
    if [ -z "$line" ]; then echo -1; else echo "$line" | sed -E 's/.*[^0-9]([0-9]+) file sizes have.*/\1/'; fi
}

# sql "QUERY": the first column of the first row, as text
sql() {
    python3 -I - "$data_dir/data/photo.db" "$1" <<'PY'
import sqlite3, sys
con = sqlite3.connect('file:%s?mode=ro' % sys.argv[1], uri=True)
row = con.execute(sys.argv[2]).fetchone()
print('' if row is None else row[0])
PY
}

# sql_rows "QUERY": all rows, tab separated, for diagnosing a failed check
sql_rows() {
    python3 -I - "$data_dir/data/photo.db" "$1" <<'PY'
import sqlite3, sys
con = sqlite3.connect('file:%s?mode=ro' % sys.argv[1], uri=True)
for row in con.execute(sys.argv[2]):
    print('    ' + '\t'.join(str(c) for c in row))
PY
}

# sqlw "STATEMENT": runs a statement that changes the library (the app must not be running)
sqlw() {
    python3 -I - "$data_dir/data/photo.db" "$1" <<'PY'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute(sys.argv[2])
con.commit()
PY
}

show_files() { find "$run_dir" -maxdepth 5 -not -path '*/runtime/*' -not -path '*/photos/*' | head -40; }

has_column() { sql "SELECT COUNT(*) FROM pragma_table_info('$1') WHERE name='$2'"; }

source "/itest/${ITEST_SCENARIOS:-scenarios.sh}"

echo "== $failures failure(s)"
[ "$failures" -eq 0 ]
