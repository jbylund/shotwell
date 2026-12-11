# Goal: the workers write everything an import makes

For the engineer (or agent) who does the next round of work on the v2 import. Read this first. It says what the work is, what "done" means for each part, the order, and the decisions that are not yours. The background:

- `import-v2-structure-report.md`: the round before this one, and how it ended.
- `import-v2-staging-attempt.md`: item 7 of that round, which was built and reverted, and why. Read its sections "Where the throughput was lost" and "If you try again" before you change anything.
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import.

## The goal, in one paragraph

A file of an import still goes through two concurrency models. The pipeline reads, analyzes and writes it. Then, once its row exists, a `ThumbnailWriterJob` on `Workers` writes its thumbnails, because their names come from the row's id. That second stage brings its own pool (`import_workers`), its own queue and limit, completion and cancel callbacks on the main thread, a failure that can come after the row exists (`import_failed()`), and a cancel whose result depends on timing. A camera download also still claims its names in the library on the dispatcher, before its bytes are written, so a request has a state that a folder copy does not have.

This round removes both. The row gets its id from a counter before it exists, so a worker can write the thumbnails under their final names in `write()`. And a camera download is named and written in `write()` as a folder copy is. Afterwards, everything an import writes is written in one place, the worker's `write()`, and the main thread only decides and makes rows. **What an import gives does not change, and nothing gets slower**, at P8 above all. Fewer lines are expected, but they are not the measure.

## Where it starts

- Branch `joe/import-v2-ids`, worktree `~/scratch/shotwell-ids`, made from `joe/import-v2-structure` at `ca76ad1f` (fork PR #74). Keep each commit to one item.
- Baseline build: `ids-base` from that commit, built with `shotwell-bench:p8`. Run `build.sh --test` and write the result here before any change (#74 had 23 of 23).

## What is there now (read from the code at `ca76ad1f`)

| What | Where |
|---|---|
| The thumbnail stage after the row | `ThumbnailWriter.vala` (76 lines: `CompletedImportObject` and `ThumbnailWriterJob`). In `BatchImport.vala`, 15 references to `ThumbnailWriterJob`, `import_workers`, `ready_thumbnails`, `flush_import_jobs()`, `max_outstanding_import_jobs` and the writer's callbacks |
| A failure after the row exists | `on_thumbnail_writer_completed()` and `on_thumbnail_writer_cancelled()` call `LibraryPhoto.import_failed()` / `Video.import_failed()` and undo the record |
| Cancel depends on timing | photos whose rows exist are removed if their thumbnail jobs had not run when the user cancelled |
| The ids of the rows | `PhotoTable.id` and `VideoTable.id`, `INTEGER PRIMARY KEY` without AUTOINCREMENT: SQLite gives max(id) + 1 at the insert. Thumbnails are named `thumb%016llx` and `video-%016llx` after them |
| The camera's claimed state | `CameraImportJob.download()` and `LazyCopyJob.download()` claim and blacklist the names in the library on the dispatcher (`add_claimed()`); `write_claimed()` writes into them later |
| The bytes of a download | carried in the request (`ImportRequest.contents`, `associated_contents`), then moved into the item |
| The main thread at P8 | already saturated in the baseline: `main_thread_busy_fraction` 1.05 to 1.08, about 0.64 ms per file, about 1,630 files/s. Every microsecond added there is lost throughput |

## Harness first

Everything from the last round stays and runs on every item:

- the equivalence matrix with the per-file results (H1);
- the invariants, which include "no journal of an import is left";
- `crash-check.sh`;
- the `collide` set;
- `cam2-import.sh`, with the order of the builds alternated;
- P8.

Add one thing before item 2: **an invariant for thumbnails without a row.** `invariants.py` already reports a thumbnail of anything that is not a row; check that this covers thumbnails under an id that has no row. Make a test that kills an import after its workers have written thumbnails, and confirm that the start after the kill deletes them (`crash-check.sh` with the thumbnails counted).

## The items

Each item has what to change and what "done" means. "Done" is a check (a grep, a test, a count or a run), not an argument.

### 1. Row ids from a counter

Change: `PhotoTable` and `VideoTable` each get an id counter: an atomic 64-bit value, seeded with max(id) + 1 when the table is opened. Every insert takes its id from the counter and inserts it explicitly: the import's insert, the LibraryMonitor's auto-import, the Duplicate command, `DirectPhoto` if it uses the table, and any other caller of `add()`. A thread can take an id before the row exists (`reserve_id()`). An id that is reserved and never used leaves a gap, and ids are no longer reused after the newest row is deleted. Read every insert into the two tables first (`grep "INSERT INTO PhotoTable\|INSERT INTO VideoTable"` and the callers of `add()`), and list them in the report.

Done when:

- Every insert into the two tables takes its id from the counter (the list in the report, grep).
- A unit test on a temporary database: ids from several threads are unique and greater than any id there was before, and an insert after a reserved id that was not used does not take it.
- Nothing changes yet in what the import does: the matrix (with H1) and the invariants say SAME, and a start-up of the 1,000,000-photo snapshot (`run-startup.sh`) gives the same rows.

### 2. The thumbnails are written by the workers

Change: `LibraryImportStages.write()` takes the row's id from the counter (photo or video), and writes the thumbnails under their final names in the thumbnail cache, with the encoder the writer used. `import_encoded()` and `import_thumbnails()` already write that way; make them callable with an id, or give `ThumbnailCache` a static function that writes by id and format. The thumbnails go into the record of the request, so that they are undone if the file is not imported, and the journal has them. The main thread inserts the row with that id.

Then delete the stage after the row: `ThumbnailWriterJob`, `import_workers`, `ready_thumbnails`, `flush_import_jobs()`, `max_outstanding_import_jobs`, the writer's callbacks, and what `CompletedImportObject` keeps for them. A thumbnail that cannot be written refuses the file in `write()`, with the result the writer reported (`ImportAnalysis.refuse_written()`). `import_failed()` is no longer called by the import.

Two consequences, which you report rather than decide:

- **Cancel:** every photo that has a row when the user cancels stays. Today some are removed, depending on timing. The owner expected this when deciding to leave cancel as it is.
- **The order of results:** successes are reported in the order of the files, not in the order the thumbnail jobs finish. H1 compares sorted results, so it is not affected.

Done when:

- grep: no `ThumbnailWriterJob`, `import_workers`, `ready_thumbnails`, `flush_import_jobs` or `max_outstanding_import_jobs` in `src`, and no `import_failed(` in `BatchImport.vala`.
- The thumbnails are the same bytes as from `ids-base` (the matrix, tolerance 8, as before).
- The invariants hold (no thumbnail without a row, no journal left), and `crash-check.sh` passes with a kill after thumbnails were written.
- The main thread is not higher, at P8 first and then at `real3k`, `raw600` and `rawjpeg600`, interleaved with `ids-base`, 3 runs or more. Files/s are not lower beyond the spread of the runs.

### 3. A camera download is named and written like a copy

Change: `download()` claims nothing and blacklists nothing. It gives the bytes, what the names are made from (the file name, the metadata and the exposure time of the camera's listing; the name of the JPEG of a RAW file), and the attributes. `write()` names and writes the file on the worker, as it writes a folder copy (`generate_unique_file()`, then the bytes, then the record and the journal), and names the camera JPEG of a pair next to its master as `create_backing_row_for_development()` does. `LazyCopyJob` the same way. `write_claimed()` and the claims of a download go.

Names: a camera's files were named one at a time on the dispatcher, in the order of the files; now they are named on the workers, as folder copies are. A collision of names can then be numbered in another order. Run `cam2-import.sh` and the lazy cases first, and if any name in the library changes, stop and ask.

Done when:

- grep: no `add_claimed`, `write_claimed` or blacklist call in `download()`.
- `cam2-import.sh` gives 0 differences with the order of the builds alternated, and each build against itself gives 0, in 6 runs or more each.
- The lazy cases of the matrix say SAME (with H1).
- The crash check passes with the lazy jobs (`SHOTWELL_BENCHMARK_LAZY_JOBS=1`).

### 4. The bytes of a download in the item only

Change: `download()` gives the bytes to the item (a reference to it on the request while it is prepared, or a return value), and `ImportRequest.contents` and `associated_contents` go.

Done when: grep for the two fields gives 0, the lazy cases and the camera are SAME, and the bytes read for the lazy cases stay at 1.00 per corpus byte.

## Definition of done for the whole round

1. Every item is done, or stopped at an owner decision and said so.
2. `meson test` passes, with the new test of item 1.
3. The matrix (`--baseline ids-base`) says SAME for every default case, H1 included, at `THUMBNAIL_TOLERANCE=8`. The lazy `real3k` case can differ when the baseline's own run hits the LibraryMonitor race. Count the thumbnails made again in each build (`library_photo_generate_thumbnails`), and show that the differences are the baseline's.
4. The invariants hold, `crash-check.sh` passes (folders and lazy jobs), and `cam2-import.sh` is as in item 3.
5. Not slower: P8 first, then `real3k`, `raw600`, `rawjpeg600` and the lazy cases. Interleaved, 3 runs or more, medians, on a machine whose load you report.
6. A report, `docs/import-v2-ids-report.md`: for each item, what changed, the check that shows it and the numbers; the lines of product code (without tests, docs, `build-aux` and the benchmark-only files); and a plain list of what is not done or not checked.

## Order

1, then 2 (the main item), then 3, then 4. One item per commit (or a short series), each building, passing the tests, the matrix and the invariants.

## Decisions that are the owner's, not yours

- **Any change to the names of files in the library** (item 3 especially).
- **Any change to what the import reports for a file**, beyond the order of successes. Reporting files that are not imported by their source path is a change of its own, decided for later; it is not in this round.
- **Anything that adds time to the main thread at P8.** Measure first, and ask before you keep it.
- Anything outward except a normal push of `joe/import-v2-ids` to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- Reporting files that are not imported by their source path (decided for later, as its own change).
- The listing in the pipeline (the last `BackgroundJob` of the import).
- The readers round (`import-v2-readers-goal.md`).
- Collisions numbered in the order of the files (it needs naming on one thread: `import-v2-staging-attempt.md`).
- The LibraryMonitor's warnings on the camera, which were not traced.

## How to work

- **Build and test:** `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from the worktree.
- **Equivalence:** `build-aux/bench/equiv-matrix.sh --baseline ids-base NAME [CASE...]` and `--invariants NAME`, with `THUMBNAIL_TOLERANCE=8` and `TMPDIR` set to a folder of yours.
- **The camera:** `BUILD_SH=build-aux/bench/build.sh docs/camera-repro/cam2-build.sh NAME REF cam2-import.patch`, then `docs/camera-repro/cam2-import.sh A B shotwell-bench-camera-pairs`. Alternate which build runs first, because the first is quicker.
- **Speed:** the interleaved A/B pattern of `docs/import-measurements/README.md`, and `p8.sh` with `SEED=1 PAD=1 MONITOR=1`. P8 is the case where the main thread is the bottleneck. The microbenchmark of item 7 measured an idle disk and was wrong by a factor of 5 to 10 under an import's load, so measure inside a real import.
- **The type registration check** stops a benchmark build when a class with no base class is first used on a thread. A class that the workers now use first (the counter, the thumbnail writing) goes into `TypeRegistration`.
- **Shared resources:** benchmarks share the lock `/tmp/shotwell-bench.lock`. The Docker VM's disk is shared: keep what a run writes small, and delete what you keep. Do not stop containers that are not yours.
- **Claims and comments:** a claim is measured, read from the code, or a guess, and says which. Comments describe the code as it is; the history goes in the commit message.
- **Identity:** commits use the identity set in the repository. GitHub is `jbylund`; never `gh auth switch`.
