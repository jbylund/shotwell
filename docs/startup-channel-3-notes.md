# Channel 3 notes: the photo and event objects, and the maps that find them

Branch `joe/startup/ch3-objects` (on `origin/joe/startup/base` merged with `origin/joe/bench-fingerprint`). Every claim says whether it is MEASURED (I ran it), READ (from the code) or GUESS.

## Commits

| Commit | What |
|---|---|
| merge of `origin/joe/bench-fingerprint` | the harness and the fingerprint of the sidebar and of one view |
| `7291842f` bench: fingerprint: a hash over every photo's fields and every event's | **the extension of the fingerprint**, own commit on top of the merge; touches only `src/BenchmarkImport.vala` and one `#if BENCHMARK` accessor in `src/Event.vala` |
| `1674c33e` Event: Read the media of all events at once at start-up | change 1 |
| `d1161b06` Collections: Fill the maps of a big batch of media on other threads | change 2 |

A third change (the import rolls on the thread of the master files) was measured, did not help, and is not on the branch (it is kept in the local branch `tmp/ch3-c3`; see below).

## The extension of the fingerprint

`FINGERPRINT=1` now also prints, in `startup_fingerprint`: `photo_fields_hash` (sum over every photo of an FNV-1a hash of: photo id, source id, master path, master file size, timestamp, exposure time, event id, import id, rating, flags, orientation, width, height, file format, md5, title, comment, indexable keywords, basename, trashed, offline, gps, editable-file flag), `photo_order_hash` (the source ids in the order the collection holds them), `event_fields_hash` (sum over every event of: event id, source id, raw name, comment, primary source id, media count, start and end time, indexable keywords, and a hash of the source ids of its view **in the order of its view**), `event_order_hash` and `event_media` (sum of the counts). The per-object hashes are added, so the sum does not depend on the order of the collection; the order is the separate hash.
- MEASURED: my first version hashed the order of `Event.get_media()` (a hash set order) and the baseline gave a different value on each run, so the fingerprint was not a check. The version above hashes the order of the event's view (sorted by the comparator, ties by the order added) and the baseline gives the same value on every run (2 runs at 100,000 photos, and all runs at 500,000 and 1,000,000).
- Baseline values: 100,000 photos: `photo_fields_hash 025010c129c014b6`, `event_fields_hash 7eb93eb40e084d23`; 1,000,000 photos: `photo_fields_hash 6307f99da05c294d`, `event_fields_hash 896d1b278da4d2f3`, `sidebar_hash 0c95fc6e20427108` (40,395 rows), `view_hash 84bbe116eb2b53cd`, 33,325 events. The sidebar and view hashes at 100,000 photos equal the ones in `startup-channels.md`.

## Profile of the channel on the baseline (1,000,000 photos)

Method: timers (`get_monotonic_time`) around the phases of `LibraryPhoto.init`, `Event.init`, `DataCollection.add_many` and inside `notify_contents_altered`, printed on stderr (`phase-timers.patch` holds the first set; the finer ones were of the same kind). MEASURED, one run per set, the timers add some cost of their own (about 10 calls of 30 ns for each photo in the finest set), so the finest numbers are an upper bound. `perf` with DWARF stacks loses the frames inside Gee and GLib (57% of the samples have no frame of the application), so the profile by function cannot give these numbers; the timers can.

| Phase (seconds, 1,000,000 photos, start-up 19.5 to 20.5 s) | s | Notes |
|---|---:|---|
| `PhotoTable.get_all()`: SQLite and the `PhotoRow` of each row | 0.7 to 1.05 | 32 columns, 9 strings, 2 `DateTime` for each row |
| the `LibraryPhoto` objects (constructor loop of `LibraryPhoto.init`) | 0.27 | |
| `global.add_many(all_photos)` | 3.5 to 3.9 | split below |
| of which `internal_add_many` (ordinals, `DataSet` hash set and sorted list; `src/core`) | 0.35 | channel 2's file |
| `notify_items_added` | 0.2 | |
| `notify_contents_altered` | 2.4 to 2.9 | split below |
| `notify_membership_changed` (the indexable keywords: `get_title`, `get_basename`, `get_comment`, `down()`) | 0.3 | |
| `Event.init` (33,325 events) | 1.8 to 2.1 | split below |
| `global.add_many(events)` | 0.02 | |

`notify_contents_altered` of the photo collection, 1,000,000 photos (finest timers): `LibraryPhotoSourceCollection` part 1.4 s: `filesize_to_photo.set` (a `TreeMultiMap<int64?, LibraryPhoto>`) 0.70, `get_editable_file` and the connect of `editable_replaced` 0.27, `get_raw_developer_files` and the connect of `raw_development_modified` 0.18, `photo_to_master_filesize.set` 0.14, the raw rows 0.03. `MediaSourceCollection` part 1.35 s: `by_master_file.set` 0.41, `get_master_file` (a `File` for each photo) 0.15, the connect of `master_replaced` 0.32, the import roll (a boxed `ImportID` into a tree set and a multimap) and the flagged check 0.36.

`Event` constructor, 33,325 events, 1,000,000 media: one SQL query on `PhotoTable` and one on `VideoTable` for each event, with the ids returned as `printf`ed source id strings 0.5 to 0.53; parsing the strings and looking the media up 0.22 to 0.24; making 1,000,000 `ThumbnailView` 0.11; `view.add_many` of the event's own `ViewCollection` 0.98 to 1.04 (`src/core`, channel 2's file); the rest (signal connects, keywords) 0.11.

READ from the code: the two connects of `LibraryPhotoSourceCollection` and the one of `MediaSourceCollection` are instance-method handlers, so Vala makes them `g_signal_connect_object`, which also puts a weak reference on the collection for each connection (3,000,000 of them); this is likely the `g_datalist_id_update_atomic` and `g_pointer_bit_lock_and_get` of the profile (GUESS, not isolated).

## The floor of the channel (MEASURED, `floor.c` and `floor.out`)

A C program on the same database (1,003,000 rows, the same `SELECT`): stepping through all rows and reading every column and keeping nothing 0.52 to 0.68 s; the same with one struct for each row, 9 `g_strdup` and 2 `GDateTime` 0.57 to 0.77 s; 1,000,000 `GObject` of 352 bytes 0.03 s. So reading the rows and making the objects is about 0.6 to 0.8 s at the least; the Vala path takes `get_all` 0.7 to 1.05 plus the objects 0.27, about 1.0 to 1.3 s. **The row to object path is within a factor of 1.5 of its floor; the room in this channel is in what happens when the photos are added to the collections (2.4 to 2.9 s of maps and signal connects), and in the events.**

## Changes, each alone on the baseline

`import_start_s`, seconds, monitor on, 3 runs interleaved (builds in rotation), medians; the individual runs are in `startup-channel-3/*.txt`. Fingerprint (all of it, with the extended hashes): **one value for every build and every run at 500,000 and at 1,000,000 photos, equal to the baseline's** (and equal at 100,000 photos for the baseline and change 1). Unit tests: 5 of 5 pass (`build.sh --test`).

| Build | 500,000 photos | 1,000,000 photos |
|---|---|---|
| baseline | 9.38 (9.31 to 9.39) | 19.50 (19.09 to 20.10); a second set 19.63 (19.16 to 19.66); the first set had one run of 25.38 while other jobs were running, not counted |
| change 1 alone: events read at once | 9.04 (9.02 to 9.20), -0.34 | 19.55 (19.47 to 19.57) against 19.78, 25.38, 20.24 of the same rotation: about -0.7 (the base of that rotation is disturbed) |
| change 2 alone: maps of a big batch on threads | 8.72 (8.69 to 8.95), -0.66 | 18.17 (17.77 to 18.74), -1.3 to -1.6 |
| **changes 1 and 2 (the branch)** | **8.45 (8.25 to 8.53) against 9.15 (9.09 to 9.20), -0.70 s, -7.7%** | **18.16 (18.16 to 18.21) against 19.63 (19.16 to 19.66), -1.47 s, -7.5%** |
| change 2 and the import rolls on the thread (not kept) | 9.02 (8.87 to 9.40) | 18.64 (18.11 to 18.77) |

The effects do not add up fully (change 1 about 0.7 s and change 2 about 1.5 s alone, 1.5 s together at 1,000,000 photos): MEASURED, the reason is not known (GUESS: the main thread is the critical path in `notify_contents_altered` and the work moved to threads shrinks only as far as the work left on the main thread).

### Change 1: `Event`: read the media of all events at once (`1674c33e`)
`Event.init()` made, for each event, one query on `PhotoTable` and one on `VideoTable`, turned every id into a source id string and parsed it again. Now `MediaSourceCollection.create_event_media_index()` reads `SELECT event_id, id FROM PhotoTable ORDER BY event_id, id` once (the index on `event_id` covers it; READ: `PhotoEventIDIndex`), the events take their range by binary search (`EventMediaIndex.add_media_of_event`) and look the media up by numeric id. Same media in the same order as before (the query of one event returned its rows in id order, which is the order of the index); events made after start-up still ask the database for their media. Files touched outside the channel's list: one method in `src/video-support/VideoSourceCollection.vala` (the abstract method must be implemented there).

### Change 2: the maps of a big batch on threads (`d1161b06`)
For a batch of 10,000 or more photos with no removals, `LibraryPhotoSourceCollection.notify_contents_altered` fills `filesize_to_photo`, `photo_to_master_filesize`, `photo_to_editable_filesize` and `photo_to_raw_development_filesize` on one thread (`add_filesizes`) and `MediaSourceCollection.notify_contents_altered` fills `by_master_file` on another, while the main thread connects the signals and fills the other maps; each thread is joined before the method returns. The maps are filled from the same photos in the same order, each map by one thread only. The photos and the events are still made on the main thread. READ: nothing else reads these maps while the batch is added (the call happens inside `DataCollection.add_many`, on the main thread, before it returns). Thread safety of what the threads read: the getters of `Photo` (`get_master_photo_row`, `get_editable_photo_row`, `get_raw_development_photo_rows`) take the photo's lock; GObject reference counts are atomic (READ, not stress-tested). Small batches (import) run as before, on the calling thread.

### Tried and not kept: the import rolls on the thread of the master files
Moving the import roll map and the set of import ids to the thread that fills `by_master_file` made no gain (500,000: 9.02 against 8.72 for change 2 alone; 1,000,000: 18.64 against 18.17; within the noise or worse) and is not on the branch.

## What I did not do, and why

- **Signal connects (3 for each photo, about 0.3 to 0.45 s of the main thread at 1,000,000 photos, READ and measured as timers):** the collection could be called by the photo directly in place of a signal connected for each photo. That changes the mechanism of `editable_replaced`, `raw_development_modified` and `master_replaced` (the order of handlers, who else may connect) and touches `Photo.vala` in several places, where `joe/import-v2` rewrote 656 lines. Not done; it is the largest thing left on the main thread of this channel's maps.
- **Pre-sized maps:** libgee 0.8 `HashMap` and `HashSet` have no initial capacity, so a map cannot be sized before it is filled without replacing the type. `Gee.HashMap` resizes are 1% to 2% of the samples of the baseline (from the brief). Not done.
- **`filesize_to_photo` as a hash map:** a `TreeMultiMap` insert takes 0.7 us; a hash multimap would be faster but would change the iteration order of `fetch_by_matching_backing` and `get_basename_filesize_duplicate` (today the order of a tree of object pointers, which is arbitrary but not the same). I did not change an order that a caller might see.
- **Reading the rows on a worker thread** in step with building the photos: the floor measurement says the whole row path is 1.0 to 1.3 s against 0.6 to 0.8 s at the least, so the most it would give is about 0.3 s, and `LibraryPhoto`'s constructor and `validate_orientation` use the same database connection (a second connection would be needed). Not done.
- **Indexable keywords** (0.3 s in `notify_membership_changed`): they are read by search and the sidebar, so they cannot wait (the brief's rule); `prepare_indexable_strings` is in `src/core` (channel 2). Not changed.
- **`Event.view.add_many`** (1.0 s of the event constructor): a `ViewCollection` for each of 33,325 events, in `src/core/ViewCollection.vala` and `DataSet`; channel 2's files.

## Found in other channels' areas (for their owners)

- `src/core/DataCollection.vala` `add_many` signals (`notify_items_added`) 0.2 s and `internal_add_many` 0.35 s for 1,000,000 photos; a second `add_many` of 1,000,000 happens for the views (0.55 s `items_added`, 0.42 s membership: MEASURED, one run).
- `Event.view.add_many`: 1.0 s in the 33,325 per-event `ViewCollection`s (see above).
- The profile by function with DWARF stacks (`PERF_STARTUP=1`) loses the frames below Gee and GLib calls: `library_photo_source_collection_real_notify_contents_altered` is seen in 51 of 9,814 samples although the timers show it takes 2.4 s. Use `PERF_MODE=fp` or timers.
- Two noise notes: other agents' jobs raise a run (one baseline run of 25.4 s at 1,000,000 photos); the runs above are interleaved and the sets show the baseline at 19.1 to 20.2 s.

## Commands

```
# build (the source must be a git ref; the lock for the build)
SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 python3 -c 'import fcntl, subprocess, sys; f = open("/tmp/shotwell-bench.lock", "w"); fcntl.flock(f, fcntl.LOCK_EX); sys.exit(subprocess.call(sys.argv[1:]))' build-aux/bench/build.sh NAME REF
# measure (interleave builds yourself), with the fingerprint
OUT=out FINGERPRINT=1 docs/import-measurements/run-startup.sh run NAME up-1000000 1
# unit tests
build-aux/bench/build.sh --test NAME REF
# floor
gcc -O2 -o floor floor.c $(pkg-config --cflags --libs glib-2.0 gobject-2.0 sqlite3) && ./floor PHOTO.DB
```
The baseline of this channel is `7291842f` (the fingerprint extension on top of `origin/joe/startup/base` and `origin/joe/bench-fingerprint`); the other changes are on top of it.
