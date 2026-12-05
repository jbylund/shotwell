// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

string root;

// the rule of Util.vala, which the walk uses
namespace Util {
    public bool is_dir_nomedia_ignored(File dir) {
        return dir.get_child(".nomedia").query_exists(null);
    }
}

void touch(string relative) throws Error {
    string path = Path.build_filename(root, relative);
    DirUtils.create_with_parents(Path.get_dirname(path), 0755);
    FileUtils.set_data(path, "x".data);
}

string[] walk(bool recurse, string? only_extension = null) throws Error {
    var found = new Gee.ArrayList<string>();
    var failed = new Gee.ArrayList<string>();
    FolderWalk.walk(File.new_for_path(root), recurse,
        (file, size) => {
            assert(size == 1);
            if (only_extension == null || file.get_basename().has_suffix(only_extension))
                found.add(file.get_path().substring(root.length + 1));
        },
        (folder, err) => { failed.add(folder.get_path()); });
    assert(failed.size == 0);
    found.sort();

    return found.to_array();
}

void takes_the_files_of_the_folders_below() throws Error {
    root = DirUtils.make_tmp("folderwalk-XXXXXX");
    touch("a.jpg");
    touch("sub/b.jpg");
    touch("sub/deeper/c.jpg");
    assert(string.joinv(",", walk(true)) == "a.jpg,sub/b.jpg,sub/deeper/c.jpg");
    // without recursion, the files of the folder only
    assert(string.joinv(",", walk(false)) == "a.jpg");
}

void leaves_out_what_it_should() throws Error {
    root = DirUtils.make_tmp("folderwalk-XXXXXX");
    touch("keep.jpg");
    touch("notes.txt");
    touch(".hidden/h.jpg");
    touch("nomedia/n.jpg");
    touch("nomedia/.nomedia");
    touch("sub/nomedia-inside/.nomedia");
    touch("sub/ok.jpg");
    FileUtils.symlink("keep.jpg", Path.build_filename(root, "link.jpg"));
    FileUtils.symlink("sub", Path.build_filename(root, "linkdir"));

    // a hidden folder, a folder with .nomedia, links and the files that are not wanted
    assert(string.joinv(",", walk(true, ".jpg")) == "keep.jpg,sub/ok.jpg");
}

void a_folder_that_is_not_there_is_an_error() throws Error {
    root = DirUtils.make_tmp("folderwalk-XXXXXX");
    try {
        FolderWalk.walk(File.new_for_path(Path.build_filename(root, "nothing")), true,
            (f, s) => { }, (d, e) => { });
        assert_not_reached();
    } catch (IOError.NOT_FOUND err) {
    }
}

void a_cancelled_walk_stops() throws Error {
    root = DirUtils.make_tmp("folderwalk-XXXXXX");
    for (int i = 0; i < 20; i++)
        touch("f%02d.jpg".printf(i));
    var cancellable = new Cancellable();
    int count = 0;
    try {
        FolderWalk.walk(File.new_for_path(root), true, (f, s) => {
            if (++count == 3)
                cancellable.cancel();
        }, (d, e) => { }, cancellable);
    } catch (IOError.CANCELLED err) {
        // either way it stops
    }
    assert(count <= 4);
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/folder-walk/below", () => { try { takes_the_files_of_the_folders_below(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/folder-walk/rules", () => { try { leaves_out_what_it_should(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/folder-walk/missing", () => { try { a_folder_that_is_not_there_is_an_error(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/folder-walk/cancel", () => { try { a_cancelled_walk_stops(); } catch (Error err) { error("%s", err.message); } });
    Test.run();
}
