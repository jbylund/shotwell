# Channel 2 notes: the collections and the views of the pages (2026-12-02)

Branch `joe/startup/ch2-collections-views` on `joe/startup/base`. Every claim says MEASURED, READ (from the code) or GUESS.

## Result

Final branch against the baseline, same build recipe (extended fingerprint overlay), 3 interleaved runs, medians of `import_start_s`, MEASURED:

| Photos | Baseline | Branch | Change |
|---:|---:|---:|---:|
| 100,000 | 1.83 s | 1.56 s | -15% |
| 500,000 | 9.07 s | 7.55 s | -17% |
| 1,000,000 | 19.07 s | 15.62 s | -18% |

Fingerprint equal in every run (counts, sidebar rows and hash, size and order hash of the open page, and the extended part: events hash, no-event count, pages hash). Unit tests: 6 of 6 pass (`data-collection` is new).

## Each change alone on the baseline (MEASURED, 3 interleaved runs, medians, fingerprint equal)

| Change | 500,000 | 1,000,000 |
|---|---:|---:|
| baseline | 9.35 | 19.81 |
| 1 frozen views in a list, per-view signals only if someone listens | 9.12 (-2%) | 18.69 (-6%) |
| 2 monitors and filters read once, not for each source or view | 8.02 (-14%) | 17.16 (-13%) |
| 3 Thumbnail constructor reads dimensions, name, comment once | 9.35 (0) | 19.36 (-2%, noise 0.5 s) |
| 4 DataCollection without a hash set of its objects | 9.34 (0) | 19.39 (-2%, noise 0.5 s) |
| all four (see Result) | | |

Tried and removed because alone they were inside the noise (MEASURED): reading the three text-visibility properties once per batch in `CheckerboardItem.notify_membership_changed` (19.64 against 19.81 s); an open addressing `Int64ObjectMap` for `DatabaseSourceCollection` (19.57 against 19.65 s). Both are in git history of this work only as local branch `joe/startup/ch2-v1`.

Raw lines: kept in the scratchpad of the run; rerun with the commands below.

## Profile of the channel on the baseline, 1,000,000 photos

perf (DWARF, 6,873 samples, main thread; frames below Gee and GLib are lost, so inclusive shares are lower bounds; seconds = share of 19.8 s): `data_collection_real_add_many` 16.9% (3.3 s, includes the source collection's `notify_contents_altered`, channel 3), `view_collection_monitor_source_collection` 11.8% (2.3 s), `view_collection_add_sources` 5.9%, `view_collection_filter_altered_items` 5.1%, `on_view_filter_refresh` 1.8%, `view_collection_real_add_many` 2.4% (event views), `sorted_list_real_add_all` 1.7%, `thumbnail_construct` 1.6%, `library_main_page_construct` 2.7%.

Timers in the code (MEASURED, one run, baseline): 
- Source collection `add_many` (1M photos): contains 136 ms, internal 378, items_added 216, **contents_altered 2,603 (MediaSourceCollection / LibraryPhotoSourceCollection, channel 3)**, membership 309 ms.
- No Event view: scans 1M sources, **869 ms**, 0 items. Last Import view: scans 1M sources, **764 ms**, 1 item.
- Library view: **fill 3,504 ms** (creating views 1,956; `add_many` 1,535 of which base 1,252 and filter 213), then **thaw 614 ms** (1M queued `item_view_altered` signals), membership notification 410 ms.
- After the changes (build with the same timers, one run): No Event 140 ms, Last Import 143 ms, Library fill 2,102 ms, thaw 24 ms.

## What each collection and view is for (READ, plus the timers)

- `LibraryPhoto.global` (1M photos): the source collection; DataSet = sorted list + (before) hash set; maps by key and by file in the subclasses.
- Library page view (1M `Thumbnail`): the open page. `No Event` view collection (`EventSourceCollection.init`): photos without event, for the Events page; it scans every photo. `Last Import` page view: scans every photo for the last import id. One `ViewCollection` per event holds that event's `ThumbnailView`s (1M in total; channel 3 reports about 1.0 s for those `add_many`).
- Only the Library page is in the window's page map at "library ready" (extended fingerprint: `pages` 1).

## Built for nothing at start-up (report, not changed)

The Last Import page view scans all 1M photos (0.76 s on the baseline, 0.14 s now) to hold 1 photo, and the No Event view scans 1M to hold 0 photos (0.87 s, 0.14 s now). EVIDENCE: timers above. Neither can be skipped without building them later, which the owner has ruled out. The Library view `Thumbnail`s register two signal handlers each on `Tag.global` (`g_signal_connect_object`, 2M connections) whose bodies return at once while the thumbnail is not exposed: connecting on first exposure would be exact but is a "build later" decision (not measured, GUESS: a few hundred ms).

## What I did not do

- Presized or custom maps for `ViewCollection.source_map`: its iteration order is visible through `get_sources()`, so replacing it changes behaviour; the node allocation and resizes are about 0.15 to 0.2 s (timers, GUESS for the share).
- The sort of the 1M-element list is in `SortedList` (other session).
- Predicate of the search filter (`on_view_filter_refresh`, 1.8%): needs per-view state, exact only by calling it for every view.
- Merging the passes over the 1M objects (`internal_set_visible`, `notify_items_added`, membership): each pass costs 30 to 60 ms warm, GUESS 0.1 to 0.15 s together.
- `ViewCollection` has no unit test of its own: it depends on `DataView`, `DataSource` and Gtk through `util.vala`. The new test covers `DataCollection` (membership, removal, copy of the DataSet).

## Found in other channels (MEASURED with the timers)

- `LibraryPhotoSourceCollection.notify_contents_altered` / `MediaSourceCollection.notify_contents_altered` (`src/Photo.vala` about 4773, `src/MediaDataRepresentation.vala` about 528): **2.4 to 2.6 s** at 1M (by_master_file, import rolls tree map and tree set, filesize multimaps, editable and raw maps). Channel 3 reports it filled on threads.
- `MediaSource.notify_membership_changed` calls `update_indexable_keywords` for each photo (0.25 to 0.3 s for the membership pass).
- Per-event `ViewCollection` construction in `Event` (33,325 views, 1M `ThumbnailView`): channel 3's, about 1.0 s.
- Interaction with channel 3's branch: my files are `src/core/{DataCollection,DataSet,DataObject,DataView,ViewCollection}.vala` and `src/Thumbnail.vala`; no overlap with `Event.vala` or the maps; the DataCollection change makes `contains()` depend on `DataObject.is_member_of`, which also covers the per-event collections.

## The floor of the channel

`docs/startup-channel-2-floor.vala` (compile with `valac --pkg gee-0.8 --pkg gio-2.0 -X -O2 floor.vala SortedList.vala`), MEASURED in the container, objects allocated one after the other (warm caches, so a lower bound): 1,000,000 objects 37 ms; `Gee.HashSet.add_all` 43 ms; `Gee.HashMap.set` 37 ms; ArrayList copy 17 ms; `SortedList.add_all` in order 24 ms, on a random key 131 ms. The structures of a collection plus a view cost about 0.3 s there against about 2 s for the Library view in the application (cache misses on cold photo objects, `Thumbnail` construction, signals).

## Rerun

- Build: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --overlay FINGERPRINT-BRANCH NAME REF` (build-aux/bench from `joe/bench-fingerprint`). The extended fingerprint is `docs/startup-channel-2-fingerprint.patch` applied on `joe/bench-fingerprint` (local branch `joe/startup/ch2-fingerprint`).
- Measure: `FINGERPRINT=1 OUT=DIR docs/import-measurements/run-startup.sh run BUILD up-1000000 1`, builds interleaved, 3 rounds.
- Timers: temporary `get_monotonic_time()` prints in `DataCollection.add_many`, `ViewCollection.monitor_source_collection`, `add_sources` (not committed).
