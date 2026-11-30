# Photos page switch on a 60,000-photo library

Status 2026-11-27. Context: upstream MR 129 ("Do not resort the photo view several times when switching to it") claims the switch to the Photos page costs 1.4 to 1.8 s of resorting on a 49k-photo library. Question: is the time in the sort, or under it?

Everything below is measured on one machine (arm64 Docker VM, 18 CPUs, Xvfb 2880x1800, `debugoptimized` + frame pointers), one synthetic library, builds not pushed anywhere. Scripts and raw results are in `docs/sort-profile/`.

## Setup

- **Library:** 60,000 JPEGs imported for real with the import stack tip (`joe/import-perf/08-pair-thumbnails-in-worker`, which contains upstream b4963d49) in 125 s. Corpus set `lib60k-b` (volume `shotwell-bench-corpus`): one 27,542-byte JPEG with the EXIF dates patched in place. 44,980 distinct exposure seconds, so about 25% of photos share a second with another (the 25% is my choice, not measured from a real library). Kept library: `run.6TRj8A` in volume `shotwell-bench-work`; `photo.db.pristine` is the DB after import.
- **Driver:** `SHOTWELL_BENCH_PAGESWITCH=N` (only in a `-Dbenchmark=true` build, branch `bench/sort-pageswitch`) switches to Trash and back to Photos N times. It reports the synchronous `switch_to_library_page()` time ("sync"), the time until the main loop is idle at `Priority.LOW` ("to-idle", about 50 ms more), and laps inside `MediaPage.switched_to()`. It does not measure thumbnails painted.
- **Run on the library's original path** (`ORIG=1`). Running a copy at another path made `LibraryMonitor` rediscover every file, see `docs/library-monitor-discovery-notes.md`.

## Results

Synchronous switch time, warm rounds, ms:

| Build | First switch | After 60 switches | Resorts per switch |
|---|---|---|---|
| stack tip (master behaviour) | 419 | 636 | 5 |
| + MR 129 | 175 | 405 | 1 |
| + MR 129 + one shared `DisabledViewFilter` | 124 | 132 (flat, 110 to 135 throughout) | 1 |
| + MR 129 + shared filter + integer exposure key | about 125 (mean of 12 warm rounds) | not run | 1 |

Integer exposure key on the stack tip alone (5 resorts): mean `set_comparator` time 190 ms against about 215 ms without it (-12%), sync 364 ms against about 390 ms.

## Where the time goes

Stack tip, share of `switch_to_library_page` (perf, 999 Hz, main thread, clean window):

- 58%: the five `set_comparator` resorts. Per the MR's analysis and the laps (x5 `view.set_comparator`, 153 to 168 ms in `base.switched_to` and 59 to 62 ms in `sync_sort`): `add_actions()` does `change_state()` on `SortBy` and `Sort` (two resorts, the first ascending so it reverses the list, the second reverses it back), then `sync_sort()` does `set_menu_sort_by()` and `set_menu_sort_order()` (two more `change_state()` resorts) and `set_view_comparator()` (one more). The last three act on an already-sorted list. I did not separately time each of the five. Inside them: exposure comparator 31% of the switch (of which the filename tiebreak is 18%), `g_object_ref`/`g_object_unref` about 14% each, GLib `DateTime` ref/difference/timezone smaller.
- 33%: `ViewCollection.filter_altered_items()`, two full passes over all items per switch (see below).
- about 6%: `update_common_actions`, properties.

With MR 129 the resort is 12% (22 ms) and the filter passes are 67%.

## The filter pass: a leak and a redundant pass (found while looking under the sort)

`LibraryWindow.switch_to_page()` calls `toggle_search_bar()` and `init_view_filter()`:

1. `toggle_search_bar(false)` calls `page.get_view().install_view_filter(new DisabledViewFilter())` ([src/library/LibraryWindow.vala:1230](../src/library/LibraryWindow.vala#L1230)). It is a new object every time, so `ViewCollection.filters` (a `HashSet`) gets one more filter on every visit, nothing removes it (only `ImportPage` calls `remove_view_filter`), and `install_view_filter()` runs a full filter pass each time. Evidence: sync time grows linearly, about +3.6 to +3.8 ms per switch on 60,000 photos (419 to 636 ms, 175 to 405 ms). Using one shared instance flattens it (110 to 135 ms over 60 rounds), because `install_view_filter()` returns early for a filter that is already installed. This also drops one of the two passes (175 to 124 ms on the first switch).
2. `init_view_filter()` calls `SearchFilterToolbar.set_view_filter()`, which calls `update()`, which always ends with `search_filter.refresh()`, a full pass, even if nothing in the filter changed. That pass is still there in the last two rows of the table and is probably most of the remaining 120 ms. Not investigated: whether it can be skipped safely, since `update()` also copies the shared toolbar state into the page's filter.

Whether real sessions hit (1) hard: a user who goes between pages many times in a session pays +3.6 ms per visit per 60k photos for every later switch to a page with the search bar hidden (the default) and a large view. Not yet checked on other page types (events, tags), only the Photos page.

## What this says about the sort

- The standalone benchmark (50,000 items, 0 to 30% ties) gave 38 to 60 ms per reversing resort and 5 to 17 ms per already-sorted resort. In the app, on one 60,000-item list, a reversing resort costs about 75 ms and an already-sorted one about 19 ms (from the laps: about 150 ms for the two reversing resorts in `add_actions()`, about 58 ms for the three already-sorted ones in `sync_sort()`). So the app is about 1.5 to 2 times the standalone model, which is plausible for 60,000 scattered objects, not a different order of magnitude. Earlier versions of these notes and my summaries said the app sorts two lists (base and visible); that was wrong for this library. `ViewCollection.visible` is a separate list only while a filter hides something, and here nothing is hidden, so each `set_comparator` sorts one 60,000-item list (`selected` is empty).
- A cached integer exposure key (`docs/sort-profile/int-exposure.patch`) saves about 12% of the resort. The filename tiebreak (collate key computed per comparison, only on ties) and GObject refcounting in the merge are bigger pieces. Not tried: caching the collate key, or a comparator that does not allocate.
- MR 129 is a sound fix for the part it targets (5 resorts to 1), but at 60,000 photos the larger remaining cost was not the sort.

## Not done / caveats

- I did not reproduce the MR author's 2.27 s. My master number is about 0.4 s for the same operation on a similar size. Their figure runs to "grid on screen", mine to idle, and their library has real thumbnails and metadata. They may also have switched many times before measuring, and my leak grows with visits.
- Nothing here is from a real library or the user's own data. Single run per configuration for the 60-round series.
- Branches are local only (worktrees in `.claude/worktrees/sort-*`): `bench/sort-pageswitch` (stack tip + harness + driver), `bench/sort-mr129` (+ MR 129), `bench/sort-ff` (+ shared filter, then a second commit with the integer key), `bench/sort-int-base` (integer key on the stack tip only). The `perf.data` files in `docs/sort-profile/results/` are large and untracked.

## Composite branch, and what a cheaper sort could be (2026-11-27)

Composite = fork PR #42 (filter leak) + upstream !129, !130, !134, !131 + fork PR #43 (skip unchanged filter refresh), local branch `joe/page-switch-work-refresh`. 60,000 photos, original library path. Synchronous `switch_to_library_page()` median 45 to 55 ms, to idle about 100 ms (master about 385 ms and growing). Laps (median of 30 switches, two runs): the one remaining resort 32 ms (inside `page.switched_to`, 34 ms), menubar + toolbar + `ready()` 9 ms. After the switch returns, from the profile (about 21 switches in the window, so per-switch ms are samples / 21): properties bar update about 27 ms, grid reflow about 14 ms, render about 14 ms. The resort of an already sorted list is the largest single item left, and an earlier lap of the same resort on the MR 129 build read 22 ms, so these numbers carry about +-30% run-to-run noise.

Sort model (`docs/sort-profile/sortbench2.vala` and `sortbench4.vala`, real `src/SortedList.vala`, 60,000 items, heap spread with junk allocations, comparators copied from `Thumbnail.vala`). The first run of this table was noisy and read about 1.6 to 2 times too high; the numbers below are the range over four later runs, medians of 5 each, ms:

| 25% ties | sorted input | reversed input | shuffled input |
|---|---|---|---|
| A0 current merge sort, current comparator | 11.5 to 13.0 | 47 to 49 | 61 to 62 |
| A0 + integer exposure key | 10.7 to 11.1 | 40 to 42 | 48 to 50 |
| A0 + integer key + cached collation key | 1.8 to 2.1 | 26 to 29 | 37 to 40 |
| A1 check for sorted or reversed first, then A0 | 2.6 to 3.3 | 2.8 to 3.3 | 38 to 42 |
| A2 flat key arrays + `qsort_with_data` | 5.7 to 7.7 | 4.9 to 6.9 | 12.5 to 18 |
| A3 same merge sort over raw pointers, cached keys (`sortbench4`) | 1.5 to 1.9 | 3.8 to 4.0 | 8.2 to 8.5 |

With 0% ties: A0 current 3.1 / 34 to 36 / 52 to 53; A0 with both caches 1.9 to 2.1 / 27 to 30 / 37; A3 1.4 to 1.5 / 4.1 to 4.5 / 7.6 to 8.2. In the app the sorted case costs about 32 ms against about 12 ms in the model with 25% ties (about 2.7 times), so the model underestimates the app.

Why reversed input is still 27 ms with cheap comparators: a reversed list makes every merge take all of the right run first, so the sort does about (n/2) log2 n compares (545,000 counted, 476,000 expected for 60,000 items), and the already-sorted shortcut (`cmp(array[mid-1], array[mid]) > 0`) never applies. The compares themselves are cheap: in a perf profile of that case `user_cmp` and the comparator wrapper are about 4% of the time. About two thirds is GObject type checking and reference counting (`g_type_check_instance_is_fundamentally_a` 27%, `g_object_unref` 13%, `g_object_ref` 8%, plus unresolved libgobject frames), because `merge()` copies owned `G` elements (`G left = array[..]`, `scratch[..] = left`, copying back), several ref/unref pairs per step. The same merge sort over raw pointers (A3) does the reversed case in 4 ms and the shuffled case in 8 ms, so the algorithm is fine; the reference counting is the cost. Ownership only has to change once per element, when the sorted array is written back to the list.

Reading: ties make an already sorted resort expensive (the filename tiebreak builds two collation keys per call); the integer exposure key alone barely helps; reference counting in `merge()` is the cost of any resort that really merges; the cheapest resort is none (skip, or reverse in O(n)).

Not measured, only estimated from the tie cost: the uncached filename compare costs about 0.7 us ((12 - 2) ms over the roughly 15,000 tie compares of the sorted case). `SortBy.FILENAME` uses that comparator as the primary key, so every compare pays it: roughly 0.3 s to reverse (about 450,000 compares) and 0.6 s to sort from scratch (about 900,000) 60,000 items. The model, not the app, and not measured for the filename criterion.

Aside, not verified: `SortedList.add_list()` and `add()` with more than one item run `merge_sort()` over the whole list plus the new items, for each batch. The 60,000-photo import spent 38.9 s of main thread in `main_flush_ready_sources` (800 calls, about 49 ms each); a full merge sort of a growing list per flush could be a large part of that.

### Other algorithms: pattern-defeating quicksort, adaptive merge, radix

Reference implementations: Rust 1.93.1 (`docs/sort-profile/sortbench-pdq.rs`), 60,000 items with unique 64-bit keys, objects spread over the heap, median of 15, ms. `sort_unstable` is pdqsort (ipnsort in recent versions), `sort` is an adaptive stable merge sort (driftsort). "ptr" sorts pointers by reading `(*p).key` in the comparator, "flat" sorts (key, index) pairs after reading the keys out once, "radix" is a 16-bit LSD radix sort of the flat pairs.

| | ptr unstable (pdq) | ptr stable (merge) | flat unstable | flat stable | flat radix |
|---|---|---|---|---|---|
| sorted | 0.07 | 0.07 | 0.11 | 0.09 | 0.67 |
| reversed | 0.08 | 0.06 | 0.10 | 0.09 | 0.66 |
| shuffled | 0.65 | 0.79 | 0.75 | 0.70 | 0.70 |
| sorted + 1% (600) unsorted at the end | 0.83 | 0.61 | 0.69 | 0.22 | 0.68 |
| sorted + 5 unsorted at the end | 0.66 | 0.39 | 0.61 | 0.18 | 0.68 |

pdqsort is as fast as anything on sorted, reversed and shuffled input, but it is not adaptive to "sorted plus a few new items at the end": it costs about as much as a shuffled input there, where the adaptive merge sort is 1.5 to 3.5 times faster. That shape is what a bulk add to a sorted view looks like (`SortedList.add_list()`).

Vala model with the same data shape (`sortbench5.vala`, cached collation key, medians of 7, three runs, ms):

| | current merge sort | raw-pointer merge sort | flat keys + radix + tie fix-up |
|---|---|---|---|
| sorted, 25% ties | 2.7 to 2.8 | 1.8 to 2.1 | 2.9 to 3.3 |
| reversed | 28 to 30 | 4.2 to 4.9 | 3.6 to 4.2 |
| shuffled | 39 to 43 | 9.0 to 10.1 | 3.9 to 4.3 |
| shuffled, 0% ties | 39 to 41 | 8.4 to 8.8 | 3.1 to 3.2 |

The Rust floor (0.7 ms) is about 5 times below the Vala model with flat keys: in Vala the comparator is an indirect call through the wrapper and the list is read and written through `Gee.ArrayList` with reference counting once per element. Radix costs about the same whatever the input order, which makes it a good first-sort algorithm but not a better one for the already-sorted case. All Vala variants were checked to produce exactly the same order as the current comparator.

### All four in one table (Vala model, same data, same checks)

`docs/sort-profile/sortbench6.vala`: 60,000 items, cached collation key, median of 7, three runs, ms. "Adaptive" is a simple natural merge sort over raw pointers (finds runs, reverses strictly descending runs, merges neighbouring runs; no galloping and no minimum run length, so it is not a tuned timsort). Every variant is checked to give exactly the order of the current comparator.

| 25% ties | current merge | raw-pointer merge | adaptive (raw) | flat radix |
|---|---|---|---|---|
| sorted | 2.0 to 2.3 | 1.6 to 1.7 | 1.4 to 1.7 | 2.7 to 3.0 |
| reversed | 26 to 30 | 3.9 to 4.6 | 1.5 to 1.9 | 3.6 to 3.9 |
| shuffled | 37.6 to 41.5 | 8.7 to 9.3 | 12.1 to 12.4 | 3.3 to 3.6 |
| sorted + 1% (600) tail | 5.3 to 5.9 | 2.1 to 2.5 | 4.0 to 4.3 | 2.6 |
| sorted + 5 tail | 5.1 to 5.4 | 1.9 to 2.2 | 1.8 to 2.1 | 2.5 to 2.8 |

With 0% ties the picture is the same (current 2.3 to 2.5 / 27 to 29 / 38 to 39 / 5.5 / 5.2; raw-pointer merge 1.6 to 1.7 / 4.4 to 4.5 / 7.8 to 8.6 / 1.9 to 2.1 / 1.8 to 1.9; radix 2.0 to 2.6 on every shape except 2.7 reversed and shuffled).

Reading: the raw-pointer top-down merge sort is the best all-rounder (at most 4.6 ms on every shape except shuffled, 9 ms). The simple adaptive version wins only on the reversed case, which the direction-flip shortcut in `DataSet` handles anyway, and loses on a tail of 600 items (many tiny runs). Radix wins only on shuffled input (about 5 ms better than the raw-pointer merge for 60,000 items) and is 1 to 2 ms slower on sorted input or a short tail, which are the common cases after the first load.

## Sorting changes as fork PRs (2026-11-27)

Fork draft PRs against `mainline`, all from upstream master b4963d49. Branches `joe/gitlab/*`. Local composite of all of them on top of the earlier work: `joe/page-switch-work-sort` (worktree `.claude/worktrees/page-switch-work`).

| PR | Branch | What | Depends on |
|---|---|---|---|
| #42 | view-filter-leak | one shared `DisabledViewFilter` | |
| #43 | skip-unchanged-filter-refresh | refresh the view only when the filter changed | |
| #44 | skip-sorted-resort | `DataSet.set_comparator()` does nothing for the same comparator and direction, reverses for the opposite direction; adds `sorted-list` unit test | |
| #45 | thumbnail-filename-key | cache the file name collation key per `Thumbnail` | |
| #46 | sorted-list-raw-pointers | `SortedList.merge_sort()` over plain pointers; reference-count tests | #44 |
| #47 | exposure-time-integer-key | `MediaSource.get_exposure_time_unix()` | |
| #48 | sorted-list-key-sort | optional `SortKey`, radix `resort_by_key()`; exposure and rating keys | #44, #46, #47 |

Measurements for #44 to #48: upstream master plus the bench driver, 60,000 JPEGs with exposure times unrelated to the order of the file names (`lib60k-shuf` in the corpus volume, kept library `run.fpmIgc`; its ratings were set to `id % 5` in the database, the original is `photo.db.pristine`), headless X at 2880x1800, `debugoptimized`. Median of 3 runs, sync ms of the menu action:

| | master | #44 | #45 | #44+#46 | #47 | #48 stack |
|---|---|---|---|---|---|---|
| same sort again | 50 | 0 | 9 | 0 | 50 | 0 |
| flip direction | 390 | 2 | 53 | 3 | 398 | 3 |
| change to exposure | 131 | 133 | 114 | 95 | 95 | 27 |
| change to rating | 154 | 148 | 145 | 124 | 146 | 28 |
| change to title | 59 | 59 | 61 | 36 | 55 | 37 |
| change to file name | 714 | 714 | 83 | 699 | 722 | 693 |

Page switch (first five switches, mean sync ms, three runs): master 452, 473, 526; #44 166, 188, 181.

What each measurement is for: the check in the driver (`SHOTWELL_BENCH_SORTCHECK`, `SHOTWELL_BENCH_FILTERCHECK`; 43 checks) passes on master and on every branch. Its sort part goes through all four criteria in both directions with the menu actions and verifies the order of the view against its own comparator, also after leaving and returning; it only means something on a library where the criteria give different orders, which `run.6TRj8A` (all orders equal) is not.

Corrections to earlier figures in this file: the raw-pointer variants in `sortbench4/5/6.vala` left one reference per item unreleased (casting the result of `list.get()` to `void *`), so their times are slightly optimistic; the real change in `SortedList` releases them and a reference-count test guards it.

Not done: the properties bar update (about 27 ms per switch at idle), the grid reflow and render after a switch, the rating getter's lock, and `SortedList.add_list()` re-sorting the whole list for every batch of adds.

### Reading the table above

The columns of the table are separate branches, not a stack. `#48 stack` is #44 + #46 + #47 + the key sort and does not contain #45, so its file name sort (723 ms) is as slow as master's (734 ms) while #45 alone is 84 ms. A measurement of everything together (the composite `joe/page-switch-work-sort`, which also has the earlier filter changes and the upstream MRs 129, 130, 131, 134) in the same session, sync ms, median of 3:

| | master | #45 only | #48 stack | all five |
|---|---|---|---|---|
| same sort again | 53 | 10 | 0 | 0 |
| change to exposure | 139 | 118 | 27 | 14 |
| change to rating | 166 | 154 | 30 | 28 |
| change to title | 57 | 65 | 36 | 33 |
| change to file name | 734 | 84 | 723 | 46 |
| flip direction | 412 | 53 | 3 | 2 |

The spread between runs is about 10%; the title figure of #45 (65 against 57) is that noise, the branch does not touch the title sort.

### What limited the file name sort (and a bug in the first #45)

The first version of #45 (`get_filename_collation_key()` returning an owned `string`) copied the cached key on every call, because Vala returns an owned copy of a field. A profile of the file name sort in the all-in-one build (`SHOTWELL_BENCH_SORTLOOP`, file name against exposure, so the input is shuffled relative to the file names) showed `malloc`, `cfree`, `g_malloc` and `g_strdup` at about 56% of the comparator. Returning `unowned string` removes them. Same session, interleaved, median of 3, sync ms:

| | master | #45 first version | #45 fixed | all five | all five, fixed |
|---|---|---|---|---|---|
| change to file name | 791 | 84 | 63 | 46 | 21 |
| flip direction | 410 | 57 | 37 | 2 | 2 |
| same sort again | 52 | 10 | 7 | 0 | 0 |

What is left in the 21 ms (profile of the merge sort for the file name criterion): about 880,000 comparisons (n log2 n - 1.25 n for 60,000 shuffled items) at about 25 ns each; the merge loop itself about half of the samples, `strcmp` of two collation keys a quarter, the key getter and the comparator wrapper the rest. There is no integer key for a string criterion: the first eight bytes of the collation key of `IMG_nnnnnn` names are the same for every photo, so a prefix key would leave one run of equal keys for the comparator to order.

Not done: `MediaSourceItem.get_natural_collation_key()` (the title sort) is declared as returning an owned `string` as well, so it copies the cached key on every comparison; changing it to `unowned string` is the same one-word fix, and I have not measured it. The title sort is 33 to 58 ms in the tables above.

### Full table after the two key getter fixes (2026-11-27)

One interleaved session, median of 3 runs, sync ms of the menu action, 60,000 photos (`run.fpmIgc`). `#45 -ttl` is #45 with only the file name key getter fixed, `#45` also has the title key getter fix; `all -ttl` and `all five` are the composite without and with it. The spread between runs is about 15%.

| | master | #44 | #45 -ttl | #45 | #44+#46 | #47 | #48 stack | all -ttl | all five |
|---|---|---|---|---|---|---|---|---|---|
| same sort again | 55 | 0 | 5 | 8 | 0 | 52 | 0 | 0 | 0 |
| change to exposure | 152 | 146 | 128 | 147 | 90 | 101 | 27 | 11 | 12 |
| change to rating | 153 | 166 | 150 | 171 | 117 | 176 | 33 | 30 | 29 |
| change to title | 59 | 60 | 59 | 49 | 34 | 64 | 36 | 35 | 20 |
| change to file name | 766 | 747 | 58 | 63 | 702 | 758 | 741 | 23 | 25 |
| flip direction | 406 | 2 | 43 | 38 | 3 | 417 | 4 | 3 | 2 |

The title key fix takes the title sort from 59 to 49 ms alone and from 35 to 20 ms on top of the other changes.

### The order checks in the driver were weaker than I wrote (2026-11-27)

`run_sort_check` (the "31 checks" quoted in the first versions of the PR descriptions) looked up the `SortBy` and `Sort` actions once and kept using them after leaving and returning to the page. `Page.switched_to()` adds the page's actions to the window again each time, which replaces the action objects in the map, so after the first iteration the stored objects were detached and `change_state()` on them did not change the live menu. Most of its iterations therefore only re-checked an unchanged view. The timing runs (no page change between sorts) and the shared-setting check (which looks the actions up again) were not affected.

Replaced by `run_strong_sort_check` and `run_events_check` (`sortcheck5.py`): fresh action lookups, assertions on the live menu state and the direction flag of the view, and on the order of every neighbouring pair against the comparator of the criterion itself; for the page of the largest event and for the events directory too. 290 checks in one process plus 8 for the shared setting (which has to run in its own process, because it expects to start on the Photos page): all pass on master, master + MR 129, and the tips of fork PRs 44 to 48. A build of PR 44 with the reversal turned into a no-op fails 10 checks in the media pages part and 16 in the events part. The test sections of PRs 44 to 48 say this now.

### Sorts per page switch by page type, and the viewer return (2026-11-27)

`ordering_changed` signals of the view while the page is shown (three switches each; `SHOTWELL_BENCH_COUNTS`): master 5 / 0 / 5 (Photos page / events directory / page of one event), master + MR 129 1 / 0 / 1, fork PR 44 alone 2 / 0 / 0. The events directory is a `CheckerboardPage` that sorts only in its constructor and when its direction is changed; an event page is `EventPage : CollectionPage : MediaPage`. PR 44 alone leaves two reversals on the Photos page because its library default is descending, and `add_actions()` re-adds the `Sort` action as ascending before it applies the setting; the event default is ascending, so it has none; MR 129 removes the transient state itself.

Viewer return (`SHOTWELL_BENCH_CURSOR`): a photo is opened in the viewer, `set_library_photos_sort(true, 4)` is called while it is shown, and `switch_to_library_page()` returns as Escape does. Master, master + MR 129 and PR 44 all give: the photo is the only selection, it is the cursor, the page is in file name order; the photo is not in view. The control without the setting change has it in view on all of them. `CheckerboardPage.switching_from()` unselects everything on every page change, so only the viewer path (where `EditingHostPage` selects the displayed photo in the parent view) reaches the cursor code of `MediaPage.switched_to()`; going to another page and back does not.
