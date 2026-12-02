# Test of Sidebar.Tree (the iterator change)

The test is `test/sidebar/SidebarTree-Test.vala` (with `test/sidebar/stubs.vala` and links to `src/sidebar/{Tree,Branch,Entry,common}.vala`), run by `meson test sidebar-tree`. Every claim below is marked MEASURED (run), READ (from the code) or GUESS.

## What it does

A real `Sidebar.Tree` (a `Gtk.TreeView` on its `Gtk.TreeStore`), real `Sidebar.Branch` objects and fake entries (selectable leaves and non-selectable groups, renameable and emphasizable). `stubs.vala` stands in for the parts of the application that `Tree.vala` names (`Page`, `AppWindow`, `Resources` and so on). The test keeps its own model of the expected tree (plain Gee lists, sorted with the same comparator) and compares it with the rows of the tree view model: position, name markup, tooltip, icon, and the paths. The wrapper of an entry is private to the tree, so it is checked through what uses it: the tree writes through it (rename, tooltip, icon, emphasis), inserts relative to it (add before the next sibling, under the parent, move_after, reparent) and selects through it (`place_cursor`, `is_selected`, `expand_to_entry`, `scroll_to_entry`; the `entry_selected` and `selected_entry_removed` signals). The test needs a display and runs under `xvfb-run` (skipped with exit 77 where there is no display).

Cases (all MEASURED to pass on both versions of `Tree.vala`, see below):

- `add_branch_and_children`: roots in position order, nested groups, every entry grafted once.
- `graft_before_finish`: branches filled before the tree has a model, then `finish()`, with the start-up expand options.
- `add_positions`: first, last, middle, equal order, into an empty group.
- `auto_open_on_new_child`.
- `remove`: first, middle and last child, selected or not, a group with a selected child, `selected_entry_removed`, `pruned`, lookups of a removed entry (the warning is expected).
- `reparent`: another entry selected, the selected entry (it follows the entry and `entry_selected` fires), first/last place, an empty group, below a leaf, back.
- `reparent_without_selection`: see Findings.
- `move_and_reorder`: `move_after` to the first, last and middle place, unchanged position, within a group, the selected entry moves; `children_reordered` for one entry and for everything.
- `show_and_hide_branches`: `on_show_branch`, `associate_branch` and `disassociate_branch` at the first, middle and last root, `HIDE_IF_EMPTY`.
- `prune_branch`: prune a shown and a hidden branch, graft again.
- `changes_and_lookups`: name, tooltip, icon, emphasis (escaping, null), `expand_to_entry` opens only the right root, `scroll_to_entry`, `expand_to_first_child`.
- `random`: 20000 entries added in a mixed order (random parent, random order key, groups and leaves, 8 branches in a non-creation position order), then 2000 random draws of operations (about 1900 are executed with the default seed) (add, add group, remove of a leaf or a subtree, reparent with and without the entry selected, reorder, reorder children or all, change, select, lookups, hide and show, prune and graft of a branch). The structure is compared with the model every 100 operations (plus lookups of a sample), and at the end every entry is looked up through the tree. Seed, entries and operations: `SIDEBAR_TEST_SEED`, `SIDEBAR_TEST_ENTRIES`, `SIDEBAR_TEST_OPERATIONS`.

## Results

MEASURED in the benchmark image (shotwell-bench:p8), the whole suite through `build-aux/bench/build.sh --test` (the script is not on `joe/sidebar-iters`; it was run from the `joe/composite` checkout with the path of this worktree as SOURCE):

| Tree.vala | whole suite | sidebar-tree | random case (default seed 12345) |
| --- | --- | --- | --- |
| new (`joe/sidebar-iters`) | 5 of 5 OK | OK, 12 s | 20000 adds 0.3 s, operations 10.6 s |
| old (`upstream/master`) | 5 of 5 OK | OK, 100.6 s | 20000 adds 2.3 s, operations 97.3 s |

(The times of the random case are from the direct valac run under xvfb, the 12 s and 100.6 s from meson.) 

The random loop counts executed operations and runs until 2000 have been executed (at most 6 times as many draws), and fails if it cannot. MEASURED, direct valac run under xvfb, one container per batch, under the lock. Every run executed 2001 operations (the checkpoint rounding) and passed:

| Seed | new: operations executed, time | old: operations executed, time |
| --- | --- | --- |
| 1 | 2001, 20.8 s | 2001, 298.2 s |
| 2 | 2001, 20.3 s | not run |
| 3 | 2001, 15.2 s | 2001, 181.3 s (earlier run, same test) |
| 12345 | 2001, 18.8 s | 2001, 207.3 s |

Executed per kind, seed 12345 on both versions: add 460, add group 78, remove 214, reparent 239, reorder 204, reorder children 111, change 248, select 224, lookups 124, show/hide 58, prune/graft 41. The whole-suite meson runs in the table above were made with the earlier loop (about 1900 executed operations with seed 12345); the tree behaviour and the test cases are the same.

## Mutations of the new Tree.vala (not committed)

Each one was compiled in place of `src/sidebar/Tree.vala` and run with the whole test (MEASURED, valac in the benchmark image, same sources as the meson build). Every one fails the test. Rerun against the fixed loop (MEASURED, valac in the benchmark image): m1 and m4 abort in `reparent` after `remove` passed; m2 fails `move_and_reorder`; m3 and m5 fail the first test; m6 fails `reparent`; m7 aborts in `remove`. The results in the table are the same as before the loop fix.

| Mutation | What it breaks | Result (MEASURED) |
| --- | --- | --- |
| m1-stale-after-reparent | the new wrapper after a reparent keeps the iterator of the removed row | fails: abort in `gtk_tree_store_get_path` in `reparent` |
| m2-wrong-row-in-move | `move_after` uses the iterator of the next sibling | fails: wrong rows in `move_and_reorder` |
| m3-wrapper-for-parent-row | a wrapper is made with the iterator of its parent row (below depth 1) | fails in the first test (`add_branch_and_children`: nothing selectable, `place_cursor` selects no row) |
| m4-iterator-kept-after-removal | after a reparent the old wrapper (stale iterator) is kept | fails: abort in `reparent` |
| m5-root-wrapper-wrong-iter | the root wrapper gets the iterator of the first root | fails in the first test (children land below the wrong root) |
| m6-tooltip-writes-parent | a tooltip change writes to the parent row | fails in `reparent` (verify_changes) |
| m7-removal-removes-next-row | removal removes the row after the wrong one (iterator of the next sibling) | fails in `remove` (wrong rows, then abort) |

Two of them (m1, m4) fail by an abort of GTK, not by a message of the test; the test still reports a failed test.

Diffs against `joe/sidebar-iters`:

#### m1-stale-after-reparent

```diff
@@ -584,7 +584,7 @@
         bool removed = entry_map.unset(entry);
         assert(removed);
         
-        EntryWrapper new_wrapper = new EntryWrapper(store, entry, new_iter);
+        EntryWrapper new_wrapper = new EntryWrapper(store, entry, current_wrapper.get_iter());
         entry_map.set(entry, new_wrapper);
         
         store.set(new_iter, Columns.NAME, get_name_for_entry(entry));
```

#### m2-wrong-row-in-move

```diff
@@ -736,6 +736,9 @@
         }
         
         Gtk.TreeIter entry_iter = wrapper.get_iter();
+        Sidebar.Entry? nxt = branch.get_next_sibling(entry);
+        if (nxt != null)
+            prev_iter = get_wrapper(nxt).get_iter();
         store.move_after(ref entry_iter, prev_iter);
     }
```

#### m3-wrapper-for-parent-row

```diff
@@ -544,7 +544,11 @@
     }
     
     private void associate_entry(Gtk.TreeIter assoc_iter, Sidebar.Entry entry) {
-        associate_wrapper(assoc_iter, new EntryWrapper(store, entry, assoc_iter));
+        Gtk.TreeIter wrong = assoc_iter;
+        if (store.iter_parent(out wrong, assoc_iter) && store.iter_depth(wrong) > 0)
+            associate_wrapper(assoc_iter, new EntryWrapper(store, entry, wrong));
+        else
+            associate_wrapper(assoc_iter, new EntryWrapper(store, entry, assoc_iter));
     }
     
     private void associate_wrapper(Gtk.TreeIter assoc_iter, EntryWrapper wrapper) {
```

#### m4-iterator-kept-after-removal

```diff
@@ -770,7 +770,11 @@
         Gtk.TreeIter new_iter;
         store.insert_after(out new_iter, parent_wrapper.get_iter(), prev_iter);
         
-        EntryWrapper new_wrapper = reparent_wrapper(new_iter, wrapper);
+        EntryWrapper new_wrapper = wrapper;
+        store.set(new_iter, Columns.NAME, get_name_for_entry(entry));
+        store.set(new_iter, Columns.TOOLTIP, guarded_markup_escape_text(entry.get_sidebar_tooltip()));
+        store.set(new_iter, Columns.WRAPPER, wrapper);
+        load_entry_icons(new_iter);
         
         if (selected) {
             expand_to_entry(new_wrapper.entry);
```

#### m5-root-wrapper-wrong-iter

```diff
@@ -521,7 +521,7 @@
             store.append(out insertion_iter, null);
         
         associate_wrapper(insertion_iter,
-            new RootWrapper(store, branch.get_root(), insertion_iter, position));
+            new RootWrapper(store, branch.get_root(), (store.get_iter_first(out iter) ? iter : insertion_iter), position));
         
         // mirror the branch's initial contents from below the root down, let the signals handle
         // future work
```

#### m6-tooltip-writes-parent

```diff
@@ -807,7 +807,11 @@
         EntryWrapper? wrapper = get_wrapper(entry);
         assert(wrapper != null);
         
-        store.set(wrapper.get_iter(), Columns.TOOLTIP, guarded_markup_escape_text(tooltip));
+        Gtk.TreeIter ti = wrapper.get_iter();
+        Gtk.TreeIter pi;
+        if (store.iter_parent(out pi, ti))
+            ti = pi;
+        store.set(ti, Columns.TOOLTIP, guarded_markup_escape_text(tooltip));
     }
     
     private void on_sidebar_icon_changed(Sidebar.Entry entry, string? icon_name) {
```

#### m7-move-uses-iter-copy-before-removal

```diff
@@ -657,6 +657,9 @@
             return;
         
         Gtk.TreeIter iter = wrapper.get_iter();
+        Gtk.TreeIter sibling = iter;
+        if (store.iter_next(ref sibling))
+            iter = sibling;
         store.remove(ref iter);
         
         if (selected_wrapper == wrapper)
```

## Findings about Tree.vala (not changed, as agreed)

1. READ and MEASURED: `on_branch_entry_reparented` calls `get_current_path().compare(...)`. With nothing selected `get_current_path()` is null; GTK logs a critical (`gtk_tree_path_compare: assertion 'a != NULL' failed`), returns 0, and the tree takes it as "selected": the entry is selected after the reparent. Same on the old and new code. The test `reparent_without_selection` expects that critical.
2. MEASURED: reparenting an entry that has children removes the rows of the children from the store (`store.remove`) but their wrappers stay in `entry_map`. Old code: a later `place_cursor` of a child hits `gtk_tree_view_expand_to_path: assertion 'path != NULL'` (a critical). New code: `gtk_tree_store_get_path` on the stale iterator hits a GLib error (`G_NODE (iter->user_data)->parent != NULL`), which aborts the program. So for this case the new code turns a critical into an abort. READ: `Branch.reparent()` has no caller in `src/` (grep), so the application does not reach this case. It is not in the test suite because it aborts.
3. READ: `on_show_branch(false)` and `prune` of a branch emit no `selected_entry_removed` for a selected child (only the root is checked). Same on both; the test asserts that no signal fires.
4. MEASURED: `expand_to_entry` of a row three levels deep opens only the first ancestor, because `on_toggle_row` lets one toggle through after `expander_called_manually` is set (READ). The test therefore opens ancestors with `toggle_branch_expansion` before selecting. Opening a selectable row that way also selects it.

## Not covered: checklist for the manual check

The test has no real window, no pointer and no keyboard, and the tree view is not realized. Check by hand in the application (a library with some events, tags, folders and a saved search):

1. Drag and drop: drag photos onto an event, a tag, a saved search, a folder, the trash; drag a tag onto another tag (reparent in the tag tree). Expect the drop target to highlight and the drop to be accepted. (`on_drop` uses `get_dest_row_at_pos` and `get_wrapper_at_path`; the path of the wrapper is not used there.) Drag an entry of the sidebar itself (`EntryWrapper` as drag source).
2. Click selection: click an event, a tag, a folder; the page changes and the row stays highlighted. Click a selected row again (no single-click edit), click a different renameable row once (it can be edited).
3. Context menus: right-click on a row and on empty space; the menu belongs to the row that was clicked.
4. Rename in place (F2 or the menu) of an event and a tag, and cancel; rename of a tag moves it in the sorted list; the new name shows on the right row.
5. Delete key on a tag or saved search (`destroy_path`), and on a selected entry: the neighbour row is selected or nothing; the page closes.
6. Keyboard: Return toggles expansion, arrows move the cursor, type-ahead is off.
7. Add many events at once (import a folder with many dates): the sidebar fills, the Events subtree is in date order, rows open and scroll to the new event if the branch is set to open on a new child.
8. Start-up: the branches that expand to the first child and the open groupings are expanded at start; the last selected page is selected.
9. Create a tag, a nested tag and a saved search; delete them; hide and show a branch (Cameras with no camera, Folders and Tags with none) and check the position of the branch among the roots.
10. Scrolling: `scroll_to_entry` after `place_cursor` of an entry far down the list, in a real window (the test cannot see the scroll position).
11. Cursor row and expanders with a realized view: expand and collapse rows with many children while an entry is added to them.
12. Tooltips, icons and bold (emphasized) rows show on the right rows after changes while the list is long (a stale iterator would write to another row).

## Rerun

```
# in the benchmark image, with the lock of the other benchmarks (see docs in the repository for the wrapper)
SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME PATH_TO_WORKTREE
# the old code: put the old file in place, run, restore
git show upstream/master:src/sidebar/Tree.vala > src/sidebar/Tree.vala   # then: git checkout src/sidebar/Tree.vala
# only the test, in a build directory with a display
xvfb-run -a ./test/sidebar-tree-test
SIDEBAR_TEST_SEED=7 SIDEBAR_TEST_ENTRIES=2000 SIDEBAR_TEST_OPERATIONS=500 xvfb-run -a ./test/sidebar-tree-test -p /sidebar/tree/random
```
