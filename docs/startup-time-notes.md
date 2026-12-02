# Start-up time against the size of the library (running notes, started 2026-12-01)

What it is: seconds from the start of the process to the start of the benchmark import (`import_start_s` in the JSON of `p8.sh`): the library is read from the database, the window, the sidebar and the pages are built, the application settles. Headless (weston), no thumbnails of the seeded photos, database on the container's file system, monitor on. Not an import cost, but it is what a user with a large library waits for at every launch. Related: `library-size-profile-notes.md` (import against library size), `library-size-handoff.md`, `page-switch-profile-notes.md` (the cost of switching pages with 60,000 photos).

## Where it stands (2026-12-02, end of day; the sections below are the history, newest last)

`import_start_s` at 1,000,000 photos, monitor on, medians of 3 (snapshots made by upstream unless said):

| Build | Seconds | What it adds |
|---|---:|---|
| Upstream master 50284cf0 | 38.0 | |
| Upstream + PR 66 + the seven sorting commits (`joe/startup/base`) | 19.1 | the baseline of the three channels |
| `joe/startup/all` (three channels) | 10.5 | folders by path, collections and views, objects: -44%, fingerprint identical |
| `joe/composite-v2` (PR 70), upstream snapshot | 10.3 to 10.8 | v2 import, TieredList (+1 to 5% at start-up), the rest; includes a one-time schema upgrade (about 0.5 s) |
| `joe/composite-v2`, snapshot made by itself (`cv2t-*`) | **9.1 to 9.2** (500,000: 4.4 to 4.5; 100,000: 0.93 to 0.98) | steady state; the window is shown at about 7.0 s of it |

What was done today: three channels (folders by path, views of the collections, the objects and their maps) and the combination (-44%); PRs 66 to 69 (the start-up changes as four draft PRs on the fork) and 70 (the composite); the profiles of the combination and of the composite (below); the cause and the fix of a hang (parallel registration of fundamental types, `TypeRegistration`; on `joe/import-v2` as d9c540c2 and on the composite). What is not done and is described in the last section: the next pass, `startup-goal-2.md`.

Corrections to what is written below: the schema upgrade (5% of the window on an upstream snapshot) is not part of steady state; the empty search filter is 2.5% on the composite, not 10.6%; the "Next" list of 2026-12-01 is superseded by the candidates of the steady-state profile.

## Measurements (medians, seeded libraries; the number of photos is the library when the application starts, about 3,000 more than the size in the name after the first test import, which is the same for every build)

| Photos | Upstream 50284cf0 | Old import | v2 (PR 64, before the sidebar change) | v2 with the sidebar change |
|---:|---:|---:|---:|---:|
| 0 | 0.1 s | 0.1 s | 0.1 s | 0.1 s |
| 10,000 | 0.4 s | 0.4 s | 0.4 s | not run |
| 30,000 | 1.7 s | 1.5 s | 1.5 s | not run |
| 60,000 | 4.1 s | 3.9 s | 3.6 s | not run |
| 100,000 | 9.4 s | 7.8 s | 7.4 s | **1.7 s** |
| 500,000 | not run | not run | not run | 8.7 s |
| 1,000,000 | not run | not run | not run | 18.3 s |

3 runs for each cell except the last column (6 to 12). The sources are the `import_start_s` of the runs of 2026-12-01 (`import-measurements/library-size-2026-12-01/`).

## What it shows

- **Quadratic before, linear after.** Before the sidebar change the start-up of every build grows faster than the library (0.4, 1.5, 3.6, 7.4 s at 10,000, 30,000, 60,000, 100,000 photos). With the change it is 1.7 s at 100,000 and then 8.7 s and 18.3 s at 500,000 and 1,000,000: about 17 to 18 microseconds per photo, a straight line. The mechanism is the same as in the import: the sidebar builds one row per event and branch entry when the window is made, and each row inserted made the model update every row reference. The 100,000 photo start-up is 4 times faster on the same data; upstream has the same cost (9.4 s) and would gain the same (PR 66).
- **What is left is linear:** about 18 s at 1,000,000 photos, 8.6 s at 500,000. Where it goes is in the profile of the start-up window below (the first profile, of the whole process, mixed in the import and is replaced by it).

## Not known

- Answered in the profile of the start-up window below: reading the rows is under 2%, the derived structures (views, the folders branch, the maps, the events) are most of it. Open: the 20% of samples without a symbol, and the cost of making the photo objects in C (estimated, not measured).
- Whether it is the same on a real library with thumbnails and a desktop session (the pages build more, not less).
- Whether the user sees the window before the 18 s are over (the benchmark measures until the library is ready, not until something is on the screen).
- The start-up of upstream at 500,000 and 1,000,000 photos, and of the old import (not run; extrapolating the quadratic would give minutes).

## Next (2026-12-01; the profile of the window is done)

1. **The folders branch** (16% to 18% of start-up, the largest single item): make it lazy or one pass. `folders_branch_on_media_contents_altered` processes the path of every photo at start (`g_canonicalize_filename`, hash lookups, a tree row per folder). The sidebar only needs the children of a folder when the user expands it, **but this is read from the profile and not from the code**: check first what else uses the branch (counts, selection, drag and drop, "show in folder") before making it lazy.
2. **The views of the pages:** `view_collection_monitor_source_collection` makes a `Thumbnail` per photo for each page; find which pages exist at launch and whether the others can wait until they are shown.
3. **Share the maps** that every view fills again (about 12% of start-up is hash table lookups).
4. Measure the floor that is only estimated: the time to make 1,000,000 photo objects from rows in C (a small program with the same fields), and the first screen only (rows for the newest page of photos).
5. Check the same start-up with PR 66 on upstream alone (`up-sb` against `up-base50284cf0`, 100,000 and 500,000 photos): the user-visible gain of the sidebar change is probably the start-up and not the import (7.4 s to 1.7 s at 100,000 photos for v2).
6. Check in a desktop session with thumbnails, and when the window appears (the benchmark ends at "library ready").

## Ideas, not justified by a profile yet (2026-12-01)

- **Lazy loading by date partition.** Start-up is about 18 microseconds per photo because every photo becomes an object in every collection and view. Loading the newest years first and the older ones when the user scrolls to them or searches could take the start-up of a large library from seconds to almost nothing. Tags, events, search, counts and the sidebar all assume that every photo is in memory, so this is a deep change; decide it after the profile of the start-up window shows which share is rows, objects, views and pages.
- **Partitioning in SQLite** (a table per year or `ATTACH`ed files): no native support; every query, id and relation of Shotwell assumes one `PhotoTable`. The database is 6% to 9% of the main thread of an import at 1,000,000 photos, of which the key compares are about 2%, so it would recover a few percent of the import. Not worth it for the import; for start-up the reads are better served by lazy loading than by the layout of the file.
- **Context for the import curve:** the seeded test uses 27 KB files, where the main thread is the limit (1,550 files/s at 1,000,000 photos). Real photos are limited earlier by the decode (about 600 files/s for JPEGs, about 130 for RAW), so a user at that library size sees the start-up and the responsiveness of the window, not the import rate. The size of real libraries is not measured here.

## Profile of the start-up window (2026-12-01; build `v2sb`, seeded libraries of 1,003,000 and 503,000 photos, main thread only, DWARF stacks, debug symbols)

The window is the time from the first sample to `import_start_s`: 8.6 s at 500,000 photos and 18.3 s at 1,000,000. The profile holds 2,780 and 6,101 samples (499 Hz), about 60% to 67% of the main thread's time of the window (the DWARF stacks lose samples), so shares are the order of the items. Each share is inclusive and the items nest, so they do not add up. Samples file: `import-measurements/library-size-2026-12-01/startup-window.1000000.script`.

| Item | 500,000 photos | 1,000,000 photos | What it is |
|---|---:|---:|---|
| `data_collection_real_add_many` | 21.7% | 21.2% | the photos added to the collections |
| `view_collection_monitor_source_collection` (with `view_collection_add_sources`, `view_collection_filter_altered_items`, `thumbnail_construct`) | 13.4% | 11.1% | each page makes a view of all the photos, one `Thumbnail` object each |
| `folders_branch_on_media_contents_altered` (with `folders_branch_add_entry`, the sidebar tree) | 17.6% | 16.1% | the folders branch of the sidebar processes every photo's path (`g_canonicalize_filename`, hash lookups) |
| `library_photo_init` (with `media_source_update_indexable_keywords` 2.0%) | 9.0% | 9.5% | making the photo object from a row |
| `g_hash_table_lookup` with `g_hash_table_lookup_node` and `g_str_hash` | about 12% | about 12% | the maps from id and from name to object |
| `event_construct`, `event_new`, `event_init`, `library_photo_source_collection_real_get_event_source_ids` | about 11% | about 9% | 18,000 to 36,000 events built and filled |
| `library_window_construct`, `library_main_page_construct` | about 8% | about 7% | the window and the first page |
| `sqlite3VdbeExec` | 1.7% | 1.7% | **reading the rows**: about 0.3 s |
| unattributed (`[unknown]` self) | 19.8% | 19.9% | code of libraries without debug symbols (Gee is the likely one) |

## The floor: what has to happen at start-up

Needed to show the first screen: read the rows that the first page shows, make those photo objects, show them. **Not needed at launch** for a library of 1,000,000 photos: a view and a `Thumbnail` object for every photo, the folders branch with every folder, the events branch with every event, the maps from every name.

Measured: reading all rows of the 451 MB database of 1,003,000 photos takes **0.7 s** for 8 columns iterated and 2.4 to 3.0 s for all columns into Python tuples (Python's object creation dominates; in C it is nearer the first). Not measured: making 1,000,000 photo objects in C, which I estimate at 1 to 2 s from the cost of a GObject with a few fields and a hash table entry. So **a floor for "everything in memory, no derived structures" is about 2 to 3 s against 18.3 s measured**, and the first screen alone is much less. The rest, about 85% of the 18 s, is derived structure: views, the folders branch, the events and the maps, all built from every photo before the window is shown.

## What this suggests (not tried; the order of work is in Next above)

1. Build the folders branch and the per-page views lazily or in one pass: they are the two largest items (16% and 11% to 21%) and nothing on the first screen needs them for photos that are not shown.
2. One hash lookup per photo into maps that are filled again by each view: share the maps.
3. Lazy by date partition (above) only after 1 and 2: it is the larger change.

## The harness (2026-12-02)

`docs/import-measurements/run-startup.sh` measures start-up alone (no import test, no fill): a snapshot of a seeded library is made once by one build and copied for each run. How to use it and its caveats: `../.agents.d/startup-measurement.md`. Snapshots made by upstream master (`up-base50284cf0`, 30 photos to an event): `up-100000`, `up-500000`, `up-1000000`, and `test50k` for a quick check.

First check, 50,000 photos, monitor on, two runs of each build from the same snapshot: upstream `import_start_s` 1.48 and 1.44 s; v2 with the sidebar change 0.94 and 0.93 s. The copy of the snapshot is 1.4 s and is not in those figures.

**Confound in the table above:** the figures of 2026-12-01 were measured on libraries that had also had test imports of 3,000 photos with scattered dates (about 1,000 new events each), so they have more events than a snapshot of the same size. The sidebar builds a row for each event, so the events change the start-up. Re-measure the table with the snapshots before using it as a baseline.

## Baseline from the snapshots (2026-12-02; supersedes the table above)

Each build starts on a copy of the same snapshot (made by upstream master, 30 photos to an event, 300 real imported photos and the rest seeded; `run-startup.sh`), monitor on, headless, `import_start_s` in seconds, 3 interleaved runs (the spread is within 0.1 s at 100,000 photos and within 1.1 s at 1,000,000 for upstream, within 0.3 s for v2). Raw lines: `import-measurements/startup-2026-12-02/baseline-lines.txt`.

| Photos | Upstream 50284cf0 | Upstream + sidebar change (PR 66) | v2 (`v2sb`) | v2, monitor off |
|---:|---:|---:|---:|---:|
| 100,000 | 2.83 s | 2.55 s | 1.82 s | not run |
| 500,000 | 16.2 s | 13.9 s | 9.07 s | 9.12 s |
| 1,000,000 | 38.0 s | 29.7 s | 18.9 s | 19.3 s |

Per photo, in microseconds: upstream 28, 32, 38 (it grows with the size); upstream + PR 66 26, 28, 30; v2 18, 18, 19 (a straight line).

- **The sidebar change alone is worth 10% at 100,000 photos, 14% at 500,000 and 22% at 1,000,000.** The "4 times" of the table above came from libraries with more events than a snapshot of that size has (see the confound there); on the clean snapshots the sidebar is one cost among several.
- **v2 is another 29% to 36% faster than upstream + PR 66** (1.82 against 2.55 s, 9.07 against 13.9 s, 18.9 against 29.7 s). v2 carries the work of the composite (the sorted list, the "do not sort a DataSet that is already in order" change, and others); which of them it is has not been measured. For upstream based work the baseline is **upstream + PR 66: 29.7 s at 1,000,000 photos**.
- **The monitor is not a factor in start-up:** v2 with the monitor off is 9.12 s and 19.3 s, the same as with it on (9.07 and 18.9 s; the difference is under 2%).
- The floor estimated above is 2 to 3 s for 1,000,000 photos with every photo in memory and nothing derived; upstream is 13 to 19 times that, v2 6 to 9 times.

## Where v2's start-up gain over upstream comes from (2026-12-02)

Same snapshots, monitor on, 3 runs each, medians of `import_start_s` in seconds. Raw lines: `import-measurements/startup-2026-12-02/attribution-lines.txt`.

| Build | 500,000 photos | 1,000,000 photos |
|---|---:|---:|
| Upstream master | 16.2 | 38.0 |
| Upstream + PR 60 only (`up-sortadd`: the sorted list's batch insert) | 16.2 | 37.7 |
| Upstream + PR 66 only (the sidebar) | 13.9 | 29.7 |
| Upstream + the seven sorting and comparing commits (`up-g1`) | 11.7 | 26.6 |
| `joe/composite` (upstream + all 52 commits of the open performance branches, without PR 66 and without v2) | 10.7 | 26.0 |
| v2 with PR 66 (`v2sb`) | 9.07 | 18.9 |

`up-g1` is upstream master with, in this order: `search: Refresh the view only when the filter changed`, `Thumbnail: Keep the collation key of the file name`, `MediaSourceItem: Return the natural collation key without copying it`, `core: Do not sort a DataSet that is already in the order asked for`, `SortedList: Sort the items as plain pointers`, `Thumbnail: Compare exposure times as integers`, `SortedList: Sort by an integer key when there is one` (all seven apply to upstream without conflicts).

- **The seven commits give 28% to 30% of start-up on their own** (16.2 to 11.7 s, 38.0 to 26.6 s), which is nearly all of the composite's 32% to 34%; PR 60 (the batch insert) contributes nothing to start-up. They are the commits that sort the collections the library builds for its pages, so start-up pays for sorting 1,000,000 photos with a comparator. **Which of the seven it is has not been bisected**; the likely ones are the sort by integer key and by plain pointers, and the `DataSet` that is not sorted again.
- **The effects add up roughly:** upstream 38.0 s, minus about 8 s from PR 66, minus about 11 s from the seven commits, is about 19 s, which is v2's 18.9 s. So v2's start-up gain is these two things (the sidebar and the sorting), not the import pipeline.
- **For the channels** (the folders branch, the views, the objects), the baseline that matters is upstream with PR 66 and these seven commits: the sort is a cost that is already solved on a branch, and what is left on top of it is what the channels have to attack. That build has not been measured yet (`up-g1` + PR 66); it should be about 17 to 19 s at 1,000,000 photos.

## The bisect of the seven commits, and the baseline for the channels (2026-12-02)

Same method as above (snapshots made by upstream, monitor on, medians of 3 interleaved runs; raw lines in `import-measurements/startup-2026-12-02/bisect-and-channel-baseline-lines.txt`). Cells are `import_start_s` in seconds; groups are built on upstream master 50284cf0, branches `joe/tmp/startup-gA`, `-gB`, `-gC` (local).

| Build | 500,000 photos | 1,000,000 photos | Open PRs holding it |
|---|---:|---:|---|
| Upstream | 16.2 | 38.0 | |
| **A**: the `DataSet` is not sorted again when it is in order | 14.5 | 34.3 (-10%) | 44 |
| **B**: A and the sorting chain (plain pointers, integer compare, integer key) | 12.8 | 30.1 (a further -12% on A) | 46, 47, 48 |
| **C**: the collation key of the file name, and the search refresh | 14.9 | 34.8 (-8%) | 45, 43 |
| All seven | 11.7 | 26.6 (-30%) | 43 to 48 |

The three groups are roughly additive (3.7 + 4.2 + 3.2 = 11.1 s against 11.4 s for all seven) and none is dominant. The members of B (PRs 46, 47, 48) and of C (PRs 45, 43) were not measured one by one. A comment with the figure that applies is on each of the six PRs.

**The baseline for the start-up work: upstream + PR 66 + the seven commits** (branch `joe/startup/base`, on the fork): **1.83 s at 100,000 photos, 9.25 s at 500,000 and 19.1 s at 1,000,000** (v2 with PR 66 is 1.82, 9.07 and 18.9 s, so the import pipeline of v2 adds only about 5% to start-up).

## Where the rest of the window is (profile of the baseline at 1,000,000 photos, 2026-12-02)

- **The main thread is on the CPU all the time.** Sampling `/proc/PID/task/*/stat` once a second (`PERF_STARTUP=1` does it; raw file `startup-2026-12-02/threads-up-g1sb-1000000.txt`): the main thread runs at 98% to 107% of a CPU in every second of the 19 s before the import (state `R` each time) and every other thread (24 of them) uses no CPU until the import starts. **Start-up is single threaded and CPU bound; 17 of the 18 processors are idle.** Nothing in it waits.
- The profile of the main thread holds 63% of the possible samples (6,206 of 9,840 at 499 Hz); the rest are samples that `perf` lost with the DWARF stacks, not time spent waiting. Shares are of the samples there are.
- **The unattributed 20% was libgee** (no debug symbols in the image). With `libgee-0.8-2-dbgsym` (image `shotwell-bench:p8dbg2`): libgee is 19.9% of the samples, of which `gee_hash_map_lookup_node` 3.8%, `gee_tree_map_real_has_key` 1.4%, `gee_tree_set_fix_up` and `gee_tree_set_add_to_node` 1.9%, `gee_hash_map_resize` 1.0%, `gee_hash_set_resize` 0.7%, `gee_hash_set_real_add` 0.7%, `gee_hash_map_real_set` 0.7%, iterators 2.5%; nearly all called from `data_collection_real_add_many` (the photos added to a collection) and `folders_branch_on_media_contents_altered`. By library, the leaf samples: glib 27.5%, libgee 21.5%, libc 16.8% (malloc and free), the application 11.0%, inlined code 9.7%, SQLite 5.4%, the kernel 3.1%, GTK 3.0% (`gtk_tree_store_get_path` 3.1% of all samples is in the sidebar).
- Inclusive shares of the baseline (they nest): `data_collection_real_add_many` 22.1% (views of the collections: `view_collection_monitor_source_collection` 11.4%, `view_collection_filter_altered_items` 6.1%, `view_collection_add_sources` 5.2%); `folders_branch_on_media_contents_altered` 15.2% (`g_canonicalize_filename` 2.0% of all samples is in it); `library_photo_init` 10.0%; `event_construct` 5.2%; `g_hash_table_lookup` 5.3%; `library_window_construct` 4.3% and the first page 3.1%; the database read (`sqlite3`) 5.4% of the leaf samples.
- Parallelism is **possible in principle** (17 idle processors, and the database read and the object construction do not need the main thread), but the owner's decision for this pass is that **the work done at start-up must not change**, only its cost; running the same work on more threads is allowed if the result is identical (check with the fingerprint) and GTK objects stay on the main thread.

## The fingerprint: "the same work" can be checked (2026-12-02)

Branch `joe/bench-fingerprint` (on the fork, on top of `joe/bench`): with `FINGERPRINT=1` the benchmark build prints, when the library is ready, the counts of photos, videos, events and tags, the number of sidebar rows and a hash of them (depth and name of each row, in tree order), and for the page that is open the size of its view and a hash of the order of its photos. Overlay it on a build with `build.sh --overlay joe/bench-fingerprint NAME REF`. **Check:** upstream master and upstream + PR 66 + the seven commits print the same fingerprint at 100,000 photos (10,373 sidebar rows, hash `4737d6f999842ae7`, view hash `ad3f7ea76f9f6d65`; 3,325 events), so those changes build the same thing, faster (2.89 s and 1.83 s). A change that makes start-up faster has to leave the fingerprint of its snapshot unchanged.

## Deferred by the owner (2026-12-02)

Lazy loading (building the folders tree rows, views or objects when they are needed), partitioning by date and any other change of **what** is built at start-up are not part of this pass; they stay in the ideas above.

## The three channels, and the three together (2026-12-02)

Three agents each took one channel (`startup-channels.md`, `startup-channel-N-*.md`), on the baseline `joe/startup/base`, each measured alone: three interleaved runs, baseline included, fingerprint equal. Figures are the agents' own (`import_start_s`, medians), with notes on each branch (`docs/startup-channel-N-notes.md`).

| Channel | Branch (on the fork) | 500,000 photos | 1,000,000 photos | What it changed |
|---|---|---:|---:|---|
| 1. Folders branch | `joe/startup/ch1-folders` | 9.40 to 7.82 s (-17%) | 19.78 to 16.63 s (-16%) | the folder of a photo is found by its path string; before, a `GFile` was made with `get_parent()` and its path canonicalised for each of the 8 or so ancestors of each photo (the second change, one `store.set` call for the four columns of a row, is within the noise) |
| 2. Collections and views | `joe/startup/ch2-collections-views` | 9.07 to 7.55 s (-17%) | 19.07 to 15.62 s (-18%) | `add_sources` looked up the monitors with `monitors.get(sources)` for each source, which allocated a collection each time (the main change, -13% alone); the views altered while frozen are queued in a list and emitted per view only if someone listens; the `Thumbnail` constructor reads dimensions, name and comment once; `DataCollection` tells membership from the object |
| 3. Objects | `joe/startup/ch3-objects` | 9.15 to 8.45 s (-8%) | 19.63 to 18.16 s (-7.5%) | the events read the media of all events with one `SELECT` for each table, not one query for each event; for a batch of 10,000 photos or more the file-size map and the `by_master_file` map are filled by two worker threads (**thread safety was read from the code and not stress tested**) |

**Together** (`joe/startup/all`: the three merged on `joe/startup/base`; one conflict, in `test/meson.build`; **the branch of channel 1 had dropped the `sorted-list` test from `test/meson.build`, which the merge restores**; 7 of 7 unit tests pass), measured by me, 3 interleaved runs, same snapshots, monitor on:

| Photos | Baseline | Together | Change | Upstream master |
|---:|---:|---:|---:|---:|
| 100,000 | 1.79 s | **1.04 s** | -42% (1.7 times faster) | 2.83 s |
| 500,000 | 9.14 s | **5.12 s** | -44% (1.8 times) | 16.2 s |
| 1,000,000 | 18.81 s | **10.49 s** | -44% (1.8 times) | 38.0 s |

The effects add up (16% + 18% + 7.5% = 41.5% against 44% together). **The fingerprint is identical to the baseline's in all runs at the three sizes**, including the objects: counts, the sidebar rows and their hash, the order of the open page, and the hash of every photo's and every event's fields (channel 3's extension; raw lines `import-measurements/startup-2026-12-02/integration-lines.txt`). Against upstream master the combination is 2.7 times faster at 100,000 photos, 3.2 times at 500,000 and 3.6 times at 1,000,000.

**Not covered by the fingerprint:** the "Last Import" and "No Event" views (channel 2 found that they scan 1,000,000 photos to hold 1 and 0, 0.76 and 0.87 s on the baseline, 0.14 s each now); the order of iteration of maps that callers could see (the agents left `filesize_to_photo` and `ViewCollection.source_map` alone for that reason); the behaviour in a window (the sidebar test covers the tree, not drag and drop).

## What is left

From the agents' reports (the first three are by their own measurement or reading; all need a profile of the combination to be sized):
- **Signal connects:** 3 per photo, about 0.3 to 0.45 s of the main thread (channel 3, guess that they are `g_signal_connect_object`); needs a change in `Photo.vala` and `MediaSource`, which v2 rewrote.
- **The per-event `ViewCollection.add_many`:** 33,325 views, about 1.0 s in `Event.init`; channel 2's code, channel 3's call site.
- **The Library view fill:** about 2.1 s after channel 2's changes; the floor of its structures is about 0.3 s, the rest is cache misses on cold objects, `Thumbnail` construction and signals (channel 2).
- **Everything that would change what is built** (lazy loading, partitioning, building on first exposure: each `Thumbnail` connects two handlers to `Tag.global`, 2,000,000 connections that return at once until the thumbnail is exposed): deferred by the owner for this pass; the evidence is in the channel notes.
- The floor of 2 to 3 s (everything in memory, nothing derived) against 10.5 s now: **about 4 times**.

## Follow-ups

1. A stress test of the threaded map fill of channel 3 (and a second reader of that change) before it goes anywhere upstream.
2. Fix the `sorted-list` entry that channel 1's branch dropped from `test/meson.build` (or leave the branch and take the integration branch's file).
3. Profile `joe/startup/all` at 1,000,000 photos (`PERF_STARTUP=1`, `PERF_MODE=fp` or timers: DWARF stacks lose frames below Gee and GLib) to see what the 10.5 s are made of now.
4. Decide how the changes are split into pull requests (they are already one logical change each: nine commits across the three channels plus the baseline's seven and the sidebar change of PR 66); upstream candidates need the measurements above and the fingerprint.

## Profile of `joe/startup/all` at 1,000,000 photos (2026-12-02)

One run, `PERF_STARTUP=1 PERF_MODE=fp`, monitor off, snapshot `up-1000000`, debug symbols: `import_start_s` 10.27 s (10.49 s median unprofiled). About 6,000 samples of the main thread. Inclusive shares of the window (they overlap; the whole list is `docs/import-measurements/startup-2026-12-02/profile-all/children.txt`):

| Part | Share | What it is |
|---|---|---|
| `LibraryWindow` construction | 41.6% | the window, the sidebar, the first page (`Library.MainPage` 16.4%, which makes the thumbnail view of all photos) |
| `Library.Photo.init` (the objects) | 22.7% | `PhotoTable.get_all` 5.2%, `Thumbnail` construction 5.7% |
| `DataCollection.add_many` | 26.2% | the sources and the views being filled (overlaps the two above) |
| `ViewCollection.install_view_filter` | 10.6% | `toggle_search_bar` installs the search filter, which runs the predicate over every photo (`default_search_view_filter_predicate` 8.7%) |
| `Event.init` | 9.5% | the event objects |
| main loop after the window (`Application.start`) | 14.3% | directory monitor 6.6%, `MetadataWriter.terminate` 5.7%, `display_basic_properties` 4.1% |
| `FoldersBranch` | 4.8% | after channel 1 |

Self time is spread over GObject: type checks (`g_type_check_instance_is_a`, `_interface_peek`, `_is_fundamentally_a`) 14%, `g_object_unref` 5.3%, `invalid_closure_notify` 4.3%, `g_object_ref` 2.2%, malloc 2%.

What this says (read from the profile, not tried): the largest piece that does no work for the user is the search filter's first pass over all photos (10.6%, for a filter that is empty at start-up). The main loop work after the window (`MetadataWriter.terminate`, `display_basic_properties`) is counted in `import_start_s` only because the benchmark import starts after it. Both are candidates for a fourth channel; neither is changed.

## The composite (`joe/composite-v2`, fork PR 70): start-up, profile and a hang (2026-12-02)

**Snapshots made by the build itself.** The snapshots `up-*` are made by upstream (schema 24). The first start of the composite upgrades the schema of the copy (`db_upgrade_database`, `PhotoTable` `ensure_index`: SQLite builds an index over 1,000,000 rows, 5.2% of the window, about 0.5 s) and every run of the harness pays it, where a user pays it once. So the start-up of the composite is measured on snapshots that it made (`cv2t-100000`, `-500000`, `-1000000`, `run-startup.sh snapshot composite-v2t cv2t-N N`). On the upstream snapshots the same build took 10.3 to 10.8 s at 1,000,000 photos.

| Photos | Array behind `SortedList` (`composite-v2`) | TieredList of PR 62 (`composite-v2t`) |
|---:|---:|---:|
| 100,000 | 0.93 s | 0.98 s |
| 500,000 | 4.43 s | 4.53 s |
| 1,000,000 | 9.13 s (2 runs) | 9.21 s |

Medians of 3 interleaved runs (the third run of the array build at 1,000,000 hung, see below); monitor on; `import_start_s`; raw lines `import-measurements/startup-2026-12-02/composite-steady-lines.txt`. The TieredList costs 1 to 5% at start-up (the lists are filled in large batches, which gains nothing). Start-up is still linear in the size of the library: about 9 microseconds per photo.

**Profile** of the composite at 1,000,000 photos (`PERF_STARTUP=1 PERF_MODE=fp`, monitor off, upstream snapshot so the schema upgrade is in it, 9.63 s, 5,715 samples of the main thread; `profile-composite/children.txt`, direct children by `kids.py`: `profile-composite/kids.txt`). Inclusive shares of the window:

| Part | Share | Children |
|---|---:|---|
| `LibraryWindow` construction | 36.8% | `Sidebar.SimplePageEntry.get_page` (the main page and its views) 13.0%, `AppWindow` construction 7.8%, `switch_to_page` 6.1%, `Sidebar.Tree.graft` 5.2%, the action that shows the properties 4.7% |
| `Library.Photo.init` | 26.3% | `DataCollection.add_many` 16.8%, `PhotoTable.get_all` 6.1%, `Library.Photo` construction 2.2% |
| after the window (`g_application_run`) | 16.1% | the directory monitor's discovery (`DirectoryMonitor.notify_directory_files`, `file_info_map_update`) 8.7%, the properties of the page (`basic_properties`) 4.7%, `MetadataWriter.force_rescan` 1.5% |
| `Event.init` | 11.1% | `Event.construct` 9.0% (a `ViewCollection` for each of the 33,325 events), the event media indexes 0.4% |
| the schema upgrade | 5.8% | `ensure_index` 5.2% (once per library) |
| `ViewCollection.add_sources` | 15.4% | (inside the window and the objects) `add_many` 9.3%, `Thumbnail` construction 2.5% |
| `LegacyHashes.initialize` | 1.4% | |
| `ViewCollection.install_view_filter` | 2.4% | the empty filter: 10.6% before PR 68, now about 0.2 s, **not worth a change of its own** |

What it says (read from the profile, not tried): the sums of the three parts that build everything (window 37%, objects 26%, events 11%) are the same structures as before the channels, 74% of the window. The candidates that are left and have an owner in the profile: the per-event `ViewCollection` (about 1.0 s), the properties of the whole page when nothing is selected (4.7%, about 0.45 s; it is in the window only because the pane is visible by default), the directory monitor's discovery after the window (8.7%, which does not block the user but is in `import_start_s`). The floor of the first screen is not measured.

**A hang.** One run in about 20 (`composite-v2`, array behind `SortedList`, 1,000,000 photos, monitor on, round 3 of 3) did not finish: the process stayed at 0.4% CPU for 40 minutes until I killed it. The main thread was in `g_cond_wait` inside `g_once_init_enter_pointer`, called from `monitorable_updates_get_type`, from `MediaMonitor` instance init, from `VideoMonitor` construction in `LibraryMonitor.discovery_started`. None of the other 22 threads has a frame of Shotwell, and none is in a type registration: the once-initialisation was marked "in progress" and nobody finishes it. Stacks of all threads: `import-measurements/startup-2026-12-02/hang-composite-v2-cv2t-1000000-run3.stacks.txt`. **Cause (found 2026-12-02).** The stderr of the hung run says `cannot register existing fundamental type 'BudgetHold' (as 'MonitorableUpdates')`, then `g_once_init_leave_pointer: assertion 'result != 0' failed`. Vala registers the GType of a class that has no base class the first time the class is used, with `g_type_register_fundamental (g_type_fundamental_next (), ...)`, and the two calls are not atomic: two threads that register two such classes at the same moment get the same type id, one registration fails, and the `g_once_init_leave_pointer` of that class never leaves, so the next caller (here the main thread, making the `VideoMonitor`) waits for ever. The import's threads register 15 to 26 such classes on their first file (`ImportList`, `BudgetHold`, `ContentHasher`, `FileFacts`, `PhotoAnalysis`, `Thumbnails`, `GRaw.Processor`, `VideoReader` and others), in the same milliseconds in which the main thread registers the classes of the monitors. Shown by `g_type_register_shim.c` (an `LD_PRELOAD` that logs each `g_type_register_fundamental` with its thread) and reproduced without Shotwell by `fundamental-type-race.vala` (two threads, 30 classes each: 431 of 1,000 runs print the critical). Upstream has the same pattern, but it makes all of these registrations on the main thread; the new import's threads are what exposes it.

**Fix** (`joe/composite-v2`, a2caf844): `TypeRegistration.register_types_used_by_threads()` registers the 27 classes that the import, the hashing and the video readers use first on a thread, first thing in `main()`. The generated `get_type` functions are `G_GNUC_CONST`, so the values have to be used or the C compiler drops the calls (the first version of the fix did nothing for that reason). Checked with the shim: no registration on a thread in imports of the sets `real3k`, `raw600`, `formats`, `videos`, `synth-video` (and `rawjpeg600`, `formats-good`, `s1-n99-pairs` before the AVI classes were added) and in a start-up run; the old build has 15 to 26 of them in each. **Not shown:** that the hang no longer happens (it happened once in about 20 runs; the check is of the cause, not of the rate), and that no other class is registered on a thread by a code path that those sets do not take (the list is the registrations that were seen). The fix belongs in the branch of the import (PR 64), whose threads expose it; it is not in that branch yet.

## The steady-state profile of the composite (2026-12-02)

Build `composite-v2h` (`joe/composite-v2` with TieredList and the type registration fix), snapshot `cv2t-1000000` (made by the build, no schema upgrade), monitor on, `PERF_STARTUP=1 PERF_MODE=fp`, `import_start_s` 8.68 s (the unprofiled median is 9.2 s), 5,327 samples of the main thread. Files: `import-measurements/startup-2026-12-02/profile-steady/` (`kids.txt`, `kids2.txt`: direct children of the nodes below; `children-top150.txt`: inclusive shares). Seconds are share times 8.68 s. Shares overlap.

| Part | Share | Seconds | What it is |
|---|---:|---:|---|
| `view_collection_monitor_source_collection` of the Photos page | 16.7% | 1.45 | a view and a `Thumbnail` for every photo (`add_many` 15.1%; `Thumbnail` construction 2.9%; the sort `sorted_list_add_sorted_batch` 4.5%, of which the merge sort 2.9%; `notify_items_added` 5.7%) |
| `LibraryPhotoSourceCollection.notify_contents_altered` | 10.2% | 0.89 | per photo: `media_source_collection` notify 6.5% (0.56 s), `g_signal_connect_data` 3.0% (0.26 s) |
| `Event.init` | 10.5% | 0.92 | `Event.construct` 8.5%, of it the `ViewCollection.add_many` of the 33,325 events 5.5% (0.48 s) |
| `AppWindow` construction (GTK) | 8.2% | 0.71 | the window and its layout; not Shotwell's own work |
| `PhotoTable.get_all` | 6.7% | 0.58 | the SQLite read of the rows (sqlite 2.8%); the floor of reading them |
| `FoldersBranch.on_media_contents_altered` | 5.5% | 0.48 | still, after channel 1 |
| `DirectoryMonitor` discovery | 5.9% | 0.51 | after the window (`file_info_map_update` 3.2%) |
| `basic_properties` | 4.5% | 0.39 | after the window; only when the properties pane is shown (`CommonDisplayBasicProperties` true), computed over the whole page when nothing is selected |
| `CoreTracker.include_uninclude` | 3.2% | 0.28 | |
| `install_view_filter` | 2.5% | 0.22 | |

**What the user waits for.** `library_window_present` is called before the main loop starts, so the window is shown at about 81% of the window (`application_start`, which is 18.8%, comes after): about 7.0 s at 1,000,000 photos. The 1.6 s after it (the monitor's discovery, the properties of the page, `MetadataWriter`) keep the main thread busy but are not time before a window exists; they are in `import_start_s` because the benchmark's import starts after them.

**Candidates, with what the profile says they are worth** (not tried): the per-event `ViewCollection` (up to 0.5 s, and the memory of a second `DataView` for each photo); the `g_signal_connect_data` for each photo (0.26 s; a handler list insert is 3.5% of the window with `handler_insert`); the folders branch (0.48 s); the properties of a whole page computed at once (0.39 s, could be computed when the pane is first drawn, or in an idle step); the discovery of the monitor (0.51 s, after the window). Together about 2.1 s of 8.7 s. What remains is building a view and a `Thumbnail` for each of 1,000,000 photos (1.45 s), their `DataSet` and `SortedList` (0.4 s), the rows (0.6 s) and GTK (0.7 s): that is the structure of the application, and only building it lazily changes it.

## The second pass (2026-12-02, `startup-2-notes.md` on `joe/startup2/main`)

The goal of `startup-goal-2.md`, carried out. Corrections to the sections above, measured there: `import_start_s` is the time at which the window is presented (the benchmark's import starts right after `present()`), and the first frame follows 0.1 s later, so "the window is shown at about 7.0 s" is wrong and the work after the window is not in `import_start_s`; the basic properties of the page are computed before the window, not after it; the photo fields hash of the fingerprint read freed memory and was different in every run (fixed; new baseline values in the notes). Kept: the collections and the folders branch no longer connect handlers to every photo (-10% at 100,000 photos, -11% at 500,000, -4% at 1,000,000 on a disturbed machine; -0.9 GB of peak RSS at 1,000,000). The floor of the rows and objects in C: 0.6 to 0.8 s for 1,000,000 photos.

## What a redesign would give: skip experiments, and the profile of what is left (2026-12-02, evening)

To size the decisions about what start-up builds by wall time, not by profile shares, three throw-away builds on top of `s2-all` (the composite with the two kept changes of the second pass) each leave one part out. They are local branches `joe/startup2/x-*` (commits marked EXPERIMENT, not pushed: each breaks the part it leaves out). 1,000,000 photos, `cv2t-1000000`, monitor on, 4 interleaved rounds, no fingerprint (it differs by design), every run completed its one-file import. Raw lines: `import-measurements/startup2-2026-12-02/skip-experiments-lines.txt`, `all-three-cuts-lines.txt`.

| Build | What it leaves out | Median | Against `s2-all` | Peak RSS |
|---|---|---:|---:|---:|
| `s2-all` | | 8.31 to 8.58 s | | 3,530 MB |
| `x-page` | the library page's view (`Library.MainPage` does not call `monitor_source_collection`): the upper bound of a virtual page | 5.67 to 5.87 s | **-2.7 s (-32%)** | 2,945 MB |
| `x-evbranch` | the events' sidebar rows at start-up (`Events.Branch` does not add the events): the upper bound of rows built when a year or month is opened | 7.86 s | -0.7 s (-8%) | 3,449 MB |
| `x-events` | the views of each event: a sorted list of its media for the count, the times and the primary source; the empty `ViewCollection`s are still made | 8.44 s | -0.14 s (-2%) | 3,354 MB |
| `x-all3` | the three together | **4.27 s** | **-4.0 s (-49%)** | 2,691 MB |

The ranges are the medians of the two sessions (the first with all three experiments, the second with `s2-all`, `x-page` and `x-all3`). The host was busy for most of the first session; the second had three of four runs of every build below the cutoff. **The library page is a third of start-up at 1,000,000 photos.** The two cuts of the events give 1.4 s together on top of the page's, more than the 0.85 s they give one at a time (why is not looked at; a guess: a smaller working set, fewer cache misses in what remains). These are upper bounds: a virtual page and rows built on demand cost something of their own, so **4.5 to 5 s at 1,000,000 photos is a realistic target for the two redesigns that matter (the library page and the events' rows)**, against 8.3 to 9.0 s now. A lighter per-event structure alone is not worth a redesign.

**Profile of `x-all3`** (one run, `PERF_STARTUP=1 PERF_MODE=fp`, read with `shotwell-bench:p8dbg2`, cut at `library_window_present`: `import_start_s` 4.82 s, 2,246 samples; `profile-x-all3-kids.txt`, `profile-x-all3-inclusive.txt`). What is left is almost all the loading of the photos and the events:

| Part | Seconds | What it is |
|---|---:|---|
| `Library.Photo.init` | 3.14 | 65% of what is left |
| of it: the rows (`PhotoTable.get_all`) | 1.14 | `sqlite3_step` 0.38, string copies 0.17; the floor in C is 0.60 (`rowfloor.c`) |
| of it: `import_rolls` | 0.44 | `TreeMultiMap`: one `TreeSet` of 1,000,000 photos, because the seed has one import id |
| of it: the id map | 0.26 | `DatabaseSourceCollection.notify_items_added`: `has_key` and then `set`, two lookups per photo, and the resizes |
| of it: the search keywords | 0.26 | `MediaSource.update_indexable_keywords` for every photo (`prepare_indexable_strings` 0.15) |
| of it: the photo objects | 0.25 | `Photo` construction; a file-format reader per photo 0.06 |
| of it: the sorted set and membership | 0.21 | |
| Events | 1.04 | the experiment's sort of each event's media with a `DateTime` comparator 0.24, `EventSourceCollection.init` (a view of all the events) 0.19, the media lookups 0.16, 33,325 empty `ViewCollection`s 0.15 |
| Folders branch | 0.25 | a path lookup per photo |
| GTK window | 0.25 | |
| `MetadataWriter.init` | 0.19 | `force_rescan` |
| `db_verify_database` | 0.13 | `photo_table_clean_comments`, a `LIKE` scan of `PhotoTable` at every start-up |
| off the CPU | 0.21 | one wait at 2.75 s, probably the join of a thread that fills a map |

**What it says** (read from the profile; nothing of it tried): after the two redesigns the next chunk is the photo pipeline, about 3.1 s against a floor of about 0.8 s for the rows and the objects with two maps in C. Candidates that do not change what is built: `import_rolls` as a hash map of lists (0.44 s in the seed, less in a library with many imports), one lookup instead of two in the id map with the map sized first (about 0.1 to 0.15 s), the rows nearer their floor (0.3 to 0.5 s); and one that changes when something is done: the search keywords when they are first searched (0.26 s). Smaller fixed costs: the `LIKE` scan of the comments at every start-up (0.13 s) and the rescan of `MetadataWriter` (0.19 s). With the two redesigns and those, 1,000,000 photos could start in about 3 s (an estimate from this profile, not measured); beyond that, the rows and objects are near their floor, and what is left is reading them on other threads or not loading every photo.
