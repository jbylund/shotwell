// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// a hash as the library keeps it (32 lowercase hex digits), made of a name
string h(string name) {
    return Checksum.compute_for_string(ChecksumType.MD5, name);
}

void library_contents_are_duplicates() {
    ImportIndex index = new ImportIndex(LibraryContentsSnapshot.of({ h("aaa"), h("bbb") }));

    assert(index.is_duplicate(h("aaa"), 0));
    assert(index.is_duplicate(h("bbb"), 99));
    assert(!index.is_duplicate(h("ccc"), 0));
    assert(!index.is_duplicate(null, 0));
}

void the_first_file_of_the_import_is_not_a_duplicate_in_any_order() {
    // in order
    ImportIndex index = new ImportIndex(LibraryContentsSnapshot.of({}));
    assert(!index.is_duplicate("x", 3));
    assert(index.is_duplicate("x", 5));
    assert(index.is_duplicate("x", 4));
    // asking again about the first is not being a duplicate of itself
    assert(!index.is_duplicate("x", 3));

    // the later file asks first: the earlier one still wins, and the later one stays a duplicate
    index = new ImportIndex(LibraryContentsSnapshot.of({}));
    assert(!index.is_duplicate("y", 9));
    assert(!index.is_duplicate("y", 2));
    assert(index.is_duplicate("y", 9));
    assert(index.is_duplicate("y", 5));
}

void many_threads_agree_on_the_winner() {
    ImportIndex index = new ImportIndex(LibraryContentsSnapshot.of({}));
    int64[] winners = new int64[8];
    Thread<bool>[] threads = new Thread<bool>[8];
    for (int t = 0; t < 8; t++) {
        int mine = t;
        threads[t] = new Thread<bool>("t", () => {
            // each thread asks about its own sequence numbers of one content, all ascending in different phases
            int64 won = -1;
            for (int64 seq = 1000 - mine; seq >= 0; seq -= 8)
                if (!index.is_duplicate("same", seq))
                    won = seq;
            winners[mine] = won;

            return true;
        });
    }
    foreach (Thread<bool> thread in threads)
        thread.join();

    // after everybody has asked, only the smallest sequence is not a duplicate
    assert(!index.is_duplicate("same", 0));
    assert(index.is_duplicate("same", 1));
    assert(index.is_duplicate("same", 1000));
}

// the committer is told the name of the first file of the contents, for a later file only
void the_first_file_is_named_for_a_later_one() {
    ImportIndex index = new ImportIndex(LibraryContentsSnapshot.of({}));
    File first = File.new_for_path("/a/first.jpg");
    assert(!index.is_duplicate("x", 4, first));
    assert(index.is_duplicate("x", 7, File.new_for_path("/a/later.jpg")));
    assert(index.earlier_in_import("x", 7).equal(first));
    assert(index.earlier_in_import("x", 4) == null);
    assert(index.earlier_in_import("x", 2) == null);
    assert(index.earlier_in_import("y", 7) == null);
    assert(index.earlier_in_import(null, 7) == null);
    
    // a rename is of the first file only
    File copy = File.new_for_path("/library/first.jpg");
    index.rename("x", 7, File.new_for_path("/library/later.jpg"));
    index.rename("x", 4, copy);
    assert(index.earlier_in_import("x", 7).equal(copy));
}

// a photo in the trash or offline is a duplicate while its master file is there; when it is gone, the file of the
// import is to become its master, and only the first file of the import with the contents is not a duplicate
void a_revivable_photo_is_a_duplicate_while_its_master_is_there() throws Error {
    File dir = File.new_for_path(DirUtils.make_tmp("import-index-XXXXXX"));
    File there = dir.get_child("there.jpg");
    there.replace_contents("x".data, null, false, FileCreateFlags.NONE, null);
    File gone = dir.get_child("gone.jpg");
    
    var contents = LibraryContentsSnapshot.of({ h("live"), h("trashed-there"), h("trashed-gone") });
    var revivable = new Gee.HashMap<string, File>();
    revivable.set(h("trashed-there"), there);
    revivable.set(h("trashed-gone"), gone);
    ImportIndex index = new ImportIndex(contents, revivable);
    
    assert(index.in_library(h("live")));
    assert(index.in_library(h("trashed-there")));
    assert(!index.in_library(h("trashed-gone")));
    assert(index.is_duplicate(h("trashed-there"), 5));
    assert(!index.is_duplicate(h("trashed-gone"), 5));
    assert(index.is_duplicate(h("trashed-gone"), 6));
    
    there.delete(null);
    dir.delete(null);
}

// a build without the detection of duplicates: nothing is one
void without_detection_nothing_is_a_duplicate() {
    ImportIndex index = new ImportIndex(LibraryContentsSnapshot.of({ h("aaa") }), null, false);
    assert(!index.in_library(h("aaa")));
    assert(!index.is_duplicate(h("aaa"), 0));
    assert(!index.is_duplicate("x", 3, File.new_for_path("/a/first.jpg")));
    assert(!index.is_duplicate("x", 5));
    assert(index.earlier_in_import("x", 5) == null);
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/import-index/library", library_contents_are_duplicates);
    Test.add_func("/import-index/order", the_first_file_of_the_import_is_not_a_duplicate_in_any_order);
    Test.add_func("/import-index/threads", many_threads_agree_on_the_winner);
    Test.add_func("/import-index/earlier", the_first_file_is_named_for_a_later_one);
    Test.add_func("/import-index/revivable", () => {
        try {
            a_revivable_photo_is_a_duplicate_while_its_master_is_there();
        } catch (Error err) {
            error("%s", err.message);
        }
    });
    Test.add_func("/import-index/no-detection", without_detection_nothing_is_a_duplicate);
    Test.run();
}
