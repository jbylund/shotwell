// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// A scripted test of the tags, run by the benchmark when SHOTWELL_BENCHMARK_TAGTEST is 1 on a library that is open: the
// commands a user gives (add, remove, modify, rename, delete, move, trash, and the undo and redo of each) on a few photos,
// and after each of them
//  * what the database holds (the tags, their paths and their memberships) is what the tags hold in memory,
//  * the tags the user sees on each of the photos are the ones the step must leave, and an undo (or a redo) leaves the
//    ones it had before (or after) the step,
//  * the memberships that also have a membership of a tag below them are those that the store must have: all of them
//    when every ancestor is stored, none when only the terminal tags are.
// The result is a JSON object, printed with the fingerprint: the number of checks, the failures with their labels.

// Whether the database holds only the terminal tags of a photo (a tag and none of its descendants)
private const bool TAGTEST_TERMINAL_ONLY = true;

private class TagTestRun {
    public int checks = 0;
    public Gee.ArrayList<string> failures = new Gee.ArrayList<string>();
    public Gee.HashMap<string, string> remembered = new Gee.HashMap<string, string>();
    public LibraryPhoto[] photos = {};

    private CommandManager manager = AppWindow.get_command_manager();

    private void fail(string label, string what) {
        failures.add("%s: %s".printf(label, what));
    }

    // The tags the user sees on a photo: what Thumbnail shows
    public string visible(MediaSource media) {
        Gee.SortedSet<Tag>? tags = Tag.global.fetch_sorted_for_source(media);
        if (tags == null)
            return "";

        StringBuilder text = new StringBuilder();
        foreach (Tag tag in Tag.make_user_visible_tag_list(tags)) {
            if (text.len > 0)
                text.append(", ");
            text.append(tag.get_user_visible_name());
        }

        return text.str;
    }

    // The tags of the photo with their whole paths, in the order of the paths
    public string stored_paths(MediaSource media) {
        Gee.List<Tag>? tags = Tag.global.fetch_for_source(media);
        if (tags == null)
            return "";

        Gee.TreeSet<string> paths = new Gee.TreeSet<string>();
        foreach (Tag tag in tags)
            paths.add(tag.get_path());

        return string.joinv(" ", paths.to_array());
    }

    private static string key_of(int media_type, int64 media_id) {
        return "%d:%s".printf(media_type, media_id.to_string());
    }

    private static string key_of_source(MediaSource source) {
        return key_of((source.get_typename() == Video.TYPENAME) ? TagTable.VIDEO : TagTable.PHOTO,
            source.get_instance_id());
    }

    // What the database holds is what the tags hold: the paths of the tags (from the tree of the Tag table), the
    // memberships of each tag, and for a store of the terminal tags only, that no membership has a descendant's.
    public void check_database(string label) {
        checks++;
        try {
            // the paths
            Gee.List<TagRow?> rows = TagTable.get_instance().get_all_rows();
            Gee.HashMap<int64?, TagRow> row_of = new Gee.HashMap<int64?, TagRow>(int64_hash, int64_equal);
            foreach (TagRow row in rows)
                row_of.set(row.tag_id.id, row);
            Gee.HashMap<string, bool> db_paths = new Gee.HashMap<string, bool>();
            foreach (TagRow row in rows)
                db_paths.set(rebuild_path(row, row_of), true);
            int in_memory = 0;
            foreach (DataObject object in Tag.global.get_all()) {
                Tag tag = (Tag) object;
                in_memory++;
                if (!db_paths.has_key(tag.get_path()))
                    fail(label, "tag %s is in memory and not in the database".printf(tag.get_path()));
            }
            if (in_memory != rows.size)
                fail(label, "%d tags in memory, %d rows".printf(in_memory, rows.size));

            // the memberships
            Gee.HashMap<int64?, Gee.HashSet<string>> stored = new Gee.HashMap<int64?, Gee.HashSet<string>>(
                int64_hash, int64_equal);
            TagTable.get_instance().for_each_membership((tag_id, media_type, media_id) => {
                Gee.HashSet<string>? keys = stored.get(tag_id.id);
                if (keys == null) {
                    keys = new Gee.HashSet<string>();
                    stored.set(tag_id.id, keys);
                }
                keys.add(key_of(media_type, media_id));
            });
            foreach (DataObject object in Tag.global.get_all()) {
                Tag tag = (Tag) object;
                Gee.HashSet<string> expected = new Gee.HashSet<string>();
                Gee.List<Tag>? children = Tag.global.fetch_children(tag.get_tag_id());
                foreach (MediaSource source in tag.get_sources()) {
                    bool below = false;
                    if (TAGTEST_TERMINAL_ONLY && children != null) {
                        foreach (Tag child in children) {
                            if (child.contains(source)) {
                                below = true;
                                break;
                            }
                        }
                    }
                    if (!below)
                        expected.add(key_of_source(source));
                }
                Gee.HashSet<string>? actual = stored.get(tag.get_tag_id().id);
                int actual_count = (actual != null) ? actual.size : 0;
                bool same = (actual_count == expected.size);
                if (same && actual != null) {
                    foreach (string key in expected) {
                        if (!actual.contains(key)) {
                            same = false;
                            break;
                        }
                    }
                }
                if (!same)
                    fail(label, "tag %s has %d rows and should have %d".printf(tag.get_path(), actual_count,
                        expected.size));
            }
            int64 with_descendant = TagTable.get_instance().count_memberships_with_a_descendant();
            if (TAGTEST_TERMINAL_ONLY && with_descendant != 0)
                fail(label, "%s memberships have a descendant's".printf(with_descendant.to_string()));
        } catch (DatabaseError err) {
            fail(label, err.message);
        }
    }

    private static string rebuild_path(TagRow row, Gee.HashMap<int64?, TagRow> row_of) {
        if (!row.parent_id.is_valid())
            return row.name;

        TagRow? parent = row_of.get(row.parent_id.id);
        if (parent == null)
            return "?/" + row.name;

        return HierarchicalTagUtilities.flat_to_hierarchical(rebuild_path(parent, row_of)) + "/" + row.name;
    }

    // The tags the user sees on each of the photos are `expected` (one text for each photo)
    public void expect(string label, string[] expected) {
        checks++;
        for (int i = 0; i < expected.length; i++) {
            string actual = visible(photos[i]);
            if (actual != expected[i])
                fail(label, "photo %d shows \"%s\" and should show \"%s\" (%s)".printf(i, actual, expected[i],
                    stored_paths(photos[i])));
        }
        check_database(label);
    }

    // What the photos' tags are now, so that a step can be undone and the same come back (or be redone)
    public string state() {
        StringBuilder text = new StringBuilder();
        foreach (LibraryPhoto photo in photos) {
            text.append(stored_paths(photo));
            text.append("|");
        }

        return text.str;
    }

    public void manager_undo() {
        manager.undo();
    }

    public void manager_redo() {
        manager.redo();
    }

    public void do_command(string label, Command command, string[] expected) {
        manager.execute(command);
        expect(label, expected);
    }

    // Undoes the last command, which left `after` as the state, and expects what was before, then redoes it
    public void undo_redo(string label, string[] before, string[] after) {
        string state_after = state();
        manager.undo();
        expect(label + ", undone", before);
        manager.redo();
        expect(label + ", redone", after);
        checks++;
        if (state() != state_after)
            fail(label, "redo does not leave what the command left");
    }

    public string to_json() {
        StringBuilder json = new StringBuilder("{ ");
        json.append_printf("\"checks\": %d, \"failures\": %d, \"messages\": [", checks, failures.size);
        bool first = true;
        foreach (string message in failures) {
            if (!first)
                json.append(", ");
            first = false;
            json.append("\"%s\"".printf(message.replace("\\", "\\\\").replace("\"", "'")));
        }
        json.append("] }");

        return json.str;
    }
}

private Tag test_tag(string path) {
    return Tag.for_path(Tag.prep_tag_name(path));
}

private Gee.ArrayList<MediaSource> test_sources(LibraryPhoto[] photos, int[] which) {
    Gee.ArrayList<MediaSource> list = new Gee.ArrayList<MediaSource>();
    foreach (int index in which)
        list.add(photos[index]);

    return list;
}

// What LibraryPhoto.apply_user_metadata_for_reimport does with the keywords of a file: the flat keywords that the
// hierarchical ones do not name, then the hierarchical paths, each attached to the photo.
private void reimport_keywords(LibraryPhoto photo, string[] flat, string[] hierarchical) {
    HierarchicalTagIndex? index = null;
    if (hierarchical.length > 0) {
        Gee.ArrayList<string> paths = new Gee.ArrayList<string>.wrap(hierarchical);
        index = HierarchicalTagUtilities.process_hierarchical_import_keywords(paths);
    }
    foreach (string keyword in flat) {
        if (index != null && index.is_tag_in_index(keyword))
            continue;
        string safe_keyword = HierarchicalTagUtilities.make_flat_tag_safe(keyword);
        string promoted_keyword = HierarchicalTagUtilities.flat_to_hierarchical(safe_keyword);
        if (Tag.global.exists(safe_keyword)) {
            Tag.for_path(safe_keyword).attach(photo);
            continue;
        }
        if (Tag.global.exists(promoted_keyword)) {
            Tag.for_path(promoted_keyword).attach(photo);
            continue;
        }
        Tag.for_path(keyword).attach(photo);
    }
    if (index != null) {
        foreach (string path in index.get_all_paths())
            Tag.for_path(path).attach(photo);
    }
}

public string run_tag_test() {
    TagTestRun run = new TagTestRun();

    // three photos with no tags
    foreach (DataObject object in LibraryPhoto.global.get_all()) {
        LibraryPhoto photo = (LibraryPhoto) object;
        if (Tag.global.fetch_for_source(photo) == null && !photo.is_trashed()) {
            run.photos += photo;
            if (run.photos.length == 3)
                break;
        }
    }
    if (run.photos.length < 3)
        return "{ \"checks\": 0, \"failures\": 1, \"messages\": [\"no three photos without tags\"] }";

    run.expect("start", { "", "", "" });

    // add a tag with its parents
    string portland = "/TT/Places/Oregon/Portland";
    run.do_command("add Portland to 0 and 1", new AddTagsCommand({ portland }, test_sources(run.photos, { 0, 1 })),
        { "Portland", "Portland", "" });
    run.undo_redo("add Portland", { "", "", "" }, { "Portland", "Portland", "" });

    // a parent added to a photo that has its child: the child is still what the photo shows
    run.do_command("add Oregon to 0", new AddTagsCommand({ "/TT/Places/Oregon" }, test_sources(run.photos, { 0 })),
        { "Portland", "Portland", "" });
    run.undo_redo("add Oregon", { "Portland", "Portland", "" }, { "Portland", "Portland", "" });

    // a second child
    run.do_command("add Eugene to 0", new AddTagsCommand({ "/TT/Places/Oregon/Eugene" }, test_sources(run.photos, { 0 })),
        { "Eugene, Portland", "Portland", "" });
    run.undo_redo("add Eugene", { "Portland", "Portland", "" }, { "Eugene, Portland", "Portland", "" });

    // remove a child: the photo keeps the other, and the parent stays
    run.do_command("remove Portland from 0", new TagUntagPhotosCommand(test_tag(portland),
        test_sources(run.photos, { 0 }), 1, false), { "Eugene", "Portland", "" });
    run.undo_redo("remove Portland from 0", { "Eugene, Portland", "Portland", "" }, { "Eugene", "Portland", "" });

    // remove the last child: its parent is what the photo shows
    run.do_command("remove Eugene from 0", new TagUntagPhotosCommand(test_tag("/TT/Places/Oregon/Eugene"),
        test_sources(run.photos, { 0 }), 1, false), { "Oregon", "Portland", "" });
    run.undo_redo("remove Eugene from 0", { "Eugene", "Portland", "" }, { "Oregon", "Portland", "" });

    // remove a parent: its subtree goes, and its parent is what the photos show
    run.do_command("remove Oregon from 0 and 1", new TagUntagPhotosCommand(test_tag("/TT/Places/Oregon"),
        test_sources(run.photos, { 0, 1 }), 2, false), { "Places", "Places", "" });
    run.undo_redo("remove Oregon from 0 and 1", { "Oregon", "Portland", "" }, { "Places", "Places", "" });
    // the three removals are undone
    run.manager_undo();
    run.manager_undo();
    run.manager_undo();
    run.expect("the removals undone", { "Eugene, Portland", "Portland", "" });

    // tag with the tags of a hierarchy and a flat one, replacing what a photo has
    run.do_command("modify 2", new ModifyTagsCommand(run.photos[2], new Gee.ArrayList<Tag>.wrap(
        { test_tag("/TT/Other/X"), test_tag("TTFlat") })), { "Eugene, Portland", "Portland", "X, TTFlat" });
    run.undo_redo("modify 2", { "Eugene, Portland", "Portland", "" },
        { "Eugene, Portland", "Portland", "X, TTFlat" });
    run.do_command("modify 0", new ModifyTagsCommand(run.photos[0], new Gee.ArrayList<Tag>.wrap(
        { test_tag("/TT/Places/Washington") })), { "Washington", "Portland", "X, TTFlat" });
    run.undo_redo("modify 0", { "Eugene, Portland", "Portland", "X, TTFlat" },
        { "Washington", "Portland", "X, TTFlat" });
    run.manager_undo();
    run.manager_undo();
    run.expect("the modifications undone", { "Eugene, Portland", "Portland", "" });

    // a tag with photos is renamed, deleted and moved
    run.do_command("rename Oregon", new RenameTagCommand(test_tag("/TT/Places/Oregon"), "Oregonia"),
        { "Eugene, Portland", "Portland", "" });
    run.undo_redo("rename Oregon", { "Eugene, Portland", "Portland", "" }, { "Eugene, Portland", "Portland", "" });
    run.manager_undo();
    run.do_command("delete Oregon", new DeleteTagCommand(test_tag("/TT/Places/Oregon")), { "Places", "Places", "" });
    run.undo_redo("delete Oregon", { "Eugene, Portland", "Portland", "" }, { "Places", "Places", "" });
    run.manager_undo();
    run.expect("Oregon is back", { "Eugene, Portland", "Portland", "" });
    run.do_command("move Portland to Other", new ReparentTagCommand(test_tag(portland), "/TT/Other"),
        { "Portland, Eugene", "Portland", "" });
    run.undo_redo("move Portland", { "Eugene, Portland", "Portland", "" }, { "Portland, Eugene", "Portland", "" });

    // a photo goes to the trash and comes back
    run.do_command("trash 0", new TrashUntrashPhotosCommand(test_sources(run.photos, { 0 }), true),
        { "", "Portland", "" });
    run.undo_redo("trash 0", { "Portland, Eugene", "Portland", "" }, { "", "Portland", "" });
    run.manager_undo();
    run.expect("trash undone", { "Portland, Eugene", "Portland", "" });

    // the tags of a file read on import or reimport, with the order of the keywords of the file
    reimport_keywords(run.photos[2], { "TTFlat2" }, { "/TT/Imp/Dir", "/TT/Imp" });
    run.expect("reimport: a child, its parent and a flat keyword", { "Portland, Eugene", "Portland", "Dir, TTFlat2" });
    reimport_keywords(run.photos[2], { "TTFlat2" }, { "/TT/Imp/Dir", "/TT/Imp" });
    run.expect("reimport again: nothing changes", { "Portland, Eugene", "Portland", "Dir, TTFlat2" });
    reimport_keywords(run.photos[2], { }, { "/TT/Imp" });
    run.expect("reimport: the parent of a tag the photo has", { "Portland, Eugene", "Portland", "Dir, TTFlat2" });
    reimport_keywords(run.photos[1], { }, { "/TT/Other/Portland/Pdx" });
    run.expect("reimport: a child of the tag the photo has", { "Portland, Eugene", "Pdx", "Dir, TTFlat2" });
    reimport_keywords(run.photos[1], { "Portland" }, { });
    run.expect("reimport: a flat keyword that no tag has is a new flat tag", { "Portland, Eugene", "Pdx, Portland", "Dir, TTFlat2" });

    return run.to_json();
}
