# Goal: a test of the sidebar tree that shows the iterator change is safe

For the engineer (or agent) who carries this out. Read this first. The change under test is `src/sidebar/Tree.vala` on the branch `joe/sidebar-iters` (draft fork PR 66, one commit, +16 -14): each `EntryWrapper` keeps the `Gtk.TreeIter` of its row instead of a `Gtk.TreeRowReference`, because the model updates every live row reference whenever a row is inserted, which made adding N events to the sidebar cost N times the number of rows. It was measured only headless (speed, no crash). Nobody has checked that the sidebar still behaves the same.

## The goal, in one paragraph

Write an automated test of `Sidebar.Tree` that exercises every operation that creates, moves, removes or looks up a wrapper, and that **passes on the code before the change (`upstream/master`'s `Tree.vala`) and on the code after it (`joe/sidebar-iters`)**. It has to catch a wrong iterator: a mutation of the changed code (for example a wrapper that keeps the iterator of the row before a reparent) must make it fail. Then the draft PR can leave draft, and the owner will check the sidebar by hand as well.

## Definition of done

Each line is checked by a command or a count, and the final report says which.

1. **A test executable in the repository** (`test/`, in `test/meson.build` like the other tests), run by `meson test`, that builds a `Sidebar.Tree` with a `Gtk.TreeStore` in a headless session (the benchmark image has weston and xvfb; the other tests of the repository that need a display show how) and fake `Sidebar.Branch` and `Sidebar.Entry` objects (small classes written for the test).
2. **It covers**, each with the expected path, name and selection checked after the operation: adding a branch and its children; adding an entry before and after a sibling, as the first and the last child; removing an entry and a branch; reparenting an entry (`on_branch_entry_reparented`, which removes the row and makes a new wrapper) with and without the entry selected; moving an entry among its siblings (`move_after`) and reordering the children of an entry (`on_branch_children_reordered`); hiding and showing a branch (`on_show_branch`, `associate_branch` and `disassociate_branch`); pruning; renaming an entry, changing its tooltip, icon and emphasis; the lookups (`get_wrapper`, `place_cursor`, `expand_to_entry`, `is_entry_selected`, the paths the wrapper gives); and a **larger case**: 20,000 entries added in a mixed order, then a random sequence of 2,000 operations from the list above, with the tree checked against an independent model of the expected tree (a plain Gee structure the test keeps) after every 100 operations.
3. **It passes on both versions.** Run it on `upstream/master`'s `src/sidebar/Tree.vala` (take the file from `upstream/master` into a copy of your worktree) and on `joe/sidebar-iters`, and put both results in the report. If it fails on the old code, that is a finding about the old code or about the test: say which, and do not change the test to hide it.
4. **It catches a wrong iterator.** Make at least three deliberate mutations of the new `Tree.vala` (a stale iterator after a reparent, an iterator kept after a removal, a wrapper created with the wrong row) and show that the test fails on each. Put the mutations in the report as diffs; do not commit them.
5. **Drag and drop, selection by the user and the real widgets** are out of reach of a headless unit test: list in the report what the test does not cover, as a checklist for the manual check by the owner (what to click, what to expect).
6. **The unit tests of the whole application still pass** in the benchmark image (`build-aux/bench/build.sh --test`).
7. **Report** in `docs/sidebar-tree-test-notes.md` (on your branch): what the test covers, the results of items 3 and 4, what it does not cover, and the commands to rerun.

## The work, in this order

1. Read `src/sidebar/Tree.vala`, `src/sidebar/Branch.vala`, `src/sidebar/Entry.vala` and how another test builds a GTK object headless. Write down which functions create or use a wrapper.
2. The fake entries and branches and the harness (item 1), and the simple cases. Run on the old `Tree.vala` first: the test has to describe how the tree behaves today.
3. The remaining operations, then the larger random case with a model.
4. The two runs (item 3), the mutations (item 4), the whole test suite (item 6).
5. Report (item 7).

## Decisions that are the owner's, not yours

- Any change of the behaviour of `Tree.vala` itself. If the test finds a bug in the old or the new code, **report it with the case that shows it**; do not fix it in this task.
- Any change of a file other than the test, `test/meson.build` and the notes.
- Anything outward that is not a normal push of your branch to the fork `origin`: **no pull request, issue or comment until the owner says so**; no force-push.

## How to work

- Start from `joe/sidebar-iters` in a worktree of your own: `git worktree add ../shotwell-sidebar-test -b joe/sidebar-iters-tests joe/sidebar-iters` (from `~/scratch/shotwell`). Do not use any other checkout; other agents work in them.
- **The machine is shared.** Take `/tmp/shotwell-bench.lock` around every build and every test run (`flock`, or Python's `fcntl.flock` where there is no `flock`, as on a Mac; `docs/import-measurements/run-startup.sh` shows a version). Build and test in the benchmark image: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME PATH` from a checkout that has `build-aux/bench` (your worktree has it).
- Commit only files you changed, by name (never `git add -A`: there are untracked files in some checkouts). One logical change per commit, each building and passing; a comment in code describes the code as it is, with no history.
- A claim is **measured**, **read from the code**, or a **guess**, and says which.
- Commits are as the personal identity already set in the repository (`joseph.bylund@gmail.com`; see `CLAUDE.local.md`); GitHub is `jbylund`; never `gh auth switch`. Push your branch to `origin` when it is done; nothing else outward.

## Stop conditions

Stop and ask the owner when: the test fails on the old code and you cannot say why from the code; you cannot build a `Sidebar.Tree` headless in the unit test image at all (say what you tried); or a mutation of item 4 does not make the test fail and you cannot make a case that does. The goal is a test that would have told us if the iterator change broke the sidebar.
