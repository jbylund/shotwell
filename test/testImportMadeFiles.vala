// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// ImportMadeFiles undoes what it has, and nothing else

File make_file(File dir, string name) throws Error {
    File file = dir.get_child(name);
    FileUtils.set_contents(file.get_path(), name);

    return file;
}

void undo_deletes_what_the_record_has_and_nothing_else() throws Error {
    File dir = File.new_for_path(DirUtils.make_tmp("made-files-XXXXXX"));
    File copy = make_file(dir, "copy.jpg");
    File thumbnail = make_file(dir, "thumb0000000000000001.jpg");
    File other = make_file(dir, "not-made.jpg");

    var order = new Gee.ArrayList<string>();
    var made = new ImportMadeFiles();
    made.add(copy);
    made.add(thumbnail);
    made.add_undo(() => {
        // the steps are undone from the last to the first: the files are still there
        order.add("development");
        assert(copy.query_exists(null) && thumbnail.query_exists(null));
    });
    assert(made.size == 3);

    made.undo();
    assert(order.size == 1);
    assert(!copy.query_exists(null));
    assert(!thumbnail.query_exists(null));
    assert(other.query_exists(null));
    assert(made.size == 0);

    // a second undo does nothing
    made.undo();
    assert(order.size == 1);

    other.delete(null);
    dir.delete(null);
}

void a_file_that_is_gone_already_is_not_an_error() throws Error {
    File dir = File.new_for_path(DirUtils.make_tmp("made-files-XXXXXX"));
    File gone = dir.get_child("never-written.jpg");

    var made = new ImportMadeFiles();
    made.add(gone);
    made.undo();
    assert(made.size == 0);

    dir.delete(null);
}

// a revived photo keeps the copy as its master: the rest is undone
void undo_keeps_the_kept_file() throws Error {
    File dir = File.new_for_path(DirUtils.make_tmp("made-files-XXXXXX"));
    File copy = make_file(dir, "copy.CR2");
    File jpeg = make_file(dir, "copy.JPG");

    var made = new ImportMadeFiles();
    made.add(copy);
    made.add(jpeg);
    made.undo(File.new_for_path(copy.get_path()));
    assert(copy.query_exists(null));
    assert(!jpeg.query_exists(null));
    assert(made.size == 0);

    copy.delete(null);
    dir.delete(null);
}

int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/import-made-files/undo", () => { try { undo_deletes_what_the_record_has_and_nothing_else(); } catch (Error e) { error("%s", e.message); } });
    Test.add_func("/import-made-files/gone", () => { try { a_file_that_is_gone_already_is_not_an_error(); } catch (Error e) { error("%s", e.message); } });
    Test.add_func("/import-made-files/kept", () => { try { undo_keeps_the_kept_file(); } catch (Error e) { error("%s", e.message); } });

    return Test.run();
}
