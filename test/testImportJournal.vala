/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What ImportJournal.vala needs of the application: a data folder and a thumbnail folder, in a temporary folder
File root;

public class AppDirs {
    public static File get_data_dir() {
        return root.get_child("data");
    }

    public static File get_cache_subdir(string name) {
        return root.get_child("cache").get_child(name);
    }
}

public struct ImportID {
    public int64 id;

    public ImportID(int64 id) {
        this.id = id;
    }
}

File make(File dir, string name) throws Error {
    File file = dir.get_child(name);
    FileUtils.set_contents(file.get_path(), "made");

    return file;
}

void setup() throws Error {
    root = File.new_for_path(DirUtils.make_tmp("import-journal-XXXXXX"));
    AppDirs.get_data_dir().make_directory_with_parents(null);
    AppDirs.get_cache_subdir("thumbs").make_directory_with_parents(null);
    root.get_child("library").make_directory(null);
}

// A journal that was left: what it names and the library does not know is deleted, the rest is kept
void what_the_library_does_not_know_is_deleted() throws Error {
    setup();
    File library = root.get_child("library");
    File known = make(library, "known.jpg");
    File unknown = make(library, "unknown.jpg");
    File other = make(library, "other.jpg");
    ImportJournal journal = new ImportJournal(ImportID(1));
    journal.add(known);
    journal.add(unknown);
    journal.add(library.get_child("never-made.jpg"));
    ImportJournal.clean_up((file) => { return file.equal(known); });
    assert(known.query_exists(null));
    assert(!unknown.query_exists(null));
    assert(other.query_exists(null));
    assert(!AppDirs.get_data_dir().get_child("import-1.journal").query_exists(null));
}

// A journal of an import that ended is not there, and nothing is deleted
void an_ended_import_deletes_nothing() throws Error {
    setup();
    File made = make(root.get_child("library"), "a.jpg");
    ImportJournal journal = new ImportJournal(ImportID(2));
    journal.add(made);
    journal.remove();
    ImportJournal.clean_up((file) => { return false; });
    assert(made.query_exists(null));
}

// The temporary file that a write leaves next to a name of the journal (its name and six characters) is deleted
void a_left_temporary_is_deleted() throws Error {
    setup();
    File library = root.get_child("library");
    File written = make(library, "a.jpg");
    File temporary = make(library, "a.jpg.Q1W2E3");
    File longer = make(library, "a.jpg.backup1");
    ImportJournal journal = new ImportJournal(ImportID(4));
    journal.add(written);
    ImportJournal.clean_up((file) => { return false; });
    assert(!written.query_exists(null));
    assert(!temporary.query_exists(null));
    assert(longer.query_exists(null));
}

// A thumbnail that the journal names is deleted on its own: nothing else of its folder
void a_thumbnail_is_deleted_alone() throws Error {
    setup();
    File thumbs = AppDirs.get_cache_subdir("thumbs");
    File thumbnail = make(thumbs, "thumb0000000000000001.jpg");
    File neighbour = make(thumbs, "thumb0000000000000001.jpg.ABCDEF");
    ImportJournal journal = new ImportJournal(ImportID(3));
    journal.add(thumbnail);
    ImportJournal.clean_up((file) => { return false; });
    assert(!thumbnail.query_exists(null));
    assert(neighbour.query_exists(null));
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/import-journal/unknown", () => { try { what_the_library_does_not_know_is_deleted(); } catch (Error e) { error("%s", e.message); } });
    Test.add_func("/import-journal/ended", () => { try { an_ended_import_deletes_nothing(); } catch (Error e) { error("%s", e.message); } });
    Test.add_func("/import-journal/temporary", () => { try { a_left_temporary_is_deleted(); } catch (Error e) { error("%s", e.message); } });
    Test.add_func("/import-journal/thumbnail", () => { try { a_thumbnail_is_deleted_alone(); } catch (Error e) { error("%s", e.message); } });
    Test.run();
}
