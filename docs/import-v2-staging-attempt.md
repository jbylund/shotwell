# Staging the import, then naming on the main thread: what was tried, and why it was reverted (2026-12-03)

Item 7 of `import-v2-structure-goal.md`, built, measured and reverted at the owner's decision. The code is on the branch `joe/import-v2-staging-attempt` (on the fork), four commits on top of `b09265b7` (item 5 of the structure round):

| Commit | What |
|---|---|
| `ecb5e739` | The staging, the naming on the main thread, the adoption of the thumbnails, the removal of the thumbnail writer, and the clean-up at start-up |
| `fb8b1547` | `crash-check.sh` (it is on `joe/import-v2-structure` as `4c77d329`, made to check the code without staging) |
| `7c3b8276` | The comment of the pipeline for that code |
| `2be2ec4d` | The final names stay blacklisted until the photo is in the collections |

Read this before you try the idea again. The numbers are measured unless they say otherwise.

## The idea

Each file of an import went through two concurrency models. First the pipeline read it, analyzed it and copied it into the library on a worker. Then, once the row existed, a `ThumbnailWriterJob` on `Workers` wrote its thumbnails, because their names come from the row's id. A camera download claimed its names in the library on the dispatcher, before its bytes were written, so a request had a "claimed, not written" state that a folder copy did not have. And the copy of a folder file was named by `generate_unique_file()` on whichever worker got there first, so two files with the same name and date were numbered in the order the workers finished, not in the order of the files.

The idea was to make all of that one step. The workers write everything (the copy, the camera JPEG of a pair, the development of a RAW file and the thumbnails) into a staging folder. The main thread then gives each file its final name, in the order of the files and in the same step that makes the row, and renames the thumbnails to the names of the row's id. The library directory would then never hold a file of the import that has no row.

## What was built

- **Staging.** `ImportStaging` gives each file of an import a folder of its own, in a hidden folder of the library directory (`<library>/.shotwell-import/<import id>/<sequence>/`) and of the thumbnail cache (`<cache>/thumbs/.shotwell-import/…`). The library folder is on the file system of the final names, and the `DirectoryMonitor` skips hidden folders when it scans and watches (read from `DirectoryMonitor.vala`, lines 902 and 957). Each file keeps its own name in its folder, so a development written next to its staged RAW file has the name it would have had.
- **What a final name is made from.** `StagedFile` records it: the name and the time that pick the date folder (as `generate_unique_file()` takes them, now `LibraryFiles.placement_time()`), or "next to the master" for a development (named from the master's final name, `RawDeveloper.development_basename()`) and for the camera JPEG of a pair (which keeps its own name).
- **Naming without renaming over a file.** `ImportNaming.move_unique()` uses `link()` to the final name, which fails if the name is taken, and then `unlink()`s the staged name. On a file system without hard links it falls back to `renameat2(RENAME_NOREPLACE)` (`src/util/rename-noreplace.c`, because the C build has no `_GNU_SOURCE`), and then to the old claim and a rename over it. The suffixes `_1`, `_2` are the ones `generate_unique_file()` gives. `import-naming-test` forces each of the three ways and checks which one ran.
- **Thumbnails.** `ThumbnailCache.stage_encoded()` and `stage_pixbufs()` write them on the worker, with the same encoder the writer used. `adopt_staged()` renames them to the id's names once the row exists. A thumbnail that could not be written refused the file in `write()`, with the result the writer used to report.
- **Downloads.** `download()` claimed nothing. It said where its bytes were to be staged and what the names were made from.
- **The writer stage.** Deleted: `ThumbnailWriterJob`, `import_workers`, `ready_thumbnails`, `flush_import_jobs()`, `max_outstanding_import_jobs` and `ThumbnailWriter.vala`.
- **Clean-up.** The staging of an import was deleted when it ended. What a killed process left was deleted at start-up, before the library is loaded (`ImportStaging.remove_leftovers()` in `main.vala`).

The main-thread budget had been set from a microbenchmark of exactly these system calls (`docs/import-measurements/rename-2026-12-02/`): about 30 µs per file with `link()`, on an idle disk. The owner set the limit at +50 µs per file, with a target of 35 to 40.

## What it showed

### What worked

- **Equivalence.** Against `struct-base`, the default matrix differed only in ways that were expected. 5 runs of `collide` (two folders' files with the same names) gave one list of names, numbered in the order of the files. The baseline numbers them in the order its workers finish, so it differs from that list.
- **A killed import.** `crash-check.sh` found 30 staged files (`rawjpeg600`, killed after 1.5 s) and 43 (`real3k`, killed after 0.7 s). All were deleted at the next start and none was imported; the row counts did not change, and `invariants.py` found no problem.
- **The camera** (`cam2-import.sh`, gPhoto's `disk:` camera, 99 RAW+JPEG pairs, 14 runs with the order alternated). It was not slower: the median run time was 2,317 against 2,328 ms when the build ran first, and 2,824 against 2,914 ms when it ran second. 11 of the 14 runs had 0 differences.

### The expected differences

- **`_embedded.jpg` files that only the baseline has.** For some DNG files, `RawDeveloper.develop()` with `EMBEDDED` claims the name of the development (creating the file empty), fails before it writes the image, and returns no row. The empty file stays next to the RAW file. These are the "known unreferenced developments" that `invariants.py` accepts (109 of them in `raw600`). With staging, the empty file stayed in staging and was deleted. Found with a benchmark-only switch that keeps the staging (`SHOTWELL_BENCHMARK_KEEP_STAGING`) and temporary logging.
- **Staging paths in the reports of files that failed after they were written.** These are the failed lazy downloads, and the AVIF files of `formats-good`, whose thumbnails cannot be written. The owner's view: a file that is not imported should be reported by its source in any case. That holds without staging too.
- **Collisions numbered in file order** (above).

### The LibraryMonitor race was not fixed by it

The goal assumed that a file appearing in the library in the same step as its row would be known to the monitor. It was not. In both builds, the monitor logged "Unknown file … could be matched with N photos" 24 times per camera run, for the camera JPEGs of pairs. The monitor looks for a file in the library's collections, not in the database, and the collections get the photo only when `flush_ready_sources()` hands it over: every 10 photos, or at the end of the import.

Keeping each final name blacklisted until then (`2be2ec4d`) took the lazy `real3k` case to 0 thumbnails made again in 3 runs (the baseline made 4 in one of its 3). On the camera, the warnings went to 16, against 29 for the baseline, and 2 of 14 runs still differed by 3 thumbnails. What is left was not traced.

This finding holds for the code as it is (#73 and the structure round). A name that the import writes into the library has to stay blacklisted until its photo is in the collections, not just until the write is done.

### The main thread, over the limit

Interleaved with `struct-base`, 3 runs, load 5 to 12:

| Case | Main thread, ms per file | Files/s |
|---|---|---|
| `real3k` | 0.519 against 0.264 (+255 µs) | 565 against 592 |
| `raw600` | 1.250 against 1.136 (+114 µs) | 113.5 against 118.7 |
| `rawjpeg600` | 1.611 against 1.524 (+87 µs) | 272 against 277 |
| P8 (3,000 into 100,000) | 0.827 against 0.643 (+184 µs) | 1,355 against 1,612 (−16%) |
| `real3k`, lazy jobs | 0.338 against 0.246 | 467 against 510 |

Probes on `real3k` (2 runs, a build with probes added): `process_prepared_file` was 385 to 388 µs per file against about 160 in the baseline. Of the increase, placing the staged files (the date folder, `link()` and `unlink()`, the blacklist) cost 65 to 85 µs, renaming the 3 thumbnails cost 86 to 113 µs, and about 50 µs was not traced.

The microbenchmark measured about 30 µs for the same calls on a disk that was doing nothing else. During a real import, the workers write about 3 GB/s into the same file system. Each metadata call on the main thread then appears to wait on the ext4 journal, at about 30 µs per rename instead of 3 to 5. That explanation is a guess from the probes; it was not measured on its own (for example with `perf` or `/proc/<pid>/wchan`).

All of this was measured inside the Docker Desktop VM, on a volume mounted with `noauto_da_alloc`. A native disk might behave differently.

### Where the throughput was lost, and why the estimate missed it

| Case | What it is | Files/s, baseline against staging |
|---|---|---|
| P8 | 3,000 JPEGs of 27 KB into a library of 100,000 photos | 1,612 against 1,355 (−16%) |
| `real3k`, lazy jobs | 3,000 photos of 2.5 to 3.8 MB, as the camera's stand-in imports them | 510 against 467 (−8%) |
| `real3k` | the same photos, from a folder | 592 against 565 (−5%) |
| `raw600` | 600 RAW files | 118.7 against 113.5 (the runs overlap) |
| `rawjpeg600` | 600 RAW+JPEG pairs | 277 against 272 (the runs overlap) |

The estimate before the work said the throughput would not change, because the main thread had room: at `real3k` it is 15 to 17% busy (0.27 ms per file at about 590 files/s). That was checked on `real3k` only. In P8 the baseline's main thread is already saturated: `main_thread_busy_fraction` is 1.05 to 1.08, at 0.64 ms per file and about 1,630 files/s, because each small file costs the main thread the lookups and the commit into a large library, and the workers have little to do for a 27 KB file. There, every microsecond added to the main thread is lost throughput. At `real3k` the main thread kept room and the import still lost 5%; the renames probably competed with the workers' writes on the file system (a guess). The RAW sets are bound by the workers' decoding, and lost nothing that the spread of the runs shows.

A second try must be measured at P8 first: it is the case where the main thread is the bottleneck.

## Why it was reverted

It was over the owner's limit of +50 µs per file by a factor of 2 to 5, and cost 16% of the files/s at P8. The owner chose to revert it rather than raise the limit, keep only the staging of the library files, or add a stage.

## If you try again

The design was right about the order of the names, the claim state, what a crash leaves, and one concurrency model. Its mistake was where the file system calls ran: on the main thread, which is the bottleneck at P8, while the disk is busy.

### Two things are handed out, for different reasons

- **The names of the files in the library** (the date folder, the name, a `_1` suffix): the workers choose them today as they write (`generate_unique_file()`). Item 7 moved them to the main thread so that a collision is numbered in the order of the files, and so that a file appears only with its row. That cost about 75 µs per file. The second reason is now covered without it: the written files stay blacklisted until the photo is in the collections (`5c5254a4`), and the journal of the import deletes what a killed process wrote and did not register (`ImportJournal`).
- **The ids of the rows** (`PhotoTable.id`, `VideoTable.id`: `INTEGER PRIMARY KEY` without AUTOINCREMENT, so SQLite gives max(id) + 1 at the insert). The thumbnails are named after them (`thumb%016llx`, `video-%016llx`), which is the only reason the thumbnails wait for the row: the `ThumbnailWriterJob` stage, or item 7's three renames (about 100 µs per file).

### The ids before the row: the way that keeps the main thread out of it

If a worker knew the id of the row before the row exists, it would write the thumbnails under their final names in `write()`, the `ThumbnailWriterJob` stage would go, and the main thread would do nothing more than it does now. Two ways to give the id early:

1. **A counter.** An atomic counter, seeded with max(id) + 1 when the table is opened; a worker takes the next value, and the main thread inserts the row with that id. All inserts go through `PhotoTable.add()` and `VideoTable.add()` (and the import-time insert in `PhotoTable`), so the counter goes there and every insert takes its id from it, not only the import's (the LibraryMonitor's auto-import and the Duplicate command insert rows too; an insert that let SQLite choose max(id) + 1 could take an id a worker holds). Ids are then never reused (today the id of the newest photo is given again once it is deleted), and a file that is refused leaves a gap. No semaphore and no worker of its own: one atomic add.
2. **A random id.** A random positive 63-bit id needs no counter and no change to the other inserts. The chance that two ids collide is about n² / 2⁶⁴ for n rows: 5 × 10⁻¹⁰ for 100,000 photos, 5 × 10⁻⁸ for 1,000,000, 5 × 10⁻⁶ for 10,000,000; for one import of k photos into a library of N, about k·N / 2⁶³ (3 × 10⁻¹⁰ for 3,000 into 1,000,000). Small, but not zero, so a collision still needs a path of its own (the insert fails on the key: take another id and rename the three thumbnails), which is rare and hard to test. And the rows are no longer inserted at the end of the table's B-tree but at random places in it, so the inserts touch more pages and the file grows with half-full pages (read from how SQLite stores a rowid table; not measured). Nothing in `src` sorts by id (`grep "ORDER BY id"`: none), so the order of the ids does not matter to the code that was read.

The counter is the smaller change and has no rare path; the random id is the smaller change to the other inserts. Either is a change to the database layer, and needs the photo and video tables' tests and a start-up of a large library.

### The combination worth trying first

Workers name the library files as today (no cost on the main thread), take an id for the row when they analyze the file, and write the thumbnails under their final names. The main thread inserts the row with that id. That gives one concurrency model (no `ThumbnailWriterJob`, no `import_workers`, no second failure point after the row) and costs the main thread nothing. It does not give collisions numbered in the order of the files, and a camera download still claims its names before it is written; both are smaller than the second concurrency model, and the first could be had later by naming on one pipeline thread (below).

### Other ways, not built

1. **Name on a pipeline thread.** A single thread after the reorder buffer, before the committer, names and moves the files in the order of the files; files that the committer then refuses (duplicates, failures) are moved and deleted again, as copies were before. This keeps the main thread out of the file system, and gives the order of the names.
2. **Rename the thumbnails off the main thread**, on a thread of their own, done before `flush_ready_sources()` hands the photo over. A hand-off of its own: what the attempt set out to remove.
3. **Measure on a native disk** as well as in the Docker volume, with the workers busy, not on an idle disk as the microbenchmark did.

Keep any of them under the same checks: H1, the `collide` set (5 runs, the same names), `crash-check.sh`, `cam2-import.sh` with the order alternated, and the main thread and the files/s at P8.
