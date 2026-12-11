# Scenarios for what scenarios.sh leaves out: videos, tombstones, files that are missing or
# changed, trashed photos, and a backfill that is killed half way. Run with
#   ITEST_SCENARIOS=scenarios-extra.sh docs/composite/itest.sh OLD NEW
# Functions come from itest-inner.sh. $old is a build before the schema change, $new the build
# under test, $photos the photo set.

vids="/corpus/sets/synth-video/photos"
n99="/corpus/sets/s1-n99/photos"
[ -d "$vids" ] || { echo "no video set at $vids (see scenarios-extra.sh)" >&2; exit 2; }
[ -d "$n99" ] || { echo "no set at $n99" >&2; exit 2; }

at_least_one() { [ "$1" -gt 0 ] && echo yes || echo no; }

echo "== videos"
data_dir="$run_dir/vlib"
echo "-- old build imports 6 video files, one of which is a copy of another (and photos, since a"
echo "-- library without photos shows the welcome dialog, which waits for the user)"
import "$old" "$photos"
import "$old" "$vids"
check "the copy is a duplicate" 5 "$(sql 'SELECT COUNT(*) FROM VideoTable')"

echo "-- new build opens the library"
import "$new" "$vids"
check "schema version" 25 "$(sql 'SELECT schema_version FROM VersionTable')"
check "VideoTable.xxh3" 1 "$(has_column VideoTable xxh3)"
check "legacy videos are found by their MD5 (nothing added)" 5 "$(sql 'SELECT COUNT(*) FROM VideoTable')"
check "legacy videos have no XXH3" 5 "$(sql 'SELECT COUNT(*) FROM VideoTable WHERE xxh3 IS NULL')"

echo "-- new build imports new videos, and a copy of a legacy one"
newvids="$run_dir/newvids"
mkdir -p "$newvids"
for name in f g; do
    { printf '\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom'; head -c 90000 /dev/urandom; } > "$newvids/$name.mp4"
done
cp "$vids/b.mp4" "$newvids/b-again.mp4"
import "$new" "$newvids"
check "two videos were added, the copy of a legacy video was not" 7 "$(sql 'SELECT COUNT(*) FROM VideoTable')"
check "the new videos have an XXH3 and no MD5" 2 "$(sql "SELECT COUNT(*) FROM VideoTable WHERE xxh3 IS NOT NULL AND COALESCE(md5, '') = ''")"
check "the new XXH3 are 32 hex characters" 2 "$(sql "SELECT COUNT(*) FROM VideoTable WHERE length(xxh3) = 32 AND xxh3 NOT GLOB '*[^0-9a-f]*'")"

echo "-- a library that only the new build made"
data_dir="$run_dir/vlib2"
import "$new" "$photos"
import "$new" "$vids"
import "$new" "$newvids"
check "same 7 videos" 7 "$(sql 'SELECT COUNT(*) FROM VideoTable')"
check "every video has an XXH3" 7 "$(sql 'SELECT COUNT(*) FROM VideoTable WHERE xxh3 IS NOT NULL')"
import "$new" "$vids"
check "no legacy size, so no MD5 is made" 0 "$(legacy_sizes)"

echo "-- the backfill converts the legacy videos"
data_dir="$run_dir/vlib"
convert "$new"
check "no video is left without an XXH3" 0 "$(sql 'SELECT COUNT(*) FROM VideoTable WHERE xxh3 IS NULL')"
check "the videos have the XXH3 that a new build makes of them" \
    "$(hash_list "$run_dir/vlib2" xxh3 VideoTable)" "$(hash_list "$run_dir/vlib" xxh3 VideoTable)"
import "$new" "$vids"
check "no legacy size any more" 0 "$(legacy_sizes)"
check "nothing was added" 7 "$(sql 'SELECT COUNT(*) FROM VideoTable')"

echo "== tombstones, missing and changed files, the trash can"
# A tombstone only matters to the library monitor (see scenarios-monitor.sh), and the app drops
# one whose file is gone, so only a tombstone with its file is made here.
data_dir="$run_dir/tlib"
import "$old" "$photos"
n_t="$(sql 'SELECT COUNT(*) FROM PhotoTable')"
check "photos were imported" yes "$(at_least_one "$n_t")"
pick() { sql "SELECT id FROM PhotoTable ORDER BY id LIMIT 1 OFFSET $1"; }
id1="$(pick 0)"; id3="$(pick 2)"; id4="$(pick 3)"; id5="$(pick 4)"; id6="$(pick 5)"
file_of() { sql "SELECT filename FROM PhotoTable WHERE id=$1"; }
f3="$(file_of "$id3")"; f4="$(file_of "$id4")"; f6="$(file_of "$id6")"

echo "-- by hand: a tombstone that keeps its file, a missing file, a changed file, a photo in the trash can, an offline photo"
sqlw "INSERT INTO TombstoneTable (filepath, filesize, md5, time_created, reason) SELECT filename, filesize, md5, 0, 0 FROM PhotoTable WHERE id=$id1"
sqlw "DELETE FROM PhotoTable WHERE id=$id1"
mkdir -p "$run_dir/away"
mv "$f3" "$run_dir/away/3"                       # missing, not marked
printf 'x' >> "$f4"                              # changed: the size is not the row's any more
sqlw "UPDATE PhotoTable SET flags = flags | 4 WHERE id=$id5"               # in the trash can
sqlw "UPDATE PhotoTable SET flags = flags | 8 WHERE id=$id6"               # offline
mv "$f6" "$run_dir/away/6"

echo "-- new build: the backfill converts what it can, ends, and leaves the rest"
convert "$new"
check "schema version" 25 "$(sql 'SELECT schema_version FROM VersionTable')"
check "the convert run ended" 1 "$(grep -c 'photos, videos and tombstones in' "$XDG_CACHE_HOME/shotwell/shotwell.log" || true)"
check "missing, changed and offline photos are left" 3 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL')"
check "the others, the one in the trash can too, are converted" "$(( n_t - 1 - 3 ))" "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NOT NULL')"
check "the trashed photo has an XXH3" 1 "$(sql "SELECT COUNT(*) FROM PhotoTable WHERE id=$id5 AND xxh3 IS NOT NULL")"
check "the changed photo kept its MD5 and has no XXH3" 1 "$(sql "SELECT COUNT(*) FROM PhotoTable WHERE id=$id4 AND xxh3 IS NULL AND md5 IS NOT NULL")"
check "the tombstone whose file exists has an XXH3" 1 "$(sql 'SELECT COUNT(*) FROM TombstoneTable WHERE xxh3 IS NOT NULL')"
check "the rows that are left keep their sizes in the legacy set" yes "$(at_least_one "$(legacy_sizes)")"

echo "-- the missing file comes back: the next run converts it"
mv "$run_dir/away/3" "$f3"
convert "$new"
check "it is converted" 1 "$(sql "SELECT COUNT(*) FROM PhotoTable WHERE id=$id3 AND xxh3 IS NOT NULL")"
check "the changed and the offline photo are still left" 2 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL')"

echo "== a backfill that is killed half way"
data_dir="$run_dir/ilib"
import "$old" "$n99"
n_i="$(sql 'SELECT COUNT(*) FROM PhotoTable')"
check "photos were imported" yes "$(at_least_one "$n_i")"
echo "  (killing --convert-hashes as soon as the first rows have an XXH3)"
dbus-run-session -- "/builds/$new/build/src/shotwell" --datadir="$data_dir" \
    --no-runtime-monitoring --no-startup-progress --convert-hashes \
    > "$run_dir/convert.out" 2> "$run_dir/convert.err" &
convert_pid=$!
for _ in $(seq 600); do
    [ "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NOT NULL')" -gt 0 ] && break
    sleep 0.02
done
pkill -9 -f "/builds/$new/build/src/shotwell"
wait "$convert_pid" || true
n_part="$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NOT NULL')"
echo "  ($n_part of $n_i photos had an XXH3 when it was killed)"
check "it stopped half way" yes "$([ "$n_part" -gt 0 ] && [ "$n_part" -lt "$n_i" ] && echo yes || echo no)"
check "the database is intact" ok "$(sql 'PRAGMA integrity_check')"
check "a row never has a thumbnail XXH3 without an XXH3" 0 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL AND thumbnail_xxh3 IS NOT NULL')"
check "the MD5 of every row is still there" "$n_i" "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE md5 IS NOT NULL')"
convert "$new"
check "the next run converts the rest" 0 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL')"
data_dir="$run_dir/ilib2"
import "$new" "$n99"
check "the result is what a new build makes of the same files (XXH3)" \
    "$(hash_list "$run_dir/ilib2" xxh3)" "$(hash_list "$run_dir/ilib" xxh3)"
check "and the thumbnail XXH3" \
    "$(hash_list "$run_dir/ilib2" thumbnail_xxh3)" "$(hash_list "$run_dir/ilib" thumbnail_xxh3)"
