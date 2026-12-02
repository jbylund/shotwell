# Scenarios, run in order against one data directory. Functions come from itest-inner.sh.
# $old is a build before the schema change, $new the build under test; $photos is the set.

other_set="/corpus/sets/${ITEST_OTHER_SET:-s1-n9-Sony_ILCE-7M3_14bit_compressed}/photos"
[ -d "$other_set" ] || { echo "no second set at $other_set" >&2; exit 2; }

echo "-- old build imports the set (every row is a legacy row)"
data_dir="$run_dir/lib1"
import "$old" "$photos"
n_old="$(sql 'SELECT COUNT(*) FROM PhotoTable')"
check "photos were imported" yes "$([ "$n_old" -gt 0 ] && echo yes || echo no)"
check "schema version before" 24 "$(sql 'SELECT schema_version FROM VersionTable')"
check "no xxh3 column before" 0 "$(has_column PhotoTable xxh3)"

echo "-- new build opens the library and imports the same files again"
import "$new" "$photos"
check "schema version after" 25 "$(sql 'SELECT schema_version FROM VersionTable')"
check "PhotoTable.xxh3" 1 "$(has_column PhotoTable xxh3)"
check "PhotoTable.thumbnail_xxh3" 1 "$(has_column PhotoTable thumbnail_xxh3)"
check "VideoTable.xxh3" 1 "$(has_column VideoTable xxh3)"
check "TombstoneTable.xxh3" 1 "$(has_column TombstoneTable xxh3)"
check "legacy filesize index" 1 "$(sql "SELECT COUNT(*) FROM sqlite_master WHERE name='PhotoTableLegacyFilesize' AND sql LIKE '%WHERE xxh3 IS NULL%'")"
check "legacy rows are found by their MD5 (no new photos)" "$n_old" "$(sql 'SELECT COUNT(*) FROM PhotoTable')"
check "legacy rows have no XXH3" 0 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NOT NULL')"
legacy_after_upgrade="$(legacy_sizes)"
check "legacy sizes were found" yes "$([ "$legacy_after_upgrade" -gt 0 ] && echo yes || echo no)"

echo "-- new build imports other files into the same library"
import "$new" "$other_set"
n_mixed="$(sql 'SELECT COUNT(*) FROM PhotoTable')"
n_new=$(( n_mixed - n_old ))
check "photos were added" yes "$([ "$n_new" -gt 0 ] && echo yes || echo no)"
check "new rows have an XXH3" "$n_new" "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NOT NULL')"
check "new rows have no MD5" 0 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NOT NULL AND (md5 IS NOT NULL OR thumbnail_md5 IS NOT NULL)')"
check "new rows have 32 hex characters" "$n_new" "$(sql "SELECT COUNT(*) FROM PhotoTable WHERE length(xxh3) = 32 AND xxh3 NOT GLOB '*[^0-9a-f]*'")"
check "old rows are unchanged" "$n_old" "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL AND md5 IS NOT NULL')"

echo "-- both sets again: legacy rows by MD5, converted rows by XXH3"
import "$new" "$photos"
import "$new" "$other_set"
check "no photos were added" "$n_mixed" "$(sql 'SELECT COUNT(*) FROM PhotoTable')"

echo "-- a library that only the new build made has no legacy row"
data_dir="$run_dir/lib2"
import "$new" "$photos"
import "$new" "$other_set"
n_fresh="$(sql 'SELECT COUNT(*) FROM PhotoTable')"
check "photos were imported" yes "$([ "$n_fresh" -gt 0 ] && echo yes || echo no)"
check "schema version" 25 "$(sql 'SELECT schema_version FROM VersionTable')"
check "every row has an XXH3" "$n_fresh" "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NOT NULL')"
check "no row has an MD5" 0 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE md5 IS NOT NULL OR thumbnail_md5 IS NOT NULL')"
import "$new" "$photos"
check "no legacy size, so no MD5 is made" 0 "$(legacy_sizes)"
check "re-import adds no photos" "$n_fresh" "$(sql 'SELECT COUNT(*) FROM PhotoTable')"

echo "-- the backfill converts the legacy library (lib1)"
data_dir="$run_dir/lib1"
check "legacy rows before" "$n_old" "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL')"
convert "$new"
check "no row is left without an XXH3" 0 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL')"
check "the converted rows are 32 hex characters" "$n_mixed" "$(sql "SELECT COUNT(*) FROM PhotoTable WHERE length(xxh3) = 32 AND xxh3 NOT GLOB '*[^0-9a-f]*'")"
check "the MD5 of the legacy rows is kept" "$n_old" "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE md5 IS NOT NULL')"
check "the backfill says it is done" 1 "$(grep -c 'Hashed .* photos, videos and tombstones' "$XDG_CACHE_HOME/shotwell/shotwell.log" || true)"
check "the same files have the same XXH3 as when a new build imports them" \
    "$(hash_list "$run_dir/lib2" xxh3)" "$(hash_list "$run_dir/lib1" xxh3)"
check "and the same thumbnail XXH3" \
    "$(hash_list "$run_dir/lib2" thumbnail_xxh3)" "$(hash_list "$run_dir/lib1" thumbnail_xxh3)"

echo "-- after the backfill the library needs no MD5"
import "$new" "$photos"
check "no legacy size any more" 0 "$(legacy_sizes)"
check "no photos were added" "$n_mixed" "$(sql 'SELECT COUNT(*) FROM PhotoTable')"
convert "$new"
check "a second run has nothing to do" 1 "$(grep -c 'Every photo, video and tombstone of the library has an XXH3' "$XDG_CACHE_HOME/shotwell/shotwell.log" || true)"
