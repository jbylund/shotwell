# Import against the size of the library: curve and profile (2026-12-01)

Seeded libraries (`.agents.d/populating-libraries.md`), 3,000 test photos with scattered dates, monitor on, `p8.sh` with `SEED=1`, 3 runs, medians. Raw files: `import-measurements/library-size-2026-12-01/`.

## The curve (files/s, wall of the import)

| Photos | Upstream 50284cf0 | Old import | v2 | v2 / upstream |
|---:|---:|---:|---:|---:|
| 0 | 355 | 1,377 | 1,710 | 4.8 |
| 10,000 | 326 | 1,225 | 1,430 | 4.4 |
| 30,000 | 264 | 1,019 | 1,270 | 4.8 |
| 60,000 | 214 | 821 | 975 | 4.6 |
| 100,000 | 181 | 618 | 767 | 4.2 |

All three lose about half of their speed by 100,000 photos (v2 -55%, old import -55%, upstream -49%). The ranges are wide (v2 at 100,000: 428 to 833). The old table (old import 1,058 to 1,169, rising) was wrong and is replaced by this one; the "16%" of v2 was measured on a library of one date (60,000 of 103,000 photos on 1990-01-01) and one event of 10,000 photos, which the sorted collections hardly have to sort.

## The profile of v2 at 0, 100,000 and 500,000 photos (main thread, DWARF, debug symbols of GLib, GTK, SQLite)

| Photos | Import wall | Main thread callbacks | Process CPU (user) | `gtk_tree_row_ref_inserted` (self, of the main thread) |
|---:|---:|---:|---:|---:|
| 0 | 1.77 s | 1.40 s | 16.0 s | 2% |
| 100,000 | 2.25 s | 2.62 s | 16.4 s | 14% |
| 500,000 | 3.75 s | 3.90 s | 18.0 s | 31% |

- The CPU of all threads grows 12% from 0 to 500,000; the wall grows 2.1 times. The workers wait for the main thread: **the loss is the main thread**, which at 100,000 photos and more is the limit.
- The monitor is not a cause for v2: 3,000 files at 500,000 photos take 22.1 s of process wall with it off and 22.3 s with it on.
- Named, at 500,000 photos (children): `gtk_tree_store_insert_before` 17% (of which `gtk_tree_row_ref_inserted` is nearly all: GTK walks every row reference of the model on each insertion, so the cost of a new sidebar row grows with the number of rows), `sidebar_tree_associate_children` 10%, `data_collection_real_add_many` 6.5%, `folders_branch_on_media_contents_altered` 5.4%, `view_collection_monitor_source_collection` 4%.

## What this measurement cannot say yet

- **The test files make about 1,000 new events per 3,000 photos** (9,000 test photos made 2,951 events); each is a row in the sidebar. A camera import of 3,000 photos makes tens. So the sidebar share is exaggerated for a normal import, and the seeded curve is too pessimistic for it, as the filled one was too optimistic. A fair curve needs test photos with dates clustered into events of tens of photos and a seed with the same event structure (the seed has 30 photos per event; the real filled library had 19 on average with one of 10,000).
- One profile per size, one build; the 500,000 seed has no thumbnail files.

## Plan (not started; each step is measured on the fair curve first)

1. Clustered test files and a seed with realistic events; redo the curve. Decide from it what is left.
2. Sidebar: add the rows of an import batch once per batch, and do not keep one `Gtk.TreeRowReference` per entry (or defer the update until the batch is committed). UI code; probably also a mainline patch.
3. Folders branch: one update per batch.
4. Sorted collections and views: what is left after steps 1 to 3.

## Step 2 done first: the sidebar keeps a tree iterator per row (2026-12-01)

Branch `joe/sidebar-iters` (commit 917f29d9, based on upstream master, one file, +16 -14): `EntryWrapper` holds the `Gtk.TreeIter` of its row, not a `Gtk.TreeRowReference`. The model updates every live row reference when a row is inserted or deleted, so adding N events cost N times the number of sidebar rows. Tested as `v2c` (`joe/import-v2` as it is) against `v2sb` (the same plus the change), seeded libraries, monitor on, same test files, 3 interleaved runs, medians; corpus is 3,000 JPEGs of 357x233 and 27 KB (small files: the import is bound by the main thread, so the numbers are not JPEG throughput).

| Photos | v2 as it is | v2 + change | Main thread callbacks, before to after |
|---:|---:|---:|---|
| 0 | 1,735 files/s | 1,772 | 1.49 s to 1.47 s |
| 100,000 | 1,269 | 1,585 (+25%) | 2.39 s to 1.66 s |
| 500,000 | 786 | 1,435 (+83%) | 5.26 s to 1.89 s |

From 0 to 500,000 photos v2 loses 19% with the change (55% before). Upstream with the change (`up-sb`), 3 runs, 0 and 100,000 photos: 340 to 353 and 177 to 189 files/s (+4%, +7%): the benefit is smaller there because upstream's per-file cost is elsewhere.

**Not tested:** the behaviour of the sidebar in a window (selection, drag and drop, rename, reorder, a branch that is hidden and shown). The benchmark is headless; it shows speed and no crash. Someone has to click through it, or a test of the tree has to be written, before this goes upstream.

## v2 with the sidebar change at 0, 500,000 and 1,000,000 photos (2026-12-01)

Same method (seeded, monitor on, 3,000 test photos with scattered dates, small 27 KB JPEGs), build `v2sb` (`joe/import-v2` with the sidebar commit). Plain runs, 3 each, medians:

| Photos | Files/s | Main-thread callbacks | `flush_ready_sources`: calls, total, longest |
|---:|---:|---:|---|
| 0 | 1,769 | 1.45 s | 13, 0.74 s, 0.10 s |
| 500,000 | 1,483 | 1.88 s | 14, 1.00 s, 0.19 s |
| 1,000,000 | 1,285 | 2.24 s | 14, 1.20 s, 0.33 s |

From 0 to 1,000,000 photos v2 loses 27% (the same build lost 55% by 100,000 photos before the sidebar change).

**Correction to the earlier profile.** A profile of the whole process includes start-up, and start-up grows with the library: the import starts 8.6 s after the process at 500,000 photos and 18.3 s at 1,000,000 (about 17 microseconds per photo), so the earlier shares (`folders_branch_on_media_contents_altered`, `library_photo_init`, `view_collection_monitor_source_collection`, `data_collection_real_add_many`) were mostly the construction of the window and the pages from the library, not the import. The sidebar result stands: it is measured in the import window (main-thread callbacks 5.26 s to 1.89 s at 500,000 photos, A/B, 3 runs). Profiles of the import window alone: `perf report --time` with the window from the JSON (`import_start_s`, `wall_s`) and the first sample time; the window files are in the results folder.

**What is left in the import window at 1,000,000 photos:**
- `sorted_list_real_add_all` 12% of the main thread (absent at 0 photos), under it the GObject type checks, `object_ref`/`unref` and atomic operations (28% of the window in self time). The import flushes about 14 times, each of about 200 photos with dates all over the list, so `SortedList.add_sorted_batch` rewrites the list from the first insertion point (`list.set` on every item, a reference taken and dropped on each); the longest flush grows from 0.10 s to 0.33 s. **Read from the code and the profile; not yet measured by counting the rewrites.**
- The rest is small and spread: `library_photo_import_create` 10% (flat in the library size), `event_generate_event` 9%, GObject overhead.

**Options (not started):**
1. Store the sorted list in an array of plain pointers with the references managed by hand, so a rewrite is a memory move. Expected gain: up to the 0.45 s of 2.4 s (about 19%) at 1,000,000 photos, about 8% at 500,000, almost nothing at 100,000. A change of `SortedList`, which the whole application uses.
2. Flush fewer times (a bigger `READY_SOURCES_COUNT_OVERFLOW` or a time based flush): less cost for this, but the library shows the new photos later.
3. Leave it: the loss is 11% at 100,000 photos.

**Separate and user visible: start-up** takes 8.6 s at 500,000 photos and 18.3 s at 1,000,000 in this setup (headless, no thumbnails). That is the construction of the window, the sidebar branches and the pages (`folders_branch_construct`, `library_main_page_construct`, `library_photo_init`), not the import; it deserves its own profile.

## How much of the main thread is the sorted list, and how much is reference counting (1,000,000 photos, import window)

Each of the 1,017 samples of the main thread in the import window is put in one of four classes by its stack: any frame `sorted_list*` or not, and whether the leaf is reference counting (`g_type_check*`, `g_object_ref/unref`, `object_ref`, atomics, `g_type_interface_peek`). Script of the classes in this folder's notes; the samples are `big-window.1000000.script`.

| | Reference counting | Everything else |
|---|---:|---:|
| Under the sorted list | 7.0% | 6.6% |
| Not under the sorted list | 3.5% | 82.9% |

So the sorted list is 13.6% of the main thread, and about two thirds of all the reference counting (71 of 107 samples) is under it; the reference counting outside it is 3.5%. At 500,000 photos (830 samples): sorted list 15.2%, reference counting under it 9.9%, outside it 8.6% (a small sample, so plus or minus 3 points). The main thread is the limit (2.24 s of callbacks for an import of 2.3 s), so what the sorted list costs is about what it costs in files per second.

`TieredList` (`joe/sorted-list/tiered-vector`, draft PR #62; not used by `SortedList` yet) moves items as raw pointers and inserts at random in 2.1 microseconds at 1,000,000 items against 76 for `Gee.ArrayList`, so it removes the rewrite (the reference counting under the sorted list, 7.0%) and the memory moves; it does not remove the comparisons (log n per item) or the reference counting outside the sorted list. **Estimate, not measured:** 7% to 13% of the main thread, so about 8% to 15% more files per second at 1,000,000 photos, and almost nothing at 100,000.

## The sorted list on a tiered list (2026-12-01)

Builds: `v2sb` is the control (`joe/import-v2`, the sidebar change, the sorted list on `Gee.ArrayList`). `v2tl` has `TieredList` as the store of `SortedList` (`joe/import-v2-tiered`; leaves of 16 items at first, three tiers; `add_sorted_batch` places the sorted batch with `insert_many`). `v2hy` keeps the array up to 32,768 items and switches to a tiered list above (`joe/import-v2-hybrid`). `v2tl7` is `v2tl` with leaves of 128 items from the start (`joe/import-v2-tiered7`). Seeded libraries, 3,000 small JPEGs, monitor on, medians of 3 interleaved runs, files per second:

| Photos | Control | Tiered (16) | Hybrid | Tiered (128) |
|---:|---:|---:|---:|---:|
| 0 | 1,733 to 1,749 | 1,650 to 1,664 | 1,716 | 1,609 |
| 100,000 | 1,598 | 1,594 | 1,588 | not run |
| 500,000 | 1,422 | 1,521 | not run | not run |
| 1,000,000 | 1,325 to 1,340 | 1,445 to 1,470 | 1,420 | 1,541 |

(Where two values are given they are from two sets of runs.) From 0 to 1,000,000 photos the control loses 23% and the tiered list with 128-item leaves loses 4% from its own start; against the control's 0 photo rate it is 11% lower.

- At 1,000,000 photos the tiered list gains 10% to 15%; the flush of an import (`flush_ready_sources`) is flat at 0.9 s against 0.73 s growing to 1.15 s.
- At 0 photos the tiered list is 5% to 7% slower than the array. The noise is about 2% (the hybrid is the control's code at 0 photos and reads 2% low). The profile at 0 photos puts the list code at about 1.4% of the samples and does not show where the rest is (`free` and `malloc` are higher, `event_generate_event` and `photo_analysis_finalize` too; sampling noise at 600 samples). **Larger leaves did not fix it**: the flush at 0 photos is 0.73 s (array), 0.81 s (16-item leaves), 0.88 s (128-item leaves).
- The hybrid is no better than the tiered list at 1,000,000 photos (1,420 against 1,445 to 1,470) and no better than it at 0 beyond noise, so it is not worth its extra code.
- Not tried yet: fewer tiers. `TIERS` is a constant; seq uses one level of buckets, which is `TIERS = 2` here, and its `get` follows one pointer where three tiers follow two. Worktrees with `TIERS = 2` (leaf 512) and `TIERS = 1` (one circular array) are prepared (`joe/import-v2-tiers2`, `joe/import-v2-tiers1`, not built).

## What else grows with the library once the sorted list is tiered (profile of `v2tl`, import window, 0 and 1,000,000 photos)

Inclusive samples of the main thread in the import window from the profile of `v2tl` (3 tiers, leaves of 16 items first); 1 sample is 2 ms at 499 Hz. **The profile holds only about half of the main thread's time** (586 samples at 0 photos and 473 at 1,000,000, for callbacks of 1.6 s and 1.9 s, where 800 to 950 would be complete; the DWARF stacks lose samples), so the shares are the order of the items and not exact seconds. One profile per size, no repeat: items of 2 to 3 samples are noise.

| Item | 0 photos | 1,000,000 photos | Growth | What it is |
|---|---:|---:|---:|---|
| `__syscall_cancel_arch_end`, `__internal_syscall_cancel` (kernel calls, under them `syscall`) | 53 to 54 | 75 to 76 | +22 | calls of the kernel from the main thread: the writes and syncs of SQLite are the likely ones; not attributed |
| `library_photo_import_create` | 89 | 106 | +17 | the creation of each imported photo, with its database row |
| `database_table_execute_update_by_id` | 0 | 8 | +8 | an `UPDATE ... WHERE id` of a table of 1,000,000 rows |
| `vdbeRecordCompareString`, `sqlite3VdbeRecordCompareWithSkip`, `memcmp` | 2 | 8 | +6 | SQLite comparing keys in the B-tree of the `UNIQUE` index on the file name: log n compares of strings that are all alike (a long common path) |
| `data_collection_real_add_many`, `data_set_add_many`, `view_collection_real_add_many` | 4 | 18 | +14 | the new photos into the collections and the views |
| `sorted_list_add_sorted_batch` with `gallop_upper_bound` and `compare_to_item` | 1 | 11 | +10 | the search for where each new photo goes: log n comparator calls per item and view |
| `media_source_get_exposure_time`, `media_source_get_type` | 5 | 17 | +12 | what the comparator calls on each probe |
| `heap_trim`, `shrink_heap`, `__madvise` | 1 | 7 | +6 | the allocator giving memory back to the system on the large heap |

Reading: after the tiered list, what grows is (1) the **database**, which is inherent to a B-tree and its index (the cost of a key compare is the length of the common prefix of the file names, which in a library is long) and may also be the write syscalls; (2) the **search in the sorted list**: log n probes per item and per view, each reading the exposure time of two photos through `get` and a type check; a cached integer key would make a probe a memory read (`SortedList` already sorts by an integer key where there is one; the search does not use it); (3) **allocator trimming**: a setting (`M_TRIM_THRESHOLD`, `M_TOP_PAD`) and not code. Together about 0.3 s of the 1.9 s of main thread, which is the 11% that the curve still loses from 0 to 1,000,000 photos. **None of these was tried; the first is the largest and the only one that was not already in the control.** To check: the share of each in the control (`v2sb`) at 1,000,000 photos (the same items should grow there too) and a profile of the database alone (`.timer on` and the number of pages read of a copy of the database at 1,000,000 rows; whether the inserts are in one transaction per flush).

**Correction and what the code says (same day).**
- The database is smaller than the table above suggests. Counting the samples that have a SQLite, `vdbe`, `database_*` or `photo_table` frame anywhere in their stack: 36 of 586 (6.1%) at 0 photos and 43 of 473 (9.1%) at 1,000,000: **+7 samples**, not +25. The +22 of the kernel calls (`__syscall_cancel_arch_end`) are **not shown to be SQLite**: their stacks have no database frame and could as well be the main loop waking the worker threads. The key compares (`vdbeRecordCompareString`, `memcmp`) are +9 samples, about 2% of the main thread; a hash index could save at most that. SQLite has no hash index (B-tree only; the other index types are R-tree and the full text tables); the way to get one is a stored integer column of a hash of the file name with an ordinary index on it, which changes the schema of the table. Not justified by this profile.
- Shotwell already runs with `PRAGMA synchronous=OFF` (`src/db/DatabaseTable.vala`), so a commit is not a sync; the journal mode is the default.
- The search of the sorted list: `compare_to_item` takes the item at the probe and calls the comparator, which for the photos page is `Thumbnail.exposure_time_ascending_comparator`: two virtual calls of `get_exposure_time_unix` per probe (one for the probe, one for the **new item again on each probe**), and the file name compare when the times are equal. The sort key (`exposure_time_sort_key`) exists and is used by `resort()`. Computing the key of the new item once, and comparing keys with the full comparator only on a tie, halves the calls of `media_source_get_exposure_time` and `media_source_get_type`: about 20 lines in `upper_bound` and `gallop_upper_bound`, worth about +12 samples of the 473 at most (about 1% of the main thread, 1% of files per second at 1,000,000 photos). Not tried.
