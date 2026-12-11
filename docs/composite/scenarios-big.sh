# A library of the size of a real one (60,000 small photos): the upgrade, the backfill, and how
# long they take. Run with
#   ITEST_SCENARIOS=scenarios-big.sh CONVERT_TIMEOUT=3000 docs/composite/itest.sh OLD NEW
big="/corpus/sets/${BIG_SET:-lib60k}/photos"
[ -d "$big" ] || { echo "no set at $big" >&2; exit 2; }
stamp() { date +%s; }

echo "-- old build imports the 60,000 photos"
data_dir="$run_dir/big1"
t0="$(stamp)"
import "$old" "$big"
echo "  (import took $(( $(stamp) - t0 )) s)"
n_big="$(sql 'SELECT COUNT(*) FROM PhotoTable')"
echo "  $n_big photos"
check "photos were imported" yes "$([ "$n_big" -gt 1000 ] && echo yes || echo no)"

echo "-- new build opens the library (the upgrade) and imports the same files again"
t0="$(stamp)"
import "$new" "$big"
echo "  (second import with the new build took $(( $(stamp) - t0 )) s)"
check "schema version" 25 "$(sql 'SELECT schema_version FROM VersionTable')"
check "nothing was added" "$n_big" "$(sql 'SELECT COUNT(*) FROM PhotoTable')"
grep -h "Upgrading database\|Database upgrade\|file sizes have" "$XDG_CACHE_HOME/shotwell/shotwell.log" | cut -c1-160

echo "-- the backfill"
t0="$(stamp)"
convert "$new"
echo "  (--convert-hashes took $(( $(stamp) - t0 )) s)"
grep -h "Hashed\|Hashing" "$XDG_CACHE_HOME/shotwell/shotwell.log" | tail -4 | cut -c1-160
check "every photo has an XXH3" 0 "$(sql 'SELECT COUNT(*) FROM PhotoTable WHERE xxh3 IS NULL')"
check "no legacy size is left" 0 "$(legacy_sizes)"

echo "-- a library that the new build made, to compare"
data_dir="$run_dir/big2"
t0="$(stamp)"
import "$new" "$big"
echo "  (import with the new build took $(( $(stamp) - t0 )) s)"
check "same number of photos" "$n_big" "$(sql 'SELECT COUNT(*) FROM PhotoTable')"
check "the converted library has the XXH3 of the fresh one" \
    "$(hash_list "$run_dir/big2" xxh3 | md5sum)" "$(hash_list "$run_dir/big1" xxh3 | md5sum)"
check "and the thumbnail XXH3" \
    "$(hash_list "$run_dir/big2" thumbnail_xxh3 | md5sum)" "$(hash_list "$run_dir/big1" thumbnail_xxh3 | md5sum)"

echo "-- importing again, no MD5 is made"
data_dir="$run_dir/big1"
t0="$(stamp)"
import "$new" "$big"
echo "  (re-import took $(( $(stamp) - t0 )) s)"
check "nothing was added" "$n_big" "$(sql 'SELECT COUNT(*) FROM PhotoTable')"
