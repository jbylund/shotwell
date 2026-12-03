// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// ImportNaming.move_unique(), each of its three ways: the first free name, and never a file renamed over

string contents_of(File file) throws Error {
    uint8[] data;
    file.load_contents(null, out data, null);

    return (string) data;
}

File make_file(File dir, string name, string contents) throws Error {
    File file = dir.get_child(name);
    FileUtils.set_contents(file.get_path(), contents);

    return file;
}

void each_way_takes_the_first_free_name_and_replaces_nothing() throws Error {
    ImportNamingWay[] ways = { ImportNamingWay.LINK, ImportNamingWay.NO_REPLACE, ImportNamingWay.CLAIM };
    foreach (ImportNamingWay way in ways) {
        ImportNaming.first_way = way;
        File staging = File.new_for_path(DirUtils.make_tmp("staging-XXXXXX"));
        File dir = File.new_for_path(DirUtils.make_tmp("library-XXXXXX"));
        make_file(dir, "IMG_0001.JPG", "there before");
        make_file(dir, "IMG_0001_1.JPG", "there before too");

        // free: the name itself
        File moved = ImportNaming.move_unique(make_file(staging, "a", "new a"), dir, "IMG_0002.JPG");
        // the file system of the test has all three ways: the one asked for is the one used
        assert(ImportNaming.last_way == way);
        assert(moved.get_basename() == "IMG_0002.JPG");
        assert(contents_of(moved) == "new a");

        // taken twice: the first free suffix
        File staged = make_file(staging, "b", "new b");
        moved = ImportNaming.move_unique(staged, dir, "IMG_0001.JPG");
        assert(ImportNaming.last_way == way);
        assert(moved.get_basename() == "IMG_0001_2.JPG");
        assert(contents_of(moved) == "new b");
        assert(!staged.query_exists(null));

        // a name without an extension
        make_file(dir, "README", "there before");
        moved = ImportNaming.move_unique(make_file(staging, "c", "new c"), dir, "README");
        assert(moved.get_basename() == "README_1");

        // what was there is as it was
        assert(contents_of(dir.get_child("IMG_0001.JPG")) == "there before");
        assert(contents_of(dir.get_child("IMG_0001_1.JPG")) == "there before too");
        assert(contents_of(dir.get_child("README")) == "there before");

        foreach (string name in new string[] { "IMG_0001.JPG", "IMG_0001_1.JPG", "IMG_0001_2.JPG", "IMG_0002.JPG",
            "README", "README_1" })
            dir.get_child(name).delete(null);
        dir.delete(null);
        staging.delete(null);
    }
    ImportNaming.first_way = ImportNamingWay.LINK;
}

int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/import-naming/ways", () => { try { each_way_takes_the_first_free_name_and_replaces_nothing(); } catch (Error e) { error("%s", e.message); } });

    return Test.run();
}
