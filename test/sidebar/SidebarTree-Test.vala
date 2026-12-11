/* SPDX-FileCopyrightText: Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Tests of Sidebar.Tree on its own: a real Sidebar.Tree on a Gtk.TreeStore, real Sidebar.Branch
// objects, and fake entries. Every operation that creates, moves, removes or looks up the wrapper
// of an entry is run, and the rows of the store are compared with a model of the expected tree
// that the test keeps itself.
//
// The tree is checked through its public interface and through its model:
//  - The rows (position, name, tooltip, icon) are read from the model of the tree view.
//  - A wrapper that points to the wrong row shows when the tree writes through it (rename,
//    tooltip, icon, emphasis), when the tree inserts relative to it (add, move, reparent) and
//    when the tree selects through it (place_cursor, is_selected).
//
// The environment variable SIDEBAR_TEST_SEED sets the seed of the random case, and
// SIDEBAR_TEST_ENTRIES and SIDEBAR_TEST_OPERATIONS its size.

private void fail(string message) {
    stderr.printf("FAIL: %s\n", message);
    Test.fail();
}

private abstract class TestBase : Object, Sidebar.Entry, Sidebar.RenameableEntry,
    Sidebar.EmphasizableEntry {
    private static int next_id = 1;

    public int id;
    public int order;
    public string name;
    public string? tooltip;
    public string? icon;
    public bool emphasized = false;
    public int grafted_count = 0;
    public int pruned_count = 0;

    protected TestBase(string prefix, int order) {
        this.id = next_id++;
        this.order = order;
        this.name = "%s%d".printf(prefix, id);
        this.tooltip = "tip %s".printf(name);
        this.icon = "icon-%s".printf(name);
    }

    // Entries are ordered by order, then by id, so that no two entries compare as equal.
    public static int compare(Sidebar.Entry a, Sidebar.Entry b) {
        TestBase x = (TestBase) a;
        TestBase y = (TestBase) b;
        if (x.order != y.order)
            return (x.order < y.order) ? -1 : 1;

        return (x.id < y.id) ? -1 : ((x.id > y.id) ? 1 : 0);
    }

    public string get_sidebar_name() {
        return name;
    }

    public string? get_sidebar_tooltip() {
        return tooltip;
    }

    public string? get_sidebar_icon() {
        return icon;
    }

    public string to_string() {
        return name;
    }

    public void rename(string new_name) {
        name = new_name;
        sidebar_name_changed(new_name);
    }

    public bool is_user_renameable() {
        return false;
    }

    public bool is_emphasized() {
        return emphasized;
    }

    public void set_tooltip(string? new_tooltip) {
        tooltip = new_tooltip;
        sidebar_tooltip_changed(new_tooltip);
    }

    public void set_icon(string? new_icon) {
        icon = new_icon;
        sidebar_icon_changed(new_icon);
    }

    public void set_emphasized(bool new_emphasized) {
        emphasized = new_emphasized;
        is_emphasized_changed(new_emphasized);
    }

    internal void grafted(Sidebar.Tree tree) {
        grafted_count++;
    }

    internal void pruned(Sidebar.Tree tree) {
        pruned_count++;
    }
}

// Can be selected.
private class TestLeaf : TestBase, Sidebar.SelectableEntry {
    public TestLeaf(int order = 0) {
        base("e", order);
    }
}

// Cannot be selected.
private class TestGroup : TestBase {
    public TestGroup(int order = 0) {
        base("g", order);
    }
}

private class MNode {
    public TestBase entry;
    public MNode? parent;
    public MBranch branch;
    public Gee.ArrayList<MNode> kids = new Gee.ArrayList<MNode>();
    public int pool_index = -1;

    public MNode(TestBase entry, MNode? parent, MBranch branch) {
        this.entry = entry;
        this.parent = parent;
        this.branch = branch;
    }

    public bool is_root() {
        return parent == null;
    }

    public bool is_leaf() {
        return entry is TestLeaf;
    }

    public Gee.ArrayList<MNode> sorted_kids() {
        Gee.ArrayList<MNode> sorted = new Gee.ArrayList<MNode>();
        sorted.add_all(kids);
        sorted.sort((a, b) => TestBase.compare(a.entry, b.entry));

        return sorted;
    }
}

private class MBranch {
    public Sidebar.Branch branch;
    public MNode root;
    public int position;
    public bool in_tree = false;
    public bool shown = true;
    public bool hide_if_empty = false;
    public bool auto_open = false;

    public bool visible() {
        return in_tree && shown;
    }
}

private class Harness : Object {
    public Sidebar.Tree tree = new Sidebar.Tree();
    public Gee.ArrayList<MBranch> mbranches = new Gee.ArrayList<MBranch>();
    public Gee.HashMap<string, MNode> by_name = new Gee.HashMap<string, MNode>();
    public Gee.ArrayList<string> selected_log = new Gee.ArrayList<string>();
    public Gee.ArrayList<string> removed_log = new Gee.ArrayList<string>();
    public Gee.ArrayList<MNode> pool = new Gee.ArrayList<MNode>();
    public Gee.HashMap<string, string> path_of = new Gee.HashMap<string, string>();
    public string? sel_name = null;
    public bool failed = false;
    public string last_op = "setup";
    public Rand rng;

    public Harness(int32 seed = 1) {
        rng = new Rand.with_seed(seed);
        tree.entry_selected.connect((entry) => selected_log.add(entry.to_string()));
        tree.selected_entry_removed.connect((entry) => removed_log.add(entry.to_string()));
    }

    public void check(bool condition, string message) {
        if (!condition) {
            failed = true;
            fail("%s (during %s)".printf(message, last_op));
        }
    }

    // ---- operations on the sidebar, each one also updates the model ----

    public MBranch add_branch(int position, Sidebar.Branch.Options options = Sidebar.Branch.Options.NONE) {
        MBranch mb = new MBranch();
        TestGroup root = new TestGroup();
        mb.branch = new Sidebar.Branch(root, options, TestBase.compare);
        mb.root = new MNode(root, null, mb);
        mb.position = position;
        mb.hide_if_empty = options.is_hide_if_empty();
        mb.auto_open = options.is_auto_open_on_new_child();
        mb.shown = mb.branch.get_show_branch();
        mbranches.add(mb);
        register(mb.root);

        regraft(mb);

        return mb;
    }

    // Puts a branch that is not in the tree into the tree.
    public void regraft(MBranch mb) {
        tree.graft(mb.branch, mb.position);
        mb.in_tree = true;
    }

    public MNode add(MBranch mb, MNode parent, TestBase entry) {
        mb.branch.graft(parent.entry, entry);

        MNode node = new MNode(entry, parent, mb);
        parent.kids.add(node);
        register(node);
        if (mb.hide_if_empty)
            mb.shown = true;

        return node;
    }

    public void register(MNode node) {
        node.pool_index = pool.size;
        pool.add(node);
        by_name.set(node.entry.name, node);
    }

    private void unregister(MNode node) {
        MNode last = pool.get(pool.size - 1);
        pool.set(node.pool_index, last);
        last.pool_index = node.pool_index;
        pool.remove_at(pool.size - 1);
        node.pool_index = -1;
        by_name.unset(node.entry.name);
    }

    private void unregister_subtree(MNode node) {
        foreach (MNode kid in node.kids)
            unregister_subtree(kid);
        unregister(node);
    }

    public bool is_below(MNode node, MNode ancestor) {
        return contains(ancestor, node);
    }

    private bool contains(MNode ancestor, MNode node) {
        MNode? n = node;
        while (n != null) {
            if (n == ancestor)
                return true;
            n = n.parent;
        }

        return false;
    }

    // Removes the entry and what is below it from the branch.
    public void remove(MNode node) {
        MBranch mb = node.branch;
        MNode? sel = (sel_name != null) ? by_name.get(sel_name) : null;
        bool sel_removed = (sel != null) && contains(node, sel);

        selected_log.clear();
        removed_log.clear();
        mb.branch.prune(node.entry);

        node.parent.kids.remove(node);
        unregister_subtree(node);
        if (mb.hide_if_empty && mb.root.kids.size == 0)
            mb.shown = false;

        if (sel_removed) {
            check(removed_log.size == 1 && removed_log[0] == sel.entry.name,
                "selected_entry_removed fired for %s, expected %s".printf(
                    string.joinv(",", removed_log.to_array()), sel.entry.name));
            sel_name = null;
        } else {
            check(removed_log.size == 0, "selected_entry_removed fired for %s when %s was removed"
                .printf(string.joinv(",", removed_log.to_array()), node.entry.name));
        }
        resync_selection(!sel_removed);
    }

    // Moves a node that has no children to a new parent in the same branch.
    public void reparent(MNode node, MNode new_parent) {
        // a row below a collapsed row cannot be selected, so the new parent is opened
        // (opening a selectable row selects it, so the selection is read again)
        open_ancestors(new_parent, true);
        sel_name = selected_row_name();
        MNode old_parent = node.parent;
        bool was_selected = (sel_name == node.entry.name);

        selected_log.clear();
        removed_log.clear();
        node.branch.branch.reparent(new_parent.entry, node.entry);

        old_parent.kids.remove(node);
        new_parent.kids.add(node);
        node.parent = new_parent;

        check(removed_log.size == 0, "selected_entry_removed fired by a reparent");
        if (was_selected) {
            check(selected_log.size > 0 && selected_log[selected_log.size - 1] == node.entry.name,
                "reparenting the selected entry %s did not select it again (entry_selected: %s)"
                    .printf(node.entry.name, string.joinv(",", selected_log.to_array())));
        }
        resync_selection(true);
    }

    // Looks up an entry that is not in the tree. The tree warns about it.
    public void check_unknown(Sidebar.Entry entry) {
        Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*not found in sidebar*");
        check(!tree.place_cursor(entry, true), "place_cursor found %s".printf(entry.to_string()));
        Test.assert_expected_messages();
        Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*not found in sidebar*");
        check(!tree.expand_to_entry(entry), "expand_to_entry found %s".printf(entry.to_string()));
        Test.assert_expected_messages();
        Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*not found in sidebar*");
        check(!tree.scroll_to_entry(entry), "scroll_to_entry found %s".printf(entry.to_string()));
        Test.assert_expected_messages();
        Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*not found in sidebar*");
        check(!tree.is_selected(entry), "is_selected is true for %s".printf(entry.to_string()));
        Test.assert_expected_messages();
    }

    public void rename(MNode node, string new_name_arg) {
        string new_name = new_name_arg.dup();
        by_name.unset(node.entry.name);
        if (sel_name == node.entry.name)
            sel_name = new_name;
        node.entry.rename(new_name);
        by_name.set(new_name, node);
    }

    public void set_order(MNode node, int order) {
        node.entry.order = order;
        node.branch.branch.reorder(node.entry);
        resync_selection(true);
    }

    // Gives new orders to the children of a node and has the branch report the new order.
    public void reorder_children(MNode node, bool everything) {
        if (everything) {
            foreach (MNode n in pool) {
                if (n.branch == node.branch)
                    n.entry.order = (int) rng.int_range(0, 1000);
            }
            node.branch.branch.reorder_all();
        } else {
            foreach (MNode kid in node.kids)
                kid.entry.order = (int) rng.int_range(0, 1000);
            node.branch.branch.reorder_children(node.entry, false);
        }
        resync_selection(true);
    }

    public void set_branch_shown(MBranch mb, bool shown) {
        removed_log.clear();
        mb.branch.set_show_branch(shown);
        mb.shown = shown;
        // the tree only reports the removal of a selected root, and a root cannot be selected
        check(removed_log.size == 0, "selected_entry_removed fired when a branch was hidden or shown");
        resync_selection(shown);
    }

    public void prune_branch(MBranch mb) {
        removed_log.clear();
        tree.prune(mb.branch);
        mb.in_tree = false;
        check(removed_log.size == 0, "selected_entry_removed fired when a branch was pruned");
        resync_selection(false);
    }

    public void select(MNode node) {
        if (!open_ancestors(node)) {
            check(false, "no path for %s".printf(node.entry.name));
            return;
        }
        bool changes = (selected_row_name() != node.entry.name);
        selected_log.clear();
        check(tree.place_cursor(node.entry, false), "place_cursor(%s) failed".printf(node.entry.name));
        sel_name = node.entry.name;
        // entry_selected is only fired when the selection changes
        check(!changes || (selected_log.size > 0 && selected_log[selected_log.size - 1] == node.entry.name),
            "entry_selected was not fired for %s (fired for %s)".printf(node.entry.name,
                string.joinv(",", selected_log.to_array())));
        resync_selection(true);
    }

    // ---- reading the tree ----

    private static string get_string(Gtk.TreeModel model, Gtk.TreeIter iter, int column) {
        Value v;
        model.get_value(iter, column, out v);
        string? s = (string?) v;

        return (s != null) ? s : "";
    }

    private static string name_of_row(Gtk.TreeModel model, Gtk.TreeIter iter) {
        string markup = get_string(model, iter, 0);
        if (markup.has_prefix("<b>") && markup.has_suffix("</b>"))
            markup = markup.substring(3, markup.length - 7);

        return markup.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"")
            .replace("&apos;", "'").replace("&amp;", "&");
    }

    // The entry that the tree reports as selected, or null.
    public string? selected_row_name() {
        Gtk.TreeModel model;
        GLib.List<Gtk.TreePath> rows = tree.get_selection().get_selected_rows(out model);
        if (rows.length() == 0)
            return null;
        if (rows.length() != 1) {
            check(false, "%u rows are selected".printf(rows.length()));
            return null;
        }
        Gtk.TreeIter iter;
        if (!model.get_iter(out iter, rows.nth_data(0))) {
            check(false, "the selected path %s has no row".printf(rows.nth_data(0).to_string()));
            return null;
        }

        return name_of_row(model, iter);
    }

    // Compares what the tree reports as selected with what the test expects. If keep is true the
    // selected entry has to be the one that was selected before. Otherwise the tree decides, and
    // the test follows.
    public void resync_selection(bool keep) {
        string? actual = selected_row_name();
        if (keep && sel_name != null)
            check(actual == sel_name, "the selected entry is %s, expected %s".printf(
                (actual != null) ? actual : "none", sel_name));
        sel_name = actual;
        if (sel_name != null) {
            MNode? node = by_name.get(sel_name);
            check(node != null && node.is_leaf() && node.branch.visible(),
                "the selected row %s is not a visible selectable entry (%s, leaf %s, visible %s)".printf(sel_name, (node != null).to_string(), (node != null && node.is_leaf()).to_string(), (node != null && node.branch.visible()).to_string()));
            if (node != null && node.is_leaf())
                check(tree.is_selected(node.entry), "is_selected(%s) is false".printf(sel_name));
        }
        check(tree.is_any_selected() == (sel_name != null), "is_any_selected disagrees with the selection");
    }

    // The path of a node according to the model of the test, or null if it has no row.
    public string? compute_path(MNode node) {
        if (!node.branch.visible())
            return null;
        if (node.is_root()) {
            Gee.ArrayList<MNode> roots = visible_roots();

            return "%d".printf(roots.index_of(node));
        }
        string? parent_path = compute_path(node.parent);
        if (parent_path == null)
            return null;

        return "%s:%d".printf(parent_path, node.parent.sorted_kids().index_of(node));
    }

    // Expands each ancestor of the node, and the node itself if with_self is true, the way the
    // user does, so that the row can be selected.
    public bool open_ancestors(MNode node, bool with_self = false) {
        string? path = compute_path(node);
        if (path == null)
            return false;

        string[] parts = path.split(":");
        string prefix = "";
        int count = with_self ? parts.length : parts.length - 1;
        for (int i = 0; i < count; i++) {
            prefix = (i == 0) ? parts[0] : "%s:%s".printf(prefix, parts[i]);
            Gtk.TreePath p = new Gtk.TreePath.from_string(prefix);
            if (!tree.is_row_expanded(p))
                tree.toggle_branch_expansion(p, false);
        }

        return true;
    }

    // ---- verification ----

    private Gee.ArrayList<MNode> visible_roots() {
        Gee.ArrayList<MNode> roots = new Gee.ArrayList<MNode>();
        foreach (MBranch mb in mbranches) {
            if (mb.visible())
                roots.add(mb.root);
        }
        roots.sort((a, b) => a.branch.position - b.branch.position);

        return roots;
    }

    private int rows_seen;

    // Compares the rows of the model with the model of the test. Fills path_of.
    public bool verify_structure() {
        path_of.clear();
        rows_seen = 0;
        bool before = failed;
        failed = false;
        Gtk.TreeModel? model = tree.get_model();
        check(model != null, "the tree has no model");
        if (model != null)
            check_level(model, null, visible_roots(), "");
        int expected_rows = 0;
        foreach (MNode n in pool) {
            if (n.branch.visible())
                expected_rows++;
        }
        check(rows_seen == expected_rows, "%d rows, expected %d".printf(rows_seen, expected_rows));
        bool ok = !failed;
        failed = before || failed;

        return ok;
    }

    private void check_level(Gtk.TreeModel model, Gtk.TreeIter? parent, Gee.List<MNode> expected,
        string prefix) {
        int n = model.iter_n_children(parent);
        if (n != expected.size) {
            check(false, "%d children below %s, expected %d (%s)".printf(n,
                (prefix == "") ? "the top" : prefix, expected.size,
                (parent != null) ? name_of_row(model, parent) : "top"));
            return;
        }

        Gtk.TreeIter iter;
        bool more = model.iter_children(out iter, parent);
        for (int i = 0; i < expected.size; i++) {
            if (!more) {
                check(false, "row %d below %s is missing".printf(i, prefix));
                return;
            }
            MNode node = expected[i];
            TestBase e = node.entry;
            string path = (prefix == "") ? "%d".printf(i) : "%s:%d".printf(prefix, i);
            rows_seen++;
            path_of.set(e.name, path);

            string expected_name = Markup.escape_text(e.name);
            if (e.emphasized)
                expected_name = "<b>%s</b>".printf(expected_name);
            string got_name = get_string(model, iter, 0);
            check(got_name == expected_name, "row %s is %s, expected %s".printf(path, got_name, expected_name));

            string expected_tip = (e.tooltip != null) ? Markup.escape_text(e.tooltip) : "";
            string got_tip = get_string(model, iter, 1);
            check(got_tip == expected_tip, "tooltip of %s (row %s) is '%s', expected '%s'".printf(
                e.name, path, got_tip, expected_tip));

            Value iv;
            model.get_value(iter, 3, out iv);
            Icon? icon = (Icon?) iv;
            string? got_icon = (icon != null) ? icon.to_string() : null;
            check(got_icon == e.icon, "icon of %s (row %s) is %s, expected %s".printf(e.name, path,
                (got_icon != null) ? got_icon : "none", (e.icon != null) ? e.icon : "none"));

            check(model.get_path(iter).to_string() == path, "path of row %s is %s".printf(path,
                model.get_path(iter).to_string()));

            check_level(model, iter, node.sorted_kids(), path);
            if (failed)
                return;

            more = model.iter_next(ref iter);
        }
        check(!more, "there are more rows than expected below %s".printf(prefix));
    }

    // Looks the entries up through the tree (place_cursor, is_selected, expand_to_entry,
    // scroll_to_entry), which reads the path through the wrapper. Needs verify_structure() first.
    // Changes the selection.
    public void verify_lookups(Gee.Collection<MNode> nodes) {
        string? before = sel_name;
        foreach (MNode node in nodes) {
            if (!node.branch.visible() || node.pool_index < 0)
                continue;

            check(tree.expand_to_entry(node.entry), "expand_to_entry(%s) failed".printf(node.entry.name));
            check(tree.scroll_to_entry(node.entry), "scroll_to_entry(%s) failed".printf(node.entry.name));
            if (!node.is_leaf())
                continue;

            if (!open_ancestors(node)) {
                check(false, "no path known for %s".printf(node.entry.name));
                continue;
            }
            bool changes = (selected_row_name() != node.entry.name);
            selected_log.clear();
            check(tree.place_cursor(node.entry, false), "place_cursor(%s) failed".printf(node.entry.name));
            string? row = selected_row_name();
            check(row == node.entry.name, "after place_cursor(%s) row %s is selected".printf(
                node.entry.name, (row != null) ? row : "none"));
            check(tree.is_selected(node.entry), "is_selected(%s) is false after place_cursor".printf(
                node.entry.name));
            check(!changes || (selected_log.size > 0 && selected_log[selected_log.size - 1] == node.entry.name),
                "entry_selected for %s: %s".printf(node.entry.name,
                    string.joinv(",", selected_log.to_array())));

            // another leaf next to it in the tree is not selected
            foreach (MNode kid in ((node.parent != null) ? node.parent.kids : node.kids)) {
                if (kid != node && kid.is_leaf()) {
                    check(!tree.is_selected(kid.entry), "is_selected(%s) is true while %s is selected"
                        .printf(kid.entry.name, node.entry.name));
                    break;
                }
            }
            sel_name = node.entry.name;
        }
        if (before != null && by_name.has_key(before) && by_name.get(before).branch.visible())
            select(by_name.get(before));
        resync_selection(false);
    }

    // Changes tooltip, icon, name and emphasis through the entry, and checks the rows.
    public void verify_changes(Gee.Collection<MNode> nodes) {
        int salt = (int) rng.int_range(0, 1000000);
        foreach (MNode node in nodes) {
            if (!node.branch.visible() || node.pool_index < 0)
                continue;
            TestBase e = node.entry;
            e.set_tooltip("tooltip %d %s".printf(salt, e.name));
            e.set_icon("icon-%d-%s".printf(salt, e.name));
            e.set_emphasized(!e.emphasized);
            rename(node, e.name);
        }
        verify_structure();
    }

    // Takes up to count random nodes of branches that are shown.
    public Gee.ArrayList<MNode> sample(int count) {
        Gee.ArrayList<MNode> result = new Gee.ArrayList<MNode>();
        for (int i = 0; i < count * 4 && result.size < count && pool.size > 0; i++) {
            MNode n = pool.get((int) rng.int_range(0, pool.size));
            if (n.branch.visible() && !result.contains(n))
                result.add(n);
        }

        return result;
    }

    public MNode? pick(MBranch mb, bool leaves_only, bool only_without_kids) {
        for (int i = 0; i < 60; i++) {
            MNode n = pool.get((int) rng.int_range(0, pool.size));
            if (n.branch != mb || n.is_root())
                continue;
            if (leaves_only && !n.is_leaf())
                continue;
            if (only_without_kids && n.kids.size > 0)
                continue;

            return n;
        }

        return null;
    }

    public MNode? pick_parent(MBranch mb) {
        for (int i = 0; i < 60; i++) {
            MNode n = pool.get((int) rng.int_range(0, pool.size));
            if (n.branch == mb && (n.is_root() || !n.is_leaf() || rng.int_range(0, 5) == 0))
                return n;
        }

        return mb.root;
    }

    public MBranch? pick_branch(bool needs_visible = true) {
        for (int i = 0; i < 20; i++) {
            MBranch mb = mbranches.get((int) rng.int_range(0, mbranches.size));
            if (!needs_visible || mb.visible())
                return mb;
        }

        return null;
    }
}

// A tree for a test. With finish false it has no model yet, as at the start of the application.
private Harness new_harness(bool finish = true, int32 seed = 1) {
    Harness h = new Harness(seed);
    if (finish)
        h.tree.finish();

    return h;
}

private void verify_all(Harness h) {
    if (h.verify_structure()) {
        h.verify_lookups(h.pool);
        h.verify_structure();
    }
    h.check(!h.failed, "verification failed");
}

// ---------------------------------------------------------------------------------------------

private void test_add_branch_and_children() {
    Harness h = new_harness();
    MBranch a = h.add_branch(10);
    MBranch b = h.add_branch(20);
    h.verify_structure();
    h.check(h.path_of.size == 2, "two roots");
    h.check(h.path_of.get(a.root.entry.name) == "0" && h.path_of.get(b.root.entry.name) == "1",
        "roots are in position order");

    MNode g = h.add(a, a.root, new TestGroup(1));
    MNode l1 = h.add(a, g, new TestLeaf(1));
    MNode l2 = h.add(a, g, new TestLeaf(2));
    h.add(a, a.root, new TestLeaf(2));
    h.add(b, b.root, new TestLeaf(1));
    h.verify_structure();
    h.check(h.path_of.get(l1.entry.name) == "0:0:0" && h.path_of.get(l2.entry.name) == "0:0:1",
        "children of a group have their own level");
    verify_all(h);

    foreach (MNode n in h.pool)
        h.check(((TestBase) n.entry).grafted_count == 1, "%s was grafted %d times".printf(
            n.entry.name, ((TestBase) n.entry).grafted_count));
    h.check(!h.failed, "add_branch_and_children");
}

// The branches are grafted and filled before the tree has a model, as at start-up.
private void test_graft_before_finish() {
    Harness h = new_harness(false);
    MBranch a = h.add_branch(30);
    MBranch b = h.add_branch(10, Sidebar.Branch.Options.STARTUP_EXPAND_TO_FIRST_CHILD
        | Sidebar.Branch.Options.STARTUP_OPEN_GROUPING);
    MNode g = h.add(b, b.root, new TestGroup(0));
    h.add(b, g, new TestLeaf(0));
    h.add(b, g, new TestLeaf(1));
    h.add(a, a.root, new TestLeaf(0));
    MBranch c = h.add_branch(20);
    h.add(c, c.root, new TestLeaf(5));
    h.tree.finish();

    h.verify_structure();
    h.check(h.path_of.get(b.root.entry.name) == "0" && h.path_of.get(c.root.entry.name) == "1"
        && h.path_of.get(a.root.entry.name) == "2", "roots are in position order");
    h.check(h.tree.is_row_expanded(new Gtk.TreePath.from_string("0")), "the opened branch is expanded");
    h.check(!h.tree.is_row_expanded(new Gtk.TreePath.from_string("1")), "the other branch is not");
    verify_all(h);
    h.check(!h.failed, "graft_before_finish");
}

private void test_add_positions() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    MNode e5 = h.add(a, a.root, new TestLeaf(50));
    MNode e1 = h.add(a, a.root, new TestLeaf(10));    // before the first
    MNode e9 = h.add(a, a.root, new TestLeaf(90));    // after the last
    MNode e3 = h.add(a, a.root, new TestLeaf(30));    // in between
    MNode e5b = h.add(a, a.root, new TestLeaf(50));   // equal order: after the older one
    h.verify_structure();
    string[] expected = { e1.entry.name, e3.entry.name, e5.entry.name, e5b.entry.name, e9.entry.name };
    for (int i = 0; i < expected.length; i++)
        h.check(h.path_of.get(expected[i]) == "0:%d".printf(i), "%s is at 0:%d, not %s".printf(
            expected[i], i, h.path_of.get(expected[i])));

    // the same one level down, and into an empty group
    MNode g = h.add(a, a.root, new TestGroup(100));
    MNode f2 = h.add(a, g, new TestLeaf(2));
    MNode f1 = h.add(a, g, new TestLeaf(1));
    MNode f3 = h.add(a, g, new TestLeaf(3));
    h.verify_structure();
    h.check(h.path_of.get(f1.entry.name) == "0:5:0" && h.path_of.get(f2.entry.name) == "0:5:1"
        && h.path_of.get(f3.entry.name) == "0:5:2", "children of the group are in order");
    verify_all(h);
    h.check(!h.failed, "add_positions");
}

private void test_auto_open_on_new_child() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    MBranch b = h.add_branch(1, Sidebar.Branch.Options.AUTO_OPEN_ON_NEW_CHILD);
    MNode ea = h.add(a, a.root, new TestLeaf(0));
    h.verify_structure();
    h.check(!h.tree.is_row_expanded(new Gtk.TreePath.from_string("0")), "a plain branch stays closed");
    h.check(!h.tree.is_row_expanded(new Gtk.TreePath.from_string("1")), "the other branch is closed");
    MNode eb = h.add(b, b.root, new TestLeaf(0));
    h.verify_structure();
    h.check(h.tree.is_row_expanded(new Gtk.TreePath.from_string("1")), "the branch opens on a new child");
    h.check(!h.tree.is_row_expanded(new Gtk.TreePath.from_string("0")), "the first branch stays closed");
    h.check(ea.entry.pruned_count == 0 && eb.entry.pruned_count == 0, "nothing was pruned");
    h.check(!h.failed, "auto_open_on_new_child");
}

private void test_remove() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    MNode g = h.add(a, a.root, new TestGroup(1));
    MNode l1 = h.add(a, g, new TestLeaf(1));
    MNode l2 = h.add(a, g, new TestLeaf(2));
    MNode l3 = h.add(a, g, new TestLeaf(3));
    MNode top = h.add(a, a.root, new TestLeaf(2));
    h.verify_structure();

    // the first, a middle and the last child, selected or not
    h.select(l3);
    h.remove(l1);
    h.verify_structure();
    h.check(h.path_of.get(l2.entry.name) == "0:0:0" && h.path_of.get(l3.entry.name) == "0:0:1",
        "children moved up after the removal");
    h.check(h.sel_name == l3.entry.name, "the selection stays on %s".printf(l3.entry.name));
    h.verify_lookups(h.pool);

    h.select(l2);
    h.remove(l2);
    h.verify_structure();
    h.check(l2.entry.pruned_count == 1, "removed entries are pruned");
    h.check_unknown(l2.entry);
    h.verify_lookups(h.pool);

    // a group with its children, selected below it
    h.select(l3);
    h.remove(g);
    h.verify_structure();
    h.check(l3.entry.pruned_count == 1 && g.entry.pruned_count == 1, "the whole group was pruned");
    h.verify_lookups(h.pool);
    h.check(h.sel_name == null || h.sel_name == top.entry.name, "the selection is gone or on the other entry");

    h.remove(top);
    h.verify_structure();
    h.check(!h.failed, "remove");
}

private void test_reparent() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    MNode g1 = h.add(a, a.root, new TestGroup(1));
    MNode g2 = h.add(a, a.root, new TestGroup(2));
    MNode x1 = h.add(a, g1, new TestLeaf(1));
    MNode x2 = h.add(a, g1, new TestLeaf(2));
    MNode x3 = h.add(a, g1, new TestLeaf(3));
    MNode y1 = h.add(a, g2, new TestLeaf(5));
    MNode y2 = h.add(a, g2, new TestLeaf(7));
    h.verify_structure();

    // another entry is selected
    h.select(y1);
    h.reparent(x2, g2);
    h.verify_structure();
    h.check(h.path_of.get(x2.entry.name) == "0:1:0", "x2 is first below g2: %s".printf(h.path_of.get(x2.entry.name)));
    h.check(h.sel_name == y1.entry.name, "y1 stays selected");
    h.verify_lookups(h.pool);

    // the entry that is selected: it follows the entry
    h.select(x3);
    h.reparent(x3, g2);
    h.verify_structure();
    h.check(h.sel_name == x3.entry.name, "x3 stays selected after its reparent");
    h.verify_lookups(h.pool);

    // to the first and to the last place, into an empty group, below a leaf, and back
    MNode g3 = h.add(a, a.root, new TestGroup(3));
    h.select(y2);
    h.reparent(x1, g3);
    h.reparent(y1, g3);
    h.reparent(y2, g3);
    h.verify_structure();
    h.reparent(x1, y2);
    h.verify_structure();
    h.reparent(x1, g1);
    h.reparent(y2, a.root);
    h.verify_structure();
    h.check(h.sel_name == y2.entry.name, "y2 stays selected through its reparents");
    h.verify_lookups(h.pool);

    // the old and the new parent can be edited afterwards
    h.add(a, g1, new TestLeaf(0));
    h.add(a, g3, new TestLeaf(0));
    h.remove(x1);
    h.verify_structure();
    h.verify_changes(h.pool);
    verify_all(h);
    h.check(!h.failed, "reparent");
}

// Branch.reparent() is not called anywhere in the application. These two cases show what the tree
// does when it is called in the two situations that the tree does not handle itself.
private void test_reparent_without_selection() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    MNode g1 = h.add(a, a.root, new TestGroup(1));
    MNode g2 = h.add(a, a.root, new TestGroup(2));
    MNode x = h.add(a, g1, new TestLeaf(1));
    h.verify_structure();
    h.check(!h.tree.is_any_selected(), "nothing is selected");

    // the tree asks for the path of the selection, which does not exist
    Test.expect_message("Gtk", LogLevelFlags.LEVEL_CRITICAL, "*gtk_tree_path_compare*");
    h.reparent(x, g2);
    Test.assert_expected_messages();
    h.verify_structure();
    h.check(h.path_of.get(x.entry.name) == "0:1:0", "the entry is below its new parent");
    h.check(!h.failed, "reparent_without_selection");
}

// A reparent to the parent the entry has: the entry keeps its row, and moves among its siblings only when
// its order says so (entry_moved), never through a removal and an insertion (entry_reparented)
private void test_reparent_to_same_parent() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    MNode g = h.add(a, a.root, new TestGroup(1));
    h.add(a, g, new TestLeaf(10));
    MNode x2 = h.add(a, g, new TestLeaf(20));
    h.add(a, g, new TestLeaf(30));
    h.verify_structure();
    h.select(x2);
    int reparented = 0;
    int moved = 0;
    a.branch.entry_reparented.connect(() => reparented++);
    a.branch.entry_moved.connect(() => moved++);

    // still in order: nothing changes
    h.selected_log.clear();
    a.branch.reparent(g.entry, x2.entry);
    h.verify_structure();
    h.check(reparented == 0 && moved == 0, "in order: %d reparented, %d moved".printf(reparented, moved));
    h.check(h.selected_log.size == 0, "in order: the selection was set again");
    h.resync_selection(true);

    // its order changed: it moves to the end, and stays selected
    x2.entry.order = 35;
    a.branch.reparent(g.entry, x2.entry);
    h.verify_structure();
    h.check(reparented == 0 && moved == 1, "moved: %d reparented, %d moved".printf(reparented, moved));
    h.check(h.path_of.get(x2.entry.name) == "0:0:2", "x2 is last below g: %s".printf(h.path_of.get(x2.entry.name)));
    h.resync_selection(true);

    // to the first place
    x2.entry.order = 5;
    a.branch.reparent(g.entry, x2.entry);
    h.verify_structure();
    h.check(reparented == 0 && moved == 2, "first: %d reparented, %d moved".printf(reparented, moved));
    h.check(h.path_of.get(x2.entry.name) == "0:0:0", "x2 is first below g: %s".printf(h.path_of.get(x2.entry.name)));
    h.resync_selection(true);
    h.verify_lookups(h.pool);
    h.check(!h.failed, "reparent_to_same_parent");
}

private void test_move_and_reorder() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    Gee.ArrayList<MNode> kids = new Gee.ArrayList<MNode>();
    for (int i = 0; i < 6; i++)
        kids.add(h.add(a, a.root, new TestLeaf(10 * (i + 1))));
    MNode g = h.add(a, a.root, new TestGroup(35));
    MNode in1 = h.add(a, g, new TestLeaf(1));
    h.add(a, g, new TestLeaf(2));
    h.verify_structure();
    h.select(kids[2]);

    h.set_order(kids[3], 5);       // to the first place
    h.verify_structure();
    h.set_order(kids[3], 100);     // to the last place
    h.verify_structure();
    h.set_order(kids[0], 45);      // into the middle
    h.verify_structure();
    h.set_order(kids[4], 51);      // does not move
    h.verify_structure();
    h.set_order(in1, 3);           // within a group, moves to the end
    h.verify_structure();
    h.check(h.path_of.get(in1.entry.name).has_suffix(":1"), "moved to the end of the group");
    h.set_order(kids[2], 1);       // the selected one moves
    h.verify_structure();
    h.check(h.sel_name == kids[2].entry.name, "the selected entry moved and is still selected");
    h.verify_lookups(h.pool);

    // the children of one entry in a new order, then all of them
    h.reorder_children(a.root, false);
    h.verify_structure();
    h.check(h.sel_name == kids[2].entry.name, "the selection follows the entry after a reorder of the children");
    h.reorder_children(g, false);
    h.verify_structure();
    h.reorder_children(a.root, true);
    h.verify_structure();
    h.check(h.sel_name == kids[2].entry.name, "the selection follows the entry after reorder_all");
    h.verify_lookups(h.pool);
    h.check(!h.failed, "move_and_reorder");
}

private void test_show_and_hide_branches() {
    Harness h = new_harness();
    MBranch a = h.add_branch(10);
    MBranch b = h.add_branch(30);
    MBranch c = h.add_branch(20);
    MNode ga = h.add(a, a.root, new TestGroup(0));
    h.add(a, ga, new TestLeaf(1));
    MNode lb = h.add(b, b.root, new TestLeaf(1));
    MNode lc = h.add(c, c.root, new TestLeaf(1));
    h.verify_structure();
    h.select(lc);

    h.set_branch_shown(c, false);          // middle root
    h.verify_structure();
    h.check(h.tree.get_model().iter_n_children(null) == 2, "two roots left");
    h.set_branch_shown(a, false);          // first root
    h.verify_structure();
    h.set_branch_shown(c, true);           // comes back between the others, with its content
    h.verify_structure();
    h.set_branch_shown(a, true);           // comes back first
    h.verify_structure();
    h.check(h.path_of.get(a.root.entry.name) == "0" && h.path_of.get(c.root.entry.name) == "1"
        && h.path_of.get(b.root.entry.name) == "2", "roots are in position order after showing");
    h.verify_lookups(h.pool);

    // entries added while the branch is shown again
    h.add(c, c.root, new TestLeaf(0));
    h.add(a, ga, new TestLeaf(0));
    h.select(lb);
    h.set_branch_shown(b, false);          // the selected entry goes with it
    h.verify_structure();
    h.set_branch_shown(b, true);
    h.verify_structure();
    verify_all(h);

    // a branch that has no entries is hidden and shown by the branch itself
    MBranch e = h.add_branch(5, Sidebar.Branch.Options.HIDE_IF_EMPTY);
    h.verify_structure();
    h.check(h.tree.get_model().iter_n_children(null) == 3, "an empty branch with HIDE_IF_EMPTY has no row");
    MNode le = h.add(e, e.root, new TestLeaf(1));
    h.verify_structure();
    h.check(h.path_of.get(e.root.entry.name) == "0", "the branch shows itself in front");
    h.select(le);
    h.remove(le);
    h.verify_structure();
    h.check(h.tree.get_model().iter_n_children(null) == 3, "the branch hides itself again");
    h.check(!h.failed, "show_and_hide_branches");
}

private void test_prune_branch() {
    Harness h = new_harness();
    MBranch a = h.add_branch(10);
    MBranch b = h.add_branch(20);
    MNode ga = h.add(a, a.root, new TestGroup(0));
    MNode la = h.add(a, ga, new TestLeaf(1));
    MNode lb = h.add(b, b.root, new TestLeaf(1));
    h.verify_structure();
    h.select(la);

    h.prune_branch(a);
    h.verify_structure();
    h.check(la.entry.pruned_count == 1 && ga.entry.pruned_count == 1 && a.root.entry.pruned_count == 1,
        "the entries of a pruned branch are pruned");
    h.check_unknown(la.entry);
    h.verify_lookups(h.pool);

    // a branch that is hidden can be pruned, and a pruned branch can be grafted again
    h.set_branch_shown(b, false);
    h.prune_branch(b);
    h.verify_structure();
    h.check(lb.entry.pruned_count == 1, "the leaf of the hidden branch was pruned when it was hidden");
    h.regraft(b);
    h.regraft(a);
    h.verify_structure();
    h.check(h.tree.get_model().iter_n_children(null) == 1, "the branch that was hidden is still hidden");
    h.set_branch_shown(b, true);
    h.verify_structure();
    h.check(h.path_of.get(a.root.entry.name) == "0" && h.path_of.get(b.root.entry.name) == "1",
        "grafted again in position order");
    verify_all(h);
    h.check(!h.failed, "prune_branch");
}

private void test_changes_and_lookups() {
    Harness h = new_harness();
    MBranch a = h.add_branch(0);
    MBranch b = h.add_branch(1);
    MNode g = h.add(a, a.root, new TestGroup(0));
    for (int i = 0; i < 4; i++)
        h.add(a, g, new TestLeaf(i));
    for (int i = 0; i < 3; i++)
        h.add(b, b.root, new TestLeaf(i));
    h.verify_structure();

    // one entry changes, and only its own row
    MNode one = h.by_name.get(g.sorted_kids()[2].entry.name);
    one.entry.set_tooltip("a & b <c>");
    h.verify_structure();
    one.entry.set_icon(null);
    h.verify_structure();
    one.entry.set_icon("folder");
    one.entry.set_tooltip(null);
    one.entry.set_emphasized(true);
    h.verify_structure();
    h.rename(one, "renamed & <odd>");
    h.verify_structure();
    g.entry.set_emphasized(true);
    g.entry.set_icon("folder-open");
    a.root.entry.set_tooltip("root tip");
    h.verify_structure();
    h.verify_changes(h.pool);

    // expand_to_entry opens the root of an entry two levels down, and no other
    MNode deep = g.sorted_kids()[0];
    h.check(h.tree.expand_to_entry(deep.entry), "expand_to_entry");
    h.check(h.tree.is_row_expanded(new Gtk.TreePath.from_string("0")), "the root is open");
    h.check(!h.tree.is_row_expanded(new Gtk.TreePath.from_string("1")), "the other root is closed");
    MNode other = b.root.sorted_kids()[1];
    h.check(h.tree.expand_to_entry(other.entry), "expand_to_entry");
    h.check(h.tree.is_row_expanded(new Gtk.TreePath.from_string("1")), "the second root is open now");
    h.check(h.tree.scroll_to_entry(other.entry), "scroll_to_entry");
    h.tree.expand_to_first_child(a.root.entry);
    verify_all(h);
    h.check(!h.failed, "changes_and_lookups");
}

// ---------------------------------------------------------------------------------------------
// The larger case: many entries added in a mixed order, then a random sequence of operations,
// with the tree compared with the model every 100 operations.

private int env_int(string name, int fallback) {
    string? v = Environment.get_variable(name);

    return (v != null && v != "") ? int.parse(v) : fallback;
}

private void test_random() {
    int seed = env_int("SIDEBAR_TEST_SEED", 12345);
    int entries = env_int("SIDEBAR_TEST_ENTRIES", 20000);
    int operations = env_int("SIDEBAR_TEST_OPERATIONS", 2000);
    stderr.printf("random case: seed %d, %d entries, %d operations\n", seed, entries, operations);

    Harness h = new_harness(true, seed);
    Sidebar.Branch.Options[] options = {
        Sidebar.Branch.Options.NONE, Sidebar.Branch.Options.AUTO_OPEN_ON_NEW_CHILD,
        Sidebar.Branch.Options.NONE, Sidebar.Branch.Options.HIDE_IF_EMPTY,
        Sidebar.Branch.Options.NONE, Sidebar.Branch.Options.NONE,
        Sidebar.Branch.Options.HIDE_IF_EMPTY | Sidebar.Branch.Options.AUTO_OPEN_ON_NEW_CHILD,
        Sidebar.Branch.Options.NONE
    };
    // positions are not in the order of creation
    int[] positions = { 40, 10, 70, 20, 60, 30, 5, 50 };
    for (int i = 0; i < options.length; i++)
        h.add_branch(positions[i], options[i]);
    MBranch first = h.mbranches[0];
    MBranch second = h.mbranches[1];
    MBranch third = h.mbranches[2];
    // the branches that hide themselves when empty are shown by their first entry
    foreach (MBranch mb in h.mbranches) {
        if (mb.hide_if_empty)
            h.add(mb, mb.root, new TestLeaf(0));
    }

    // 20000 entries in a mixed order: groups below the roots, below the groups, below leaves
    int64 start = get_monotonic_time();
    int added = 0;
    while (added < entries && !h.failed) {
        MBranch mb = h.mbranches[(int) h.rng.int_range(0, h.mbranches.size)];
        MNode parent;
        int roll = (int) h.rng.int_range(0, 100);
        if (roll < 3 || mb.root.kids.size == 0) {
            parent = mb.root;
        } else {
            parent = h.pick_parent(mb);
        }
        TestBase entry;
        if (roll < 6)
            entry = new TestGroup((int) h.rng.int_range(0, 100000));
        else
            entry = new TestLeaf((int) h.rng.int_range(0, 100000));
        h.add(mb, parent, entry);
        added++;
        if (added % 5000 == 0)
            h.verify_structure();
    }
    stderr.printf("added %d entries in %.2f s\n", added, (get_monotonic_time() - start) / 1e6);
    h.verify_structure();
    h.verify_lookups(h.sample(300));
    h.check(!h.failed, "after the first %d entries".printf(entries));

    int[] counts = new int[16];
    int next_checkpoint = 100;
    start = get_monotonic_time();
    int executed = 0;
    int attempts = 0;
    for (int op = 1; executed < operations && attempts < 6 * operations && !h.failed; op++) {
        attempts++;
        executed = 0;
        foreach (int c in counts)
            executed += c;
        int roll = (int) h.rng.int_range(0, 100);
        MBranch? mb = h.pick_branch();
        if (mb == null)
            continue;
        if (roll < 22) {
            counts[0]++;
            h.add(mb, h.pick_parent(mb), new TestLeaf((int) h.rng.int_range(0, 100000)));
        } else if (roll < 26) {
            counts[1]++;
            h.add(mb, h.pick_parent(mb), new TestGroup((int) h.rng.int_range(0, 100000)));
        } else if (roll < 36) {
            // mostly entries without children, sometimes a whole subtree
            MNode? n = h.pick(mb, false, h.rng.int_range(0, 10) != 0);
            if (n != null) {
                counts[2]++;
                h.remove(n);
            }
        } else if (roll < 48) {
            MNode? n = h.pick(mb, false, true);
            MNode p = h.pick_parent(mb);
            if (n != null && p != n.parent && p != n && !h.is_below(p, n)) {
                counts[3]++;
                h.last_op = "operation %d: reparent %s to %s (selected %s)".printf(op, n.entry.name, p.entry.name, h.sel_name ?? "none");
                if (h.sel_name == null || h.rng.int_range(0, 2) == 0) {
                    MNode? s = h.pick(mb, true, false);
                    if (s != null)
                        h.select((h.rng.int_range(0, 2) == 0 && n.is_leaf()) ? n : s);
                }
                if (h.sel_name != null)
                    h.reparent(n, p);
            }
        } else if (roll < 58) {
            MNode? n = h.pick(mb, false, false);
            if (n != null) {
                counts[4]++;
                h.set_order(n, (int) h.rng.int_range(0, 100000));
            }
        } else if (roll < 63) {
            MNode p = h.pick_parent(mb);
            counts[5]++;
            h.reorder_children(p, h.rng.int_range(0, 8) == 0);
        } else if (roll < 75) {
            counts[6]++;
            h.verify_changes(h.sample(5));
        } else if (roll < 87) {
            MNode? n = h.pick(mb, true, false);
            if (n != null) {
                counts[7]++;
                h.select(n);
            }
        } else if (roll < 93) {
            counts[8]++;
            h.verify_lookups(h.sample(5));
        } else if (roll < 97) {
            // hide and show: only branches that do not hide themselves
            MBranch? m = h.pick_branch(false);
            if (m != null && m.in_tree && m.shown && h.rng.int_range(0, 3) != 0) {
                // look for a branch that is hidden, to show it
                foreach (MBranch other in h.mbranches) {
                    if (other.in_tree && !other.shown && !other.hide_if_empty) {
                        m = other;
                        break;
                    }
                }
            }
            if (m != null && m.in_tree && !m.hide_if_empty) {
                counts[9]++;
                h.set_branch_shown(m, !m.shown);
            }
        } else {
            MBranch? m = h.pick_branch(false);
            if (m != null && m != first && m != second && m != third) {
                counts[10]++;
                if (m.in_tree)
                    h.prune_branch(m);
                else
                    h.regraft(m);
            }
        }
        if (executed >= next_checkpoint) {
            next_checkpoint += 100;
            if (h.verify_structure())
                h.verify_lookups(h.sample(40));
        }
    }
    executed = 0;
    foreach (int c in counts)
        executed += c;
    h.check(executed >= operations, "only %d of %d operations could be run".printf(executed, operations));
    stderr.printf("%d operations in %.2f s: add %d, add group %d, remove %d, reparent %d, reorder %d, "
        + "reorder children %d, change %d, select %d, lookups %d, show/hide %d, prune/graft %d\n",
        executed, (get_monotonic_time() - start) / 1e6, counts[0], counts[1], counts[2], counts[3],
        counts[4], counts[5], counts[6], counts[7], counts[8], counts[9], counts[10]);

    // everything: the structure, and every entry through the tree
    h.verify_structure();
    h.verify_lookups(h.pool);
    h.verify_structure();
    foreach (MNode n in h.pool) {
        TestBase e = n.entry;
        int expected = n.branch.visible() ? 1 : 0;
        h.check(e.grafted_count - e.pruned_count == expected, "%s was grafted %d and pruned %d times, visible: %s"
            .printf(e.name, e.grafted_count, e.pruned_count, n.branch.visible().to_string()));
    }
    h.check(!h.failed, "random case");
}

private int main(string[] args) {
    Test.init(ref args);
    if (!Gtk.init_check()) {
        stderr.printf("no display, skipping\n");

        return 77;
    }

    Test.add_func("/sidebar/tree/add_branch_and_children", test_add_branch_and_children);
    Test.add_func("/sidebar/tree/graft_before_finish", test_graft_before_finish);
    Test.add_func("/sidebar/tree/add_positions", test_add_positions);
    Test.add_func("/sidebar/tree/auto_open_on_new_child", test_auto_open_on_new_child);
    Test.add_func("/sidebar/tree/remove", test_remove);
    Test.add_func("/sidebar/tree/reparent", test_reparent);
    Test.add_func("/sidebar/tree/reparent_without_selection", test_reparent_without_selection);
    Test.add_func("/sidebar/tree/reparent_to_same_parent", test_reparent_to_same_parent);
    Test.add_func("/sidebar/tree/move_and_reorder", test_move_and_reorder);
    Test.add_func("/sidebar/tree/show_and_hide_branches", test_show_and_hide_branches);
    Test.add_func("/sidebar/tree/prune_branch", test_prune_branch);
    Test.add_func("/sidebar/tree/changes_and_lookups", test_changes_and_lookups);
    Test.add_func("/sidebar/tree/random", test_random);

    return Test.run();
}
