# Start-up time against the size of the library (running notes, started 2026-12-01)

What it is: seconds from the start of the process to the start of the benchmark import (`import_start_s` in the JSON of `p8.sh`): the library is read from the database, the window, the sidebar and the pages are built, the application settles. Headless (weston), no thumbnails of the seeded photos, database on the container's file system, monitor on. Not an import cost, but it is what a user with a large library waits for at every launch. Related: `library-size-profile-notes.md` (import against library size), `library-size-handoff.md`, `page-switch-profile-notes.md` (the cost of switching pages with 60,000 photos).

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
- **What is left is linear:** about 18 s at 1,000,000 photos. From a profile of the whole process at that size (start-up is 18.3 of the 23.6 s recorded; shares are of the whole process, `v2sb`): `data_collection_real_add_many` 11.6% (the photos are added to the collections and views), `folders_branch_on_media_contents_altered` 8.7% (the folders branch of the sidebar), `view_collection_monitor_source_collection` 6%, `library_photo_init` 5.1% (the rows are made into objects), `library_window_construct` 2%. The callers of these in the profile are `library_photo_init`, `library_main_page_construct`, `folders_branch_construct`, `library_window_instance_init`. **Not yet a profile of the start-up window alone**, so this is a first look.

## Not known

- Which part of the 18 s is the database read, which the objects, which the views and the pages. A profile of the window from the first sample to `import_start_s` at 1,000,000 photos (image `shotwell-bench:p8dbg`, see `.agents.d/profiling.md`) answers it.
- Whether it is the same on a real library with thumbnails and a desktop session (the pages build more, not less).
- Whether the user sees the window before the 18 s are over (the benchmark measures until the library is ready, not until something is on the screen).
- The start-up of upstream at 500,000 and 1,000,000 photos, and of the old import (not run; extrapolating the quadratic would give minutes).

## Next

1. Profile the start-up window at 1,000,000 photos and list the items by inclusive time; look first at the folders branch (one tree entry per folder, rebuilt on each change of the collection) and at how the views are filled (one `add_many` or per photo).
2. Re-measure after PR 66 on upstream alone (`up-sb` against `up-base50284cf0`, sizes 100,000 and 500,000), since the user-visible gain of PR 66 is probably the start-up and not the import.

## Ideas, not justified by a profile yet (2026-12-01)

- **Lazy loading by date partition.** Start-up is about 18 microseconds per photo because every photo becomes an object in every collection and view. Loading the newest years first and the older ones when the user scrolls to them or searches could take the start-up of a large library from seconds to almost nothing. Tags, events, search, counts and the sidebar all assume that every photo is in memory, so this is a deep change; decide it after the profile of the start-up window shows which share is rows, objects, views and pages.
- **Partitioning in SQLite** (a table per year or `ATTACH`ed files): no native support; every query, id and relation of Shotwell assumes one `PhotoTable`. The database is 6% to 9% of the main thread of an import at 1,000,000 photos, of which the key compares are about 2%, so it would recover a few percent of the import. Not worth it for the import; for start-up the reads are better served by lazy loading than by the layout of the file.
- **Context for the import curve:** the seeded test uses 27 KB files, where the main thread is the limit (1,550 files/s at 1,000,000 photos). Real photos are limited earlier by the decode (about 600 files/s for JPEGs, about 130 for RAW), so a user at that library size sees the start-up and the responsiveness of the window, not the import rate. The size of real libraries is not measured here.
