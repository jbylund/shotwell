# The library monitor: the real app, with monitoring on and auto-import on, opens a library in
# which files were moved, tombstoned, added and copied while it was closed. Run with
#   ITEST_SCENARIOS=scenarios-monitor.sh docs/composite/itest.sh OLD NEW
# for a library made by $old and then opened by $new (legacy rows), and for one that $new made.

other_set="/corpus/sets/${ITEST_OTHER_SET:-s1-n9-Sony_ILCE-7M3_14bit_compressed}/photos"
[ -d "$other_set" ] || { echo "no second set at $other_set" >&2; exit 2; }

at_least_one() { [ "$1" -gt 0 ] && echo yes || echo no; }

# auto-import is off by default, and the memory settings backend cannot be set from outside
export GSETTINGS_BACKEND=keyfile
mkdir -p "$XDG_CONFIG_HOME/glib-2.0/settings"
cat > "$XDG_CONFIG_HOME/glib-2.0/settings/keyfile" <<'KF'
[org/gnome/shotwell/preferences/files]
auto-import=true
KF

# run_app BUILD SECONDS: runs the app with monitoring for SECONDS (the backfill starts after 30 s
# in a build that has one), then stops it
run_app() {
    local build="$1" limit="$2" pid waited=0
    dbus-run-session -- "/builds/$build/build/src/shotwell" --datadir="$data_dir" --no-startup-progress \
        > "$run_dir/app.out" 2> "$run_dir/app.err" &
    pid=$!
    while [ "$waited" -lt "$limit" ]; do
        sleep 1
        waited=$(( waited + 1 ))
        kill -0 "$pid" || break
        if [ -n "${MONITOR_LOG:-}" ] && [ $(( waited % 5 )) -eq 0 ]; then
            echo "  t=$waited s: $(sql 'SELECT COUNT(*) FROM PhotoTable') photos, $(sql 'SELECT COUNT(*) FROM TombstoneTable') tombstones"
        fi
    done
    echo "  (app ran $waited s)"
    pkill -TERM -f "/builds/$build/build/src/shotwell" || true
    for _ in $(seq 20); do
        pgrep -f "/builds/$build/build/src/shotwell" > /dev/null || break
        sleep 0.5
    done
    pkill -KILL -f "/builds/$build/build/src/shotwell" || true
    wait "$pid" || true
}

# listing: the photos and tombstones of the library, by path below Pictures (ids differ)
listing() {
    sql_rows "SELECT 'photo ' || substr(filename, instr(filename, 'Pictures')) FROM PhotoTable ORDER BY 1"
    sql_rows "SELECT 'tombstone ' || substr(filepath, instr(filepath, 'Pictures')) FROM TombstoneTable ORDER BY 1"
}

dump_olympus() {
    echo "  Olympus rows ($1): id, path, editable_id, developer; backing rows: id, path"
    sql_rows "SELECT id, substr(filename, instr(filename, 'Pictures')), editable_id, developer FROM PhotoTable WHERE filename LIKE '%Olympus%'"
    sql_rows "SELECT id, substr(filepath, instr(filepath, 'Pictures')) FROM BackingPhotoTable WHERE filepath LIKE '%Olympus%'"
}

# monitor_case NAME IMPORT_BUILD MONITOR_BUILD LEGACY(yes|no)
monitor_case() {
    local name="$1" builder="$2" monitor_build="$3" legacy="$4"
    echo "== monitor: library $name (made by $builder, monitored by $monitor_build)"
    data_dir="$run_dir/$name"
    # every library has its own library directory, or the monitor of one finds the files of another
    rm -rf "$HOME/Pictures"
    import "$builder" "$photos"
    local n0; n0="$(sql 'SELECT COUNT(*) FROM PhotoTable')"
    check "photos were imported" yes "$(at_least_one "$n0")"

    [ -z "${MONITOR_DUMP:-}" ] || dump_olympus "before"
    # by name: the ids depend on the order of the import
    pick() { sql "SELECT id FROM PhotoTable WHERE filename LIKE '%/$1'"; }
    local ida idt idb
    ida="$(pick c00010_Apple_iPhone_12_Pro.DNG)"; idt="$(pick c00003_Canon_EOS_100D.CR2)"; idb="$(pick c00004_Canon_EOS_200D.CR2)"
    local fa ft fb
    fa="$(sql "SELECT filename FROM PhotoTable WHERE id=$ida")"
    ft="$(sql "SELECT filename FROM PhotoTable WHERE id=$idt")"
    fb="$(sql "SELECT filename FROM PhotoTable WHERE id=$idb")"
    local root="$HOME/Pictures"
    mkdir -p "$root/moved" "$root/dropped" "$root/dup"

    # while the app is closed: A moves; T is tombstoned and moves; a new file appears; a copy of B appears
    mv "$fa" "$root/moved/$(basename "$fa")"
    if [ "$legacy" == yes ]; then
        sqlw "INSERT INTO TombstoneTable (filepath, filesize, md5, time_created, reason) SELECT filename, filesize, md5, 0, 0 FROM PhotoTable WHERE id=$idt"
    else
        sqlw "INSERT INTO TombstoneTable (filepath, filesize, xxh3, time_created, reason) SELECT filename, filesize, xxh3, 0, 0 FROM PhotoTable WHERE id=$idt"
    fi
    sqlw "DELETE FROM PhotoTable WHERE id=$idt"
    mv "$ft" "$root/moved/$(basename "$ft")"
    local newfile; newfile="$(ls "$other_set" | head -1)"
    cp "$other_set/$newfile" "$root/dropped/$newfile"
    cp "$fb" "$root/dup/copy-of-$(basename "$fb")"

    run_app "$monitor_build" "${MONITOR_SECONDS:-60}"

    [ -z "${MONITOR_DUMP:-}" ] || dump_olympus "after"
    listing > "$run_dir/listing-$name"
    echo "  the library afterwards:"; cat "$run_dir/listing-$name"
    if [ "$legacy" == no ] && [ -n "${MONITOR_LOG:-}" ]; then
        echo "  rows without an XXH3:"; sql_rows "SELECT id, substr(filename, instr(filename, 'Pictures')), md5 IS NOT NULL FROM PhotoTable WHERE xxh3 IS NULL"
    fi
    if [ "$monitor_build" == "$new" ]; then
        check "the file that appeared has an XXH3 and no MD5" 1 "$(sql "SELECT COUNT(*) FROM PhotoTable WHERE filename LIKE '%/dropped/%' AND filename NOT LIKE '%embedded%' AND xxh3 IS NOT NULL AND md5 IS NULL")"
    fi
    check "the database is intact" ok "$(sql 'PRAGMA integrity_check')"
}

# the same steps with the build before the schema change as the monitor: what the app does anyway
for c in ${MONITOR_CASES:-control legacy new}; do
    case "$c" in
        control) monitor_case mlib_control "$old" "$old" yes ;;
        legacy) monitor_case mlib_legacy "$old" "$new" yes ;;
        new) monitor_case mlib_new "$new" "$new" no ;;
    esac
    if [ -n "${MONITOR_LOG:-}" ]; then
        echo "  log of the monitor run:"
        echo "  (app.err: $(wc -l < "$run_dir/app.err") lines; log: $(wc -l < "$XDG_CACHE_HOME/shotwell/shotwell.log"))"
        grep -v "glycin\|Exif tag\|^ " "$XDG_CACHE_HOME/shotwell/shotwell.log" | cut -c1-230 | head -${MONITOR_LOG}
    fi
done

# names differ by the _1 suffix of a second import and by the order of the new rows; the paths
# below Pictures must match what the old build made of the same steps
normalize() { sed -E 's/_[0-9]+(\.|_)/\1/' "$1" | sort; }
[ -z "${MONITOR_CASES:-}" ] || exit 0
check "legacy library: the same photos and tombstones as the old build's" \
    "$(normalize "$run_dir/listing-mlib_control")" "$(normalize "$run_dir/listing-mlib_legacy")"
check "new library: the same photos and tombstones as the old build's" \
    "$(normalize "$run_dir/listing-mlib_control")" "$(normalize "$run_dir/listing-mlib_new")"
