// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// a hash as the library keeps it (32 lowercase hex digits), made of a name
string h(string name) {
    return Checksum.compute_for_string(ChecksumType.MD5, name);
}

void parse_takes_only_what_shotwell_writes() {
    uint64 hi, lo;
    assert(Hash128Table.parse("0123456789abcdef00000000000000ff", out hi, out lo));
    assert(hi == 0x0123456789abcdefULL);
    assert(lo == 0xffULL);

    assert(!Hash128Table.parse(null, out hi, out lo));
    assert(!Hash128Table.parse("", out hi, out lo));
    assert(!Hash128Table.parse("0123456789ABCDEF00000000000000ff", out hi, out lo));
    assert(!Hash128Table.parse("0123456789abcdef00000000000000f", out hi, out lo));
    assert(!Hash128Table.parse("0123456789abcdef00000000000000fff", out hi, out lo));
    assert(!Hash128Table.parse("0123456789abcdef00000000000000fg", out hi, out lo));
}

// Adds and removes at random, with hashes whose places are mostly the same (so that the probes run long and the
// removals move entries back), and compares the table with a map of counts after every step
void the_table_is_a_multiset() {
    Hash128Table table = new Hash128Table();
    Gee.HashMap<string, int> model = new Gee.HashMap<string, int>();
    Rand rand = new Rand.with_seed(7);

    for (int step = 0; step < 6000; step++) {
        uint64 hi = rand.int_range(0, 40);
        // few places: the low bits are one of 24 values
        uint64 lo = ((uint64) rand.int_range(0, 24)) | ((uint64) rand.int_range(0, 3) << 40);
        int64 tag = rand.int_range(0, 3);
        string key = "%llu/%llu/%lld".printf(hi, lo, tag);
        int count = model.has_key(key) ? model.get(key) : 0;

        if (rand.boolean() || count == 0) {
            bool removed = table.remove(hi, lo, tag);
            assert(removed == (count > 0));
            if (count > 0)
                model.set(key, count - 1);
        }
        if (rand.int_range(0, 3) > 0) {
            table.add(hi, lo, tag);
            model.set(key, (model.has_key(key) ? model.get(key) : 0) + 1);
        }

        if (step % 300 == 0 || step == 5999) {
            int total = 0;
            foreach (int n in model.values)
                total += n;
            assert(table.size == total);
            foreach (string k in model.keys) {
                string[] parts = k.split("/");
                uint64 khi = uint64.parse(parts[0]);
                uint64 klo = uint64.parse(parts[1]);
                int64 ktag = int64.parse(parts[2]);
                int found = 0;
                table.foreach_tag(khi, klo, (t) => {
                    if (t == ktag)
                        found++;

                    return true;
                });
                assert(found == model.get(k));
                bool any = false;
                foreach (int64 other in new int64[] { 0, 1, 2 }) {
                    string o = "%llu/%llu/%lld".printf(khi, klo, other);
                    if (model.has_key(o) && model.get(o) > 0)
                        any = true;
                }
                assert(table.contains(khi, klo) == any);
            }
        }
    }
}

string hex_of(uint64 hi, uint64 lo) {
    return "%016llx%016llx".printf(hi, lo);
}

// A snapshot answers as the table was when it was taken, with entries moved back by removals, and whatever the
// table does after it
void the_snapshot_is_the_table_as_it_was() {
    Hash128Table table = new Hash128Table();
    Rand rand = new Rand.with_seed(11);
    Gee.HashMap<string, int> model = new Gee.HashMap<string, int>();
    Gee.ArrayList<string> added = new Gee.ArrayList<string>();
    for (int step = 0; step < 4000; step++) {
        uint64 hi = rand.int_range(0, 50);
        // few places: the low bits are one of 32 values
        uint64 lo = ((uint64) rand.int_range(0, 32)) | ((uint64) rand.int_range(0, 4) << 40);
        string hex = hex_of(hi, lo);
        if (added.size > 0 && rand.int_range(0, 3) == 0) {
            string gone = added.remove_at(rand.int_range(0, added.size));
            uint64 ghi, glo;
            assert(Hash128Table.parse(gone, out ghi, out glo));
            assert(table.remove(ghi, glo, 1));
            model.set(gone, model.get(gone) - 1);
        } else {
            table.add(hi, lo, 1);
            added.add(hex);
            model.set(hex, (model.has_key(hex) ? model.get(hex) : 0) + 1);
        }
    }

    LibraryContentsSnapshot snapshot = table.snapshot();
    assert(snapshot.size == table.size);
    // the table changes after the snapshot
    foreach (string hex in added) {
        uint64 hi, lo;
        assert(Hash128Table.parse(hex, out hi, out lo));
        table.remove(hi, lo, 1);
    }
    table.add(7, 7, 1);

    for (uint64 hi = 0; hi < 50; hi++) {
        for (uint64 low = 0; low < 32; low++) {
            for (uint64 high = 0; high < 4; high++) {
                string hex = hex_of(hi, low | (high << 40));
                assert(snapshot.contains(hex) == (model.has_key(hex) && model.get(hex) > 0));
            }
        }
    }
}

void the_snapshot_finds_its_hashes() {
    string[] hexes = {};
    for (int ctr = 0; ctr < 1000; ctr++)
        hexes += h("photo %d".printf(ctr));
    hexes += h("photo 3");
    hexes += "not a hash";
    LibraryContentsSnapshot snapshot = LibraryContentsSnapshot.of(hexes);

    assert(snapshot.size == 1000);
    for (int ctr = 0; ctr < 1000; ctr++)
        assert(snapshot.contains(h("photo %d".printf(ctr))));
    for (int ctr = 1000; ctr < 2000; ctr++)
        assert(!snapshot.contains(h("photo %d".printf(ctr))));
    assert(!snapshot.contains("not a hash"));
    assert(!snapshot.contains(null));
    assert(!LibraryContentsSnapshot.of({}).contains(h("photo 1")));
}

// A photo and a video with the same contents are two entries, and each goes with its own source
void contents_go_with_their_source() {
    LibraryIndex index = new LibraryIndex();
    int64 photo = LibraryIndex.photo_key(5);
    int64 video = LibraryIndex.video_key(5);
    assert(photo != video);

    index.add_contents(h("same"), photo);
    index.add_contents(h("same"), video);
    index.add_contents(null, LibraryIndex.photo_key(6));
    index.add_contents("", LibraryIndex.photo_key(7));
    assert(index.contents_size == 2);
    assert(index.has_contents(h("same")));

    // the wrong source removes nothing
    index.remove_contents(h("same"), LibraryIndex.photo_key(9));
    assert(index.contents_size == 2);

    index.remove_contents(h("same"), photo);
    assert(index.has_contents(h("same")));
    assert(index.snapshot_contents().contains(h("same")));
    index.remove_contents(h("same"), video);
    assert(!index.has_contents(h("same")));
    assert(!index.snapshot_contents().contains(h("same")));
}

// A thumbnail is found by XXH3, or by MD5 for a row without a thumbnail XXH3; of the format, unless it is any; the
// smallest id of those
void thumbnails_match_as_the_table_does() {
    LibraryIndex index = new LibraryIndex();
    int jpeg = 1, raw = 2;
    index.add_thumbnail(h("t1"), h("m1"), jpeg, 30);
    index.add_thumbnail(h("t1"), null, jpeg, 10);
    index.add_thumbnail(h("t1"), null, raw, 5);
    // a row from before XXH3
    index.add_thumbnail(null, h("m2"), jpeg, 40);
    // a row whose thumbnail XXH3 is empty text is matched by nothing
    index.add_thumbnail("", h("m3"), jpeg, 50);

    assert(index.photo_of_thumbnail(h("t1"), null, jpeg) == 10);
    assert(index.photo_of_thumbnail(h("t1"), null, raw) == 5);
    assert(index.photo_of_thumbnail(h("t1"), null, -1) == 5);
    assert(index.photo_of_thumbnail(h("t1"), null, 3) == -1);
    // a row with a thumbnail XXH3 is not found by its MD5
    assert(index.photo_of_thumbnail(null, h("m1"), jpeg) == -1);
    assert(index.photo_of_thumbnail(null, h("m2"), jpeg) == 40);
    assert(index.photo_of_thumbnail(h("other"), h("m2"), jpeg) == 40);
    assert(index.photo_of_thumbnail(h("t1"), h("m2"), jpeg) == 10);
    assert(index.photo_of_thumbnail(null, h("m3"), jpeg) == -1);
    assert(index.photo_of_thumbnail(null, null, jpeg) == -1);

    index.remove_thumbnail(h("t1"), null, jpeg, 10);
    assert(index.photo_of_thumbnail(h("t1"), null, jpeg) == 30);
    index.remove_thumbnail(h("t1"), h("m1"), jpeg, 30);
    assert(index.photo_of_thumbnail(h("t1"), null, jpeg) == -1);
    assert(index.photo_of_thumbnail(h("t1"), null, -1) == 5);
}

// A row from before XXH3 that the backfill gives its hashes (Photo.set_xxh3()): LibraryContents takes out what it
// was and puts in what it is
void a_backfilled_row_moves_to_its_xxh3() {
    LibraryIndex index = new LibraryIndex();
    int jpeg = 1;
    int64 key = LibraryIndex.photo_key(8);
    index.add_contents(null, key);
    index.add_thumbnail(null, h("m8"), jpeg, 8);
    assert(index.photo_of_thumbnail(null, h("m8"), jpeg) == 8);

    index.remove_contents(null, key);
    index.remove_thumbnail(null, h("m8"), jpeg, 8);
    index.add_contents(h("c8"), key);
    index.add_thumbnail(h("t8"), h("m8"), jpeg, 8);

    assert(index.has_contents(h("c8")));
    assert(index.photo_of_thumbnail(h("t8"), null, jpeg) == 8);
    assert(index.photo_of_thumbnail(null, h("m8"), jpeg) == -1);
    assert(index.thumbnails_size == 1);
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/library-index/parse", parse_takes_only_what_shotwell_writes);
    Test.add_func("/library-index/multiset", the_table_is_a_multiset);
    Test.add_func("/library-index/snapshot-copy", the_snapshot_is_the_table_as_it_was);
    Test.add_func("/library-index/snapshot", the_snapshot_finds_its_hashes);
    Test.add_func("/library-index/contents", contents_go_with_their_source);
    Test.add_func("/library-index/thumbnails", thumbnails_match_as_the_table_does);
    Test.add_func("/library-index/backfill", a_backfilled_row_moves_to_its_xxh3);
    Test.run();
}
