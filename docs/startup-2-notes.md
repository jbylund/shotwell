# The second start-up pass, on the composite (notes, 2026-12-02)

The goal is `startup-goal-2.md`; the history is `startup-time-notes.md`. Branch `joe/startup2/main` (from `origin/joe/composite-v2` a2caf844) holds the tooling, the kept changes and these notes; each change is also on its own branch from the baseline, `joe/startup2/NAME`, which is what was measured alone. Builds: `s2-base` (the baseline: the composite with the tooling commits, which change only the benchmark code), `s2-conn`, `s2-fold`, `s2-ev`, `s2-props`, `s2-sort`, `s2-fs` (one change each), `s2-all` (the kept changes together). Snapshots `cv2t-100000`, `cv2t-500000`, `cv2t-1000000`, made by the composite; nothing here changes what the database holds, so no new snapshots.

## Summary

- **Kept: two changes** (`s2-all` = both on the composite). Start-up (`import_start_s`, which is the time the window is presented, correction 1), medians of the undisturbed runs of the last session, interleaved with the baseline, fingerprint equal in every run:

  | Photos | Baseline | `s2-all` | Change | Peak RSS |
  |---:|---:|---:|---:|---:|
  | 100,000 | 0.99 s | 0.89 s | -10% | 538 to 455 MB (-15%) |
  | 500,000 | 4.78 s | 4.26 s | -11% | 2,250 to 1,809 MB (-20%) |
  | 1,000,000 | 9.39 s | 9.00 s | -4% (n=2; see below) | 4,443 to 3,534 MB (-20%) |

  1. The collections no longer connect three handlers to every photo (`joe/startup2/connects`): -3.8% at 1,000,000 photos, -9.0% at 500,000, -571 MB at 1,000,000.
  2. The folders branch hears of a replaced file from the collection, not from each photo (`joe/startup2/folders`): -3.6% at 1,000,000, -8.3% at 500,000, -252 MB.
- **Reported, not kept** (no gain above the noise at 1,000,000 photos): the presort of each event's media (work package 1), the properties summary with `foreach` (the properties are computed before the window, correction 2), one sort at `add_actions`, the first photo for fullscreen without a list.
- **The floors, measured** (work package 0): the rows of 1,000,000 photos are read in 0.21 s (step) to 0.60 s (every column into structs) and made into objects with two maps in 0.83 s in C; the application reads the rows at that floor (0.8 to 1.1 s) and spends 3.0 to 3.6 s on its photo objects and their collections. The window is presented at `import_start_s` and drawn 0.1 s later; after it, the main thread stays busy for about 2 s but never blocked for long, so the window can be used from its first frame.
- **At 1,000,000 photos the gain is smaller than at 500,000 and the measurements are noisy**: the host was shared with other heavy processes (an LLM server, disk scans, a video call) for most of the afternoon, two of four runs of `s2-all` at 1,000,000 were disturbed, and the baseline's quiet runs moved from 8.84 to 8.98 s (session 3) to 9.31 to 9.47 s (the last session). The two changes measured alone gave -3.8% and -3.6% in the same session; together -4.2% in the next one. Whether the effects overlap at 1,000,000 photos or the 1,000,000 runs are noisier than they look is not settled; a quiet machine and 5 runs each would settle it. The profile of `s2-all` (below) shows the 1.1 s of signal connects gone and the folders branch from 0.97 to 0.25 s.
- **What is left is structure** (the views and `Thumbnail`s of every photo, the per-event views, the properties of the whole page): only building less at start-up removes it, which is the owner's decision; numbers in the last sections.

## Corrections to what was known

1. **`import_start_s` is the time at which the window is presented.** `BenchmarkImport.start()` is called in `library_exec()` right after `library_window.present()` (`src/main.vala`), and it reads the clock first (read from the code; measured: the uprobe on `library_window_present` fires 0.01 s before `import_start_s` in every run). The work after the window (the monitor's discovery, `MetadataWriter`) is **not** in `import_start_s`. The steady-state profile of `startup-time-notes.md` recorded about 2 s after the window (5,327 samples at 499 Hz is 10.7 s for an `import_start_s` of 8.68 s), which is where its "the window is shown at about 81%, 7.0 s" came from; the window is shown at `import_start_s`.
2. **The basic properties of the page are computed before the window**, in `LibraryWindow.load_configuration()` (the action `CommonDisplayBasicProperties` changes state while the window is built), 0.63 s at 1,000,000 photos, not after it.
3. **The photo fields hash of the fingerprint was different in every run** (4 values in 4 runs at 100,000 photos, monitor on or off, on the baseline and on `composite-v2h`): it read the XXH3 from a field of the temporary `ContentHashes` that `get_master_hashes()` returns, inside the `printf` arguments, and Vala frees the temporary before `printf` reads the string, so the hash took freed bytes. Found by dumping the line of every photo of two runs (`FINGERPRINT_DUMP`) and comparing them. Fixed in e99a1b6a; the photo fields hashes of `startup-goal-2.md` (`32ac668d2b0931bd` at 1,000,000, `f26ce8344d1a904f` at 100,000) are not reproducible. New baseline values: 1,000,000 photos `33978dfcdf3de283`, 500,000 `6a4a1bd0b993441e`, 100,000 `2f6921b2cfd3fb13`; every other hash of the goal is reproduced (sidebar, view, photo order, event fields, event order).
4. "`AppWindow` construction (GTK) 8.2%, 0.71 s, not Shotwell's own work": most of it is `LibraryWindow` instance init, whose field initialisers build the folders branch (0.97 s) and the events branch (0.58 s) (profile of the baseline, 10.88 s run).
5. **The seed differs from a real library in two ways that this pass met** (read from the snapshot with SQLite): all 1,000,000 photos have **one import id** (`count(distinct import_id)` is 1), so `MediaSourceCollection.import_rolls`, a `TreeMultiMap`, puts all of them in one `TreeSet` (0.35 to 0.40 s at 1,000,000 photos; a library with many imports has many small sets); and the 33,325 events fall in **63 months over 7 years**, 3,000 to 4,000 events in a month, so each month of the events branch is a `TreeSet` of thousands of entries whose comparator reads two start times (0.46 s for the grafts). A real library of 1,000,000 photos spans more years. Both are left as they are (one seed for every build) and not optimised for.

## Work package 0: the floors (measured)

**Rows and objects in C** (`docs/import-measurements/rowfloor.c`): the `SELECT` of `PhotoTable.get_all()` on a copy of the 1,000,000-photo database (468 MB, page cache warm, in the benchmark container), three interleaved repetitions of each mode:

| What | Seconds for 1,000,000 rows |
|---|---:|
| step through the rows, no column read | 0.21 |
| read every column into a malloc'd struct (strings copied, two `GDateTime`) | 0.60 |
| the same into a `GObject` per row | 0.62 |
| and a `GHashTable` entry from the id | 0.64 to 0.84 |
| and a second entry from the file path | 0.83 (peak RSS 675 MB) |

The application's `PhotoTable.get_all()` is 0.78 s in the profile of the baseline and 1.07 s in the profile of `s2-all` (the same code; the two runs differ in their disturbance), so the rows are read at the floor. `Library.Photo.init` as a whole is 3.6 s (baseline) and 3.0 s (`s2-all`): the objects and their maps cost 4 to 5 times the floor of "rows into objects with two maps". Peak RSS of the application at 1,000,000 photos is 4.4 GB on the baseline against 0.68 GB for the rows and objects in C.

**The time at which the window is shown** (`WINDOW_PROBE=1`: uprobes on `main`, `bench_counters_init`, `library_window_present` and GTK's `gsk_renderer_render`, recorded system-wide with the `exec` of the process). Baseline, 1,000,000 photos, three runs: `present()` at 9.07, 9.12 and 9.12 s from `BenchCounters.init()`, `import_start_s` 9.08, 9.13 and 9.13 s; 500,000 photos: 4.31 s (`import_start_s` 4.32 s); 100,000: 0.92 s. From `exec` to `main()`: 0.015 to 0.022 s. **The first frame is rendered 0.10 to 0.12 s after `present()`** (four runs at 1,000,000 photos without the fingerprint). With `FINGERPRINT=1` it is 2.2 s later, because the fingerprint is computed synchronously between the two: never read `first_frame_s` from a run with the fingerprint.

The last session, 1,000,000 photos, without the fingerprint, interleaved (`final-window-probe-lines.txt`):

| Build | `present()` (`window_s`) | First frame (`first_frame_s`) | `import_start_s` |
|---|---:|---:|---:|
| `s2-base` | 9.43, 9.70 s | 9.52, 9.81 s | 9.44, 9.71 s |
| `s2-all` | 9.09, 8.62 s | 9.20, 8.71 s | 9.10, 8.63 s |

The first frame follows `present()` by 0.09 to 0.11 s in every run, so a change of `import_start_s` is the same change of the time until the window is drawn.

**In a desktop session: not measured.** This machine has no Linux desktop; the harness runs a headless weston with the pixman renderer.

**After the window** (profile of the baseline, monitor on, the 1,066 samples after `present()`): the main thread is busy for 2.0 s of the next 2.7 s, of which the monitor's discovery (`DirectoryMonitor.notify_directory_files`, `file_info_map_update`) 0.68 s, the bookkeeping of the main loop (`g_main_context_prepare`, `check`, `g_source_iter_next`) 0.65 s, and the benchmark's own one-file import and its "Last Import" page about 0.45 s. The main loop is not blocked by it for long: in every run, during the import no callback is longer than 7 ms (`main_loop_lag`, ticks of 5 ms at high priority), and after it there is one stall of 0.17 to 0.19 s (`main_loop_lag_after_completion`) in every build. So the window can be used from its first frame, 0.1 s after `present()`.

## The changes (work packages 1 to 5)

Each measured **alone on the baseline**: three interleaved runs per session, builds in rotating order, `FINGERPRINT=1`, monitor on. **The machine was disturbed** by other processes of the host for much of the afternoon (an LLM server using 100 to 200% CPU in bursts, `du` and `ugrep` scans, a video call): runs of the same build differ by up to 2.5 s at 1,000,000 photos when that happens, against 0.05 s when the host is quiet (the baseline's three probe runs: 9.08, 9.13, 9.13 s). The wrapper (`s2run.sh`, in the scratchpad, not committed) logged the peak %CPU of the other processes of the host during every run (`host=`) and waited, up to 2 minutes, for a quiet host before each run. **Rule, set before looking at the result:** a run with `host` of 150 or more is disturbed and left out of the median (it is listed in brackets). Some disturbance does not show in the 2-second samples (a baseline run of 10.51 s at `host=94`), so these medians are noisier than the 3% threshold needs; the effects below that are kept are larger than the spread of their runs, the others are not.

Session 3 (the host quiet for most of it; 1,000,000 photos; each change alone against the baseline; `--max-host 150`):

| Build | Change | Median | Against baseline | Runs (disturbed in brackets) | Fingerprint |
|---|---|---:|---:|---|---|
| `s2-base` | baseline | 8.98 s | | 8.98 8.84 10.51 | baseline |
| `s2-conn` | work package 2 | 8.64 s | -3.8% | 8.64 8.47 8.76 | equal |
| `s2-fold` | work package 3 | 8.66 s | -3.6% | 8.87 8.27 8.66 | equal |
| `s2-ev` | work package 1 | 9.26 s | +3.1% | 9.26 8.88 10.89 | equal |
| `s2-props` | the properties | 9.10 s | +1.3% | 9.10 9.14 8.49 | equal |
| `s2-sort` | work package 4 | 8.80 s | (n=1) | 8.80 [11.50] [10.92] | equal |
| `s2-fs` | work package 4 | 9.11 s | +1.4% | 9.05 9.16 [11.77] | equal |

The last session (500,000 photos; and 1,000,000 for `s2-sort` again):

| Build | Median | Against baseline | Runs | Fingerprint |
|---|---:|---:|---|---|
| `s2-base`, 500,000 | 4.78 s | | 4.78 4.83 4.56 | baseline |
| `s2-conn`, 500,000 | 4.35 s | -9.0% | 4.56 4.35 4.23 | equal |
| `s2-fold`, 500,000 | 4.38 s | -8.3% | 4.29 4.48 [4.32] | equal |
| `s2-base`, 1,000,000 | 9.39 s | | 9.39 9.31 9.47 [10.52] | baseline |
| `s2-sort`, 1,000,000 | 9.35 s | -0.4% | 9.26 9.86 9.35 [9.70] | equal |

The 500,000-photo runs of session 3 were all disturbed but one round and are not used (raw lines kept). Sessions 1 and 2 (`session1-disturbed-lines.txt`, `session2-disturbed-lines.txt`) ran under the load described above and are kept only as a record: they gave the same sign for the two kept changes and the same peak RSS.

### 1. The per-event `ViewCollection` (work package 1)

**What the views are for** (read from `src/Event.vala`, `src/core/ViewCollection.vala`, `src/events/`): each event holds a `ViewCollection` of a `ThumbnailView` for each of its media, sorted by exposure time, which is used for the start and end time (first and last), the primary source (first unrejected), the media and their count, `get_view_for_source` when a media leaves, the change signals of the event (`items_added`, `items_removed`, `items_altered`, which tell the `EventSourceCollection` and re-sort on a new exposure time), and as the source that the page of an event mirrors (`mirror_photos`, `ViewCollection.mirror`). A `DataView` belongs to one collection, so the views of the library page cannot serve here; **one lighter structure (a sorted array of the media with the same signals) could serve everything but the mirror**, and the event page would then have to be fed some other way. That is a change of what is built (1,000,000 fewer `DataView` objects and 33,325 fewer `ViewCollection`s, each with its `DataSet`, `SortedList`, source map and filter set): Event.construct is 1.07 to 1.25 s at 1,000,000 photos, of which the view, its construction and its filling are about 0.9 s. **Not done; for the owner.**

**What was tried** (`joe/startup2/event-presort`, 80adbc67): the sort of each event's view merges (0.35 s at 1,000,000 photos, of which `sorted_list_merge` 0.22 s) because the media of an event come in the order of their ids; ordering them first by the whole seconds of the exposure time (an integer that `Photo` keeps), with a stable merge sort of indices, lets the view's own stable sort only check them. The order of the view is the same (both sorts are stable, the key is monotone in the comparator, and media that the comparator finds equal have the same key; fingerprint equal). Measured: no gain that shows above the noise (session 3: 9.26 s against 8.98 s, runs 9.26, 8.88, 10.89). **Reported, not kept.** The rest of `Event.construct` is the construction of 33,325 `ViewCollection`s (0.14 s, `g_type_create_instance`), the lookups of the media (0.14 s) and the views' notifications (0.10 s).

### 2. The signal connects of each photo (work package 2): kept

`MediaSourceCollection` connected a handler to `master_replaced` of every media it holds, and `LibraryPhotoSourceCollection` to `editable_replaced` and `raw_development_modified`: 3,000,000 closures and handlers at 1,000,000 photos (`g_signal_connect_data` 0.85 s in the profile of the baseline: `handler_insert` 0.44 s, `signal_parse_name` 0.20 s). Change (`joe/startup2/connects`, 9b5f0af3): `MediaSource.notify_master_replaced()`, `Photo.notify_editable_replaced()` and `notify_raw_development_modified()`, through which every emission of those signals goes (read from the code: there is no other emitter), call the collection the media is a member of and then emit the signal. The order is the one the handlers had (the collection's handler was the first connected; the folders branch's came after it; the holding tanks hold media that have no membership and keep their handlers). The windows where "connected" and "member" differ are inside `DataCollection.add_many` and `remove_marked` themselves (membership is set before `notify_contents_altered(added)` and cleared before `notify_contents_altered(removed)`), where no file is replaced. **Peak RSS at 1,000,000 photos: 4,424 MB to 3,853 MB (-571 MB).** Measured alone: -3.8% at 1,000,000 photos (8.64 against 8.98 s, three runs each, session 3), -9.0% at 500,000 (4.35 against 4.78 s, the last session); fingerprint equal in every run.

The `Thumbnail`'s two connects to `Tag.global` that the goal mentions do not show in the profile of the composite (no `g_signal_connect_*` under `thumbnail_construct`); not looked at further.

### 3. The folders branch (work package 3): kept

The branch connected `master_replaced` of every photo with `g_signal_connect_object` (which also watches the closure: `g_cclosure_new_object`, `invalid_closure_notify`), 0.40 s at 1,000,000 photos. The media collections already emit `master_file_replaced(media, old, new)` after updating their own map, which is when the branch's handler ran (nothing else listens to it; read from the code). Change (`joe/startup2/folders`, e1af9e1e): the branch connects to that signal once per collection. **Peak RSS -252 MB.** What is left of the branch (0.25 s in the profile of `s2-all`) is the lookup of each photo's folder by its path (`add_entry`: the hash map lookup 0.14 s, `get_path` and `get_dirname`). Measured alone: -3.6% at 1,000,000 photos (8.66 against 8.98 s), -8.3% at 500,000 (4.38 against 4.78 s, two undisturbed runs); fingerprint equal.

### 4. The sort and the views of the page (work package 4)

- **The sort at `add_actions`** (`joe/startup2/sort-once`, 32c2aa81): `MediaPage.add_actions()` changed the state of `SortBy` and then of `Sort`; each ran `on_sort_changed()`, so the 1,000,000 views of the library page were sorted by key in the default direction, ascending (0.17 s), then reversed (0.10 s), and the configuration was written twice, the first time with the wrong direction. The change sets both states and sorts once. Measured: -0.4% at 1,000,000 photos (9.35 against 9.39 s, three undisturbed runs of the last session) and one undisturbed run of 8.80 s in session 3; the reversal it removes is 0.10 s in the profile, 1%, below what these runs can show. **Reported, not kept.** It also stops the write of the wrong direction to the configuration, which is a reason to take it on its own merits; the owner decides.
- **The first photo for fullscreen** (`joe/startup2/fullscreen-first`, 370531cd): `update_common_actions` made a list of every `LibraryPhoto` of the page to take its first (0.19 s); `ViewCollection.get_first_source_of_type()` stops at the first. Measured: +1.4% at 1,000,000 photos (9.11 against 8.98 s, two undisturbed runs); the profile item is 0.19 s, 2%. **Reported, not kept.**
- `sorted_list_add_sorted_batch` and the merge sort under the library page (0.10 s of 1.8 s; the views come in the order of the order-added comparator, so it only checks), `Thumbnail` construction (0.35 s; its constructor reads dimensions, name and comment once since channel 2), `CoreTracker.include_uninclude` (0.33 s: `MediaAccumulator.include` reads `get_master_file_format()` twice per photo, about 0.05 s to gain): **not changed**; the sorted list is not this pass's file, and the rest is below 1%.
- The search filter (0.29 s, `install_view_filter` over 1,000,000 views for an empty filter): left as the earlier pass decided.

### 5. After the window (work package 5): measured, not changed

The basic properties are not after the window (correction 2), so they are here: **the properties of the whole page** (`joe/startup2/properties`, 9e79960a): the summary of every view took an iterator and called `next()` and `get()` through the Gee interfaces; the change hands the views to it with `foreach()`, which `TieredList` implements over its leaves. Measured: +1.3% at 1,000,000 photos (9.10 against 8.98 s, runs 9.10, 9.14, 8.49). The 0.30 s under `gee_iterator_next` are probably the cache misses of reading 1,000,000 cold views and sources, which `foreach` also pays (a guess: not profiled on `s2-props`). **Reported, not kept.** Computing them when the pane is first drawn, or not over the whole page, is a change of what is done at start-up: for the owner (0.5 to 0.63 s at 1,000,000 photos, before the window).

The monitor's discovery and the rest of the main loop after the window keep the main thread busy for about 2 s but in callbacks of at most a few milliseconds (above), so making them cheaper would not change the time until the window can be used, only the CPU of those 2 s. Not changed. Candidates if the owner wants the CPU: `DirectoryMonitor.notify_directory_files` yields to the main loop with one `Idle.add` per file, so each file costs a main loop iteration with its `prepare` and `check` over all sources (0.65 s); several files per iteration would cost less but changes the interleaving of the `file_discovered` signals of directories explored at the same time (a change of when an event is emitted; for the owner).

## No new hang (definition 5)

No run of this pass took more than 60 s (the wrapper's timeout is 180 s including the wait for the lock; no run hit it). No class without a base class is added by these changes. The shim (`SHIM=1`, `/builds/shim.so` built from `g_type_register_shim.c`) on `s2-all`, 1,000,000 photos, monitor on: **128 registrations of fundamental types, all on the main thread, none failed** (`startup-cv2t-1000000-s2-all-1.shim.txt`).

## The profile of the result (definition 3)

`s2-all`, `cv2t-1000000`, monitor on, `PERF_STARTUP=1 PERF_MODE=fp`, read with `shotwell-bench:p8dbg2` (which has the symbols of libgee), cut at the first sample in `library_window_present`: `import_start_s` 8.67 s, 4,159 samples before the window. Against the profile of the baseline (one run of 10.88 s, disturbed; shares are comparable, seconds are share times `import_start_s`):

| Part | Baseline | `s2-all` | What it is |
|---|---:|---:|---|
| Library page: a view and a `Thumbnail` for every photo | 1.95 s (17.9%) | 1.79 s (20.7%) | `view_collection_monitor_source_collection` |
| Rows (SQLite) | 0.78 s (7.2%) | 1.07 s (12.4%) | `PhotoTable.get_all`, at the floor of 0.6 to 0.8 s |
| Photo objects | 0.28 s | 0.25 s | `Library.Photo` construction |
| Maps of the collections, per photo | 1.43 s (13.1%) | 0.61 s (7.1%) | of it `import_rolls` 0.35 to 0.40 s (one import id in the seed) |
| All `g_signal_connect_data` / `_object` | 0.85 + 0.25 s | 0.00 + 0.04 s | |
| `Event.construct` | 1.25 s (11.5%) | 1.07 s (12.4%) | the per-event `ViewCollection` (above) |
| `EventSourceCollection.init` | 0.23 s | 0.19 s | |
| Folders branch | 0.97 s (8.9%) | 0.25 s (2.9%) | path lookups |
| Events branch | 0.58 s (5.3%) | 0.29 s (3.4%) | `TreeSet` of thousands of events in a month (seed) |
| Sidebar graft (the rows) | 0.70 s | 0.63 s | `associate_wrapper`, the names of the events (each formatted twice, 0.26 s) |
| Basic properties of the page | 0.63 s (5.8%) | 0.50 s (5.7%) | before the window (correction 2) |
| Layout, switch to the page | 0.80 s | 0.72 s | of it the sort at `add_actions` 0.23 to 0.27 s, the empty search filter 0.29 to 0.31 s, the first photo for fullscreen 0.19 s |
| `MetadataWriter.init` | 0.23 s | 0.19 s | |
| All adds to `DataSet` and `SortedList` | 0.65 s | 0.53 s | (overlaps the rows above) |
| `Thumbnail` construction | 0.37 s | 0.35 s | (inside the library page) |

The parts overlap where they nest. Raw dumps: `docs/import-measurements/startup2-2026-12-02/` (the tables of `prof.py` and `proftree.py`; the `.perf.data` files are not committed).

## What is left, and the owner's decisions (with numbers)

At 1,000,000 photos the window of `s2-all` is presented at 8.6 to 9.1 s and drawn 0.1 s later. What is left before it, from the profile above, and what only a change of what is built would remove:

1. **The views and `Thumbnail`s of the library page for every photo: 1.8 s.** Building the views of a page when it is first shown, or only for the rows on screen, is the largest item; the floor of the rows and objects (0.6 to 0.8 s) says that the rest of `Library.Photo.init` and the page, about 5 s, is derived structure.
2. **The per-event views: about 0.9 s** of `Event.construct`'s 1.1 s, and 1,000,000 `DataView`s of memory (a lighter structure, or building an event's view when its page is shown).
3. **The basic properties of the whole page: 0.5 to 0.6 s**, computed before the window because the pane is visible by default; computing them when the pane is first drawn would take them out of start-up.
4. The rows and the photo objects (1.0 to 1.3 s) are at or near their floor.
5. Smaller, in the code of this pass and not changed: the names of the events formatted twice in the sidebar (0.26 s), the empty search filter (0.29 s), `import_rolls` in a `TreeMultiMap` (0.35 s in the seed, less in a real library), `MetadataWriter.init` (0.19 s).

## Commands

```
# from ~/scratch/shotwell-startup2 (the scripts of this worktree)
SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test s2-all joe/startup2/main
OUT=DIR FINGERPRINT=1 docs/import-measurements/run-startup.sh run s2-all cv2t-1000000 3
OUT=DIR WINDOW_PROBE=1 docs/import-measurements/run-startup.sh run s2-all cv2t-1000000 1   # window_s, first_frame_s
OUT=DIR SHIM=1 docs/import-measurements/run-startup.sh run s2-all cv2t-1000000 1            # registrations by thread
OUT=DIR PERF_STARTUP=1 PERF_MODE=fp IMAGE=shotwell-bench:p8dbg2 docs/import-measurements/run-startup.sh run s2-all cv2t-1000000 1
docker run --rm -v shotwell-bench-builds:/builds -v DIR:/p shotwell-bench:p8dbg2 \
    sh -c 'perf script -i /p/startup-cv2t-1000000-s2-all-1.perf.data -F time,ip,sym > /p/all.script'
python3 docs/import-measurements/prof.py DIR/all.script --until library_window_present --seconds IMPORT_START_S --kids library_exec
python3 docs/import-measurements/proftree.py DIR/all.script IMPORT_START_S 4 0.5 library_window_construct
python3 docs/import-measurements/startup-table.py --max-host 150 s2-base DIR/lines.txt
# the floor of the rows (in the benchmark container, on a copy of the snapshot's database)
gcc -O2 -o rowfloor docs/import-measurements/rowfloor.c $(pkg-config --cflags --libs glib-2.0 gobject-2.0 sqlite3)
./rowfloor photo.db hash2 3
```

The raw STARTUP lines of every session, disturbed ones included, are in `docs/import-measurements/startup2-2026-12-02/` (`session1-disturbed-lines.txt`, `session2-disturbed-lines.txt`, `session3-lines.txt`, `final-session-lines.txt`, `final-window-probe-lines.txt`, `window-probe-baseline-lines.txt`), with `rowfloor-1000000.txt`, the shim log and the profile tables.

## Not done, and why

- A desktop session (no Linux desktop here).
- The lighter per-event structure, lazy views, properties on first draw, batching the monitor's discovery: changes of what is built or of when events are emitted, for the owner (numbers above).
- The sorted list and the TieredList were read, not changed (not this pass's files). No file of the import was changed; `Photo.vala` and `MediaDataRepresentation.vala` were changed only in the notifications of their collections (work package 2 needs them, as the goal says).
- A profile of `s2-props` to confirm why `foreach` gains nothing.
- More rounds on a quiet machine: the decisions above that rest on 1 to 3 undisturbed runs say so.

## What three redesigns would give: skip experiments (2026-12-02, evening)

To size the owner's decisions by wall time rather than by profile shares, three throw-away builds on top of `s2-all` each leave out one part of start-up (local branches `joe/startup2/x-*`, commits marked EXPERIMENT, not pushed: each breaks the part it leaves out). 1,000,000 photos, 4 interleaved rounds, no fingerprint (it differs by design), every run completed its one-file import. The host was busy for most of the session and all four runs of `s2-all` were above the cutoff of 150, so the table uses every run (`skip-experiments-lines.txt`); the runs of each build were made under the same mix of conditions.

| Build | What it leaves out | Median | Against `s2-all` | Runs | Peak RSS |
|---|---|---:|---:|---|---:|
| `s2-all` | | 8.58 s | | 9.68 8.40 8.76 8.35 | 3,531 MB |
| `x-page` | the library page's view (no `monitor_source_collection` in `Library.MainPage`): the upper bound of a virtual page | 5.87 s | **-2.7 s (-32%)** | 5.85 5.77 5.89 6.35 | 2,942 MB |
| `x-evbranch` | the events' sidebar rows at start-up (no `add_event` loop in `Events.Branch`): the upper bound of rows built when a year or month is opened | 7.86 s | -0.7 s (-8%) | 7.76 7.95 8.11 7.73 | 3,449 MB |
| `x-events` | the views of each event: a sorted list of its media for the count, the times and the primary source; the 33,325 empty `ViewCollection`s are still made | 8.44 s | -0.14 s (-2%) | 8.38 8.50 8.06 8.75 | 3,354 MB |

Against the undisturbed runs of `s2-all` of the last session (8.62 to 9.10 s), `x-page` is 2.8 to 3.2 s less. What it says:

1. **The library page is a third of start-up at 1,000,000 photos** (about 3 s). A virtual page keeps a cost of its own (the order of the photos, the thumbnails on screen), so its gain is somewhat below that, but it is the largest by far.
2. **The events' sidebar rows are worth more than their profile share** (0.7 s against 0.29 s for the events branch in the profile; the rows' share of the tree graft and the formatting of the names are in it).
3. **A lighter per-event structure alone is not worth a redesign**: 0.14 s measured, perhaps 0.3 to 0.5 s with the empty collections and the `DateTime` comparisons of the sort removed as well.

**The three together** (`joe/startup2/x-all3`, the three experiment branches merged; local, not pushed): 1,000,000 photos, 4 interleaved rounds with `s2-all` and `x-page`, every run completed its import (`all-three-cuts-lines.txt`):

| Build | Median | Against `s2-all` | Runs | Peak RSS |
|---|---:|---:|---|---:|
| `s2-all` | 8.31 s | | 8.52 8.02 8.68 8.11 | 3,529 MB |
| `x-page` | 5.67 s | -2.6 s (-32%) | 5.46 5.44 5.92 5.89 | 2,948 MB |
| `x-all3` | **4.27 s** | **-4.0 s (-49%)** | 4.12 4.27 4.40 [4.43] | 2,691 MB |

The two cuts of the events give 1.4 s together on top of the page's, more than the 0.85 s they gave one at a time; why is not looked at (a guess: the smaller working set leaves fewer cache misses in what remains). These are upper bounds: a virtual page and rows built on demand cost something of their own, so 4.5 to 5 s at 1,000,000 photos is a realistic target for the two redesigns that matter (the page and the events' rows), against 8.3 to 9.0 s now.
