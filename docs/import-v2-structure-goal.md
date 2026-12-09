# Goal: an import that is simple to reason about and to test

For the engineer (or agent) who does this round of work on the v2 import. Read this first. It says what the work is, what "done" means for each part, the order, and the decisions that are not yours. The background is `import-v2-simplify-report.md` (the round before this one, and what it left), the comment at the top of `src/import/ImportPipeline.vala` (the threads), and `import-pipeline-design.md` section 7 (what an import must not change).

## The goal, in one paragraph

The round before this one took threads and locks out of the import and made its rules enforceable. It did not make the life of one file simpler. A file still goes through two concurrency models: the pipeline, then a `ThumbnailWriterJob` on `Workers` after its row exists. What the import made for a file is undone by five mechanisms from 20 call sites. The decision about each file is a chain of branches on a bag of flags, with 12 constructions of a `BatchImportResult` and 9 places that count a file as done. That chain can only be tested by the equivalence matrix in a container, and the matrix does not compare the results it reports. A camera download claims its files at one time and writes them at another, so it has a state that a folder copy does not have. This round makes each of those one thing, **without changing what an import does or making it slower**. Fewer lines are expected as a result, but they are not the measure. The measure is the counts in "Definition of done": the mechanisms and states that are gone, and the rules that a unit test now checks.

The central change is item 7: **the workers write everything into a staging directory, and the main thread, in the order of the files, gives each file that it keeps its final name and registers it in the same step.** A file appears in the library directory only when its row exists, the import never deletes a file in the library directory that it did not put there in that step, and the names are given in the order of the files.

## Where it starts

- Branch `joe/import-v2-structure`, worktree `~/scratch/shotwell-structure`, made from `joe/import-v2-simplify` at `f88ba7ee` (fork PR #73). Keep each commit to one item, so that the commits can later be moved onto the import branch of #64.
- Baseline build: `struct-base` from that commit, built with `shotwell-bench:p8`. Run `build.sh --test` and write the result here before any change.
- `struct-base` already has the intended differences of #73 (downloads that are not imported are deleted), so the matrix against it is expected to say SAME for all 17 cases.
- This round comes before `import-v2-readers-goal.md`: it makes `LibraryImportStages.write()` smaller, and the readers round's R1 changes that same function.

## What is there now (read from the code at `f88ba7ee`)

| What | Count | Where |
|---|---|---|
| Concurrency models a file goes through | 2 | `ImportPipeline`, then `ThumbnailWriterJob` on `import_workers`; the listing is an `ImportListJob` on `feeder_workers` |
| Ways to undo what the import made | 5, from 20 call sites | `discard_written()`, `discard_unwritten()`, `CompletedImportObject.delete_copies()`, `PreparedRawDevelopment.delete_if_unused()`, `LibraryPhoto.import_failed()`/`Video.import_failed()`, and a delete inside `write_video()` |
| Flags for how a file is written | 4 | `ImportRequest.copy_to_library`, `in_memory`, `written`, `is_copied()` |
| Flags of an analysis | 6 | `ImportAnalysis.result`, `refused_by_name`, `skipped`, `write_result`, and which of `photo`/`video` is set |
| `new BatchImportResult` in `BatchImport.vala` | 12 | |
| Calls of `file_import_complete()` | 9 | completion is a count, compared with `file_imports_to_perform` |
| Download bytes, carried twice | 3 fields each | `ImportRequest.contents`/`associated_contents`, copied into `ImportItem.contents`/`associated_contents`/`hold` |
| Unused pipeline features | | `ReorderBuffer`: the window of `put()`, `skip()`, `abort()` and its failure state (nothing in the import calls `abort()` on the buffer or the queues, so the `catch` blocks of the pipeline's loops cannot run) |
| Test hooks in normal builds | 2 | `SHOTWELL_FAIL_EVERY`, `SHOTWELL_SKIP_EVERY` in `LibraryImportStages` |
| Unit tests of the committer (`BatchImport`) | 0 | only the matrix, which does not compare the per-file results |
| Where a name in the library is chosen | 2 places | folder copies: `generate_unique_file()` on the workers, in the order the workers finish (so the numbering of a collision is not the order of the files); camera: `CameraImportJob.download()` on the dispatcher |

## Harness first

**H1, per-file results.** `equiv.py` compares the library and not what the import reports for each file. The benchmark's JSON already writes `manifest.all`. Add a comparison of that list (the path, the result, and the `duplicate_of` of each file, in order) to `equiv.py`, or to a script next to it that `equiv-matrix.sh` runs too. Take it with `struct-base` on every default case and on the invariants cases. Items 3 to 7 change the code that makes these results, and without H1 a change in them is not seen.

## The items

Each item has what to change and what "done" means. "Done" is a check (a grep, a test, a count or a run), not an argument.

### 1. Delete what nothing uses

Change: delete from `ReorderBuffer` the window of `put()`, `skip()`, `abort()` and the failure state, and make `take()` a `take_until()` with no deadline. Delete `abort()` from `BoundedQueue` if nothing calls it, and the `catch` blocks that only it could reach. In `BatchImport.report_failure()`, delete the `&& proceed` test, which is always true where it is made. Check each of these with a grep before you delete it, and write down the grep.

Done when: the greps for the deleted names give 0 in `src` and `test`. The tests of what is left pass. The matrix says SAME.

### 2. Test hooks only in benchmark builds

Change: the fail and skip variables are read only in `-Dbenchmark` builds. Either put them under `#if BENCHMARK`, or move them into a stage in `BenchmarkImport.vala` that wraps `LibraryImportStages`. Prefer the wrapper if it also removes `refused_by_name` from the cases it was made for.

Done when: a `--no-benchmark` build has no reference to either variable (grep the generated C). The matrix's `SHOTWELL_FAIL_EVERY` cases pass.

### 3. An analysis is one of a few cases

Now: `process_outcome()` branches on combinations of six flags, and a video's failure after it was written comes back as `write_result`, not as an error.

Change: `ImportAnalysis` has a kind: refused by its name, refused, skipped, photo, or video. Each kind has only the fields it needs. A failure of `write()` is thrown, carrying its `ImportResult` (an error type that has one), so a video that cannot be made ready is an outcome with an error, like any other write that failed. The order in which the library decides stays exactly as it is. It is listed in the comment of `process_outcome()`.

Done when: `process_outcome()` has no condition on two flags of the analysis at once. H1 and the matrix say SAME.

### 4. The committer's decision is a function, and it has unit tests

Now: `process_outcome()` and `check_file()` decide and act in the same lines. `check_file()` marks photos online, takes them out of the trash, and reports, while it decides. A file is counted as done in 9 places.

Change: split them into two parts.

- `decide()` takes the outcome and a small interface for what it asks the library. That covers: the state of a file that is registered, a duplicate by its hashes, a photo or a video in the trash or offline by file or by hashes, and an earlier file of this import with the same contents. It returns a decision: failed (with its result and how the report names the file), exists (with what it duplicates), revive (with the photo or video and what to do to it), or import.
- `apply()` does what the decision says. It is the only place that builds a `BatchImportResult` (through one helper that knows which identifiers each case reports), and the only place that counts a file as done.

`BatchImport` gives `decide()` an implementation of the interface on the real collections. A new test executable gives it a fake one.

Done when:

- A unit test covers each decision and the order of the decisions, as a table of cases. That includes "a duplicate is reported as one, whatever else is wrong with it", and a file in the trash with `untrash_duplicates` on and off.
- `BatchImport.vala` has at most 3 `new BatchImportResult`, and `file_import_complete()` is called from at most 2 places.
- H1 and the matrix say SAME.
- The main thread's time per file is not higher on `real3k` and on the P8 case at 100,000 photos (this item moves no work onto the main thread).

### 5. One record of what the import made for a file, and one undo

Now: five mechanisms, from 20 call sites. Which of them applies depends on `copy_to_library`, `in_memory`, `written` and `is_copied()`.

Change: the analysis has one record of the files that the import made for the file: the copy, the copy of the associated file, the development, and (after item 7) the thumbnails. `write()` adds each file to the record when it makes it. The record has one `undo()`, which deletes its files and takes them off the `LibraryMonitor` blacklist. `apply()` calls it for every file that is not imported, whatever the reason: refused, a duplicate, the import stopped, or the import cancelled. When a file is imported, its record is kept. What the import did not make (a file linked in place) is never in the record, so it can never be deleted.

Done when:

- The greps for `discard_written`, `discard_unwritten`, `delete_copies` and `is_copied` give 0, and `undo()` is called from one place.
- A unit test with a temporary folder: a record undoes what it has, and nothing else.
- The invariants (a cancel leaves no file without a row) hold, and H1 and the matrix say SAME.

### 6. The worker decides which development a RAW file shows

Now: the worker makes the thumbnails of a RAW+JPEG pair from the image it expects the photo to show. The main thread then chooses the developer (the default from `Config`, with `EMBEDDED` if `CAMERA` is not available). If the two differ, `regenerate_thumbnails` makes them again after they were written. That needs `thumbnails_backing`, `thumbnails_developer`, `is_untransformed_development()` and a `notify_altered()`.

Change: the worker chooses with the same rule, from the default developer read at the start of the import and from whether the pair has a camera JPEG. The analysis carries the choice, and the main thread applies it. First count how often `struct-base` makes the thumbnails again in the matrix cases (a benchmark counter). If the rule needs something that only the main thread knows, write down what it is and stop this item.

Done when: `regenerate_thumbnails` and the fields it needs are deleted. `raw600` and `rawjpeg600` with the developers `SHOTWELL`, `EMBEDDED` and `CAMERA` say SAME. This is before item 7 so that item 7 has one set of thumbnails per photo to stage.

### 7. Stage, then name and register: one concurrency model

The owner chose on 2026-12-02 to try it, with the budget below.

Now: a folder copy is named and written into the library on a worker. A camera download is named and claimed on the dispatcher and written on a worker. A development is named next to its master on a worker. Every one of those is in the library directory, blacklisted from the `LibraryMonitor`, before the committer has decided about it. The thumbnails wait in `ready_thumbnails` for a `ThumbnailWriterJob` on `import_workers`, with completion and cancel callbacks on the main thread, `max_outstanding_import_jobs`, and a failure that can come after the row exists (`import_failed()`). The reason is that the name of a thumbnail comes from the photo's id, which the row gets on the main thread.

Change:

- **The workers write into staging.** `write()` writes the copy, the copy of the associated file, the development and the thumbnails under names made from the file's sequence number, in `<library directory>/.shotwell-import/<import id>/` and `<thumbnail cache>/.staging/<import id>/`, and adds them to the record of item 5. The staging directory of the library is inside the library directory, so that it is on the same file system as the final names. It is hidden, and `DirectoryMonitor` skips hidden directories when it scans and watches (read from the code: `DirectoryMonitor.vala` lines 902 and 957). A failure to write a thumbnail is a failure of `write()`, before there is a row.
- **A camera download is staged like a copy.** `download()` gives the bytes and what the names are made from (the file name, the metadata and the exposure time of the camera's listing) and the attributes; it claims nothing and blacklists nothing. The bytes are carried in the item only. `LazyCopyJob` the same.
- **The main thread names and registers, in the order of the files.** For a decision to import, `apply()` makes the final name of the master with the functions of today (`get_baked_import_dir()`, `convert_basename()`, the `_1`, `_2` suffixes), then the names that come from it (the development, and for a camera pair the camera JPEG named as a development), and moves each staged file there. It then creates the row, and moves the thumbnails to the names of the photo's id. If the row cannot be created, it moves nothing more and deletes only what it moved in that step.
- **The move claims the name with `link()`**: `link(staged, final)` fails if the final name exists, and then the next suffix is tried; on success the staged name is unlinked. Nothing is ever renamed over an existing file, which on ext4 with `auto_da_alloc` (the default) would start the writeback of the file's data on the main thread. On a file system without hard links (`link()` fails with `EPERM`, `ENOTSUP` or `EOPNOTSUPP`: FAT, exFAT, some SMB shares), use `renameat2(RENAME_NOREPLACE)`, and where that is not supported either, the claim of today (create the empty file) and a rename over it. A unit test forces each of the three paths.
- **Staging is emptied.** At the end of an import and on cancel, its staging directories are deleted. At start-up, any staging directory left by a crash is deleted.
- **The blacklist.** A file appears in the library directory in the same main-loop callback that creates its row, so the monitor sees a file that is known. Measure whether the import's blacklisting is still needed: if `cam2-import.sh` gives 0 differences in 14 runs or more without it (with it, 1 of 14 runs made 2 thumbnails again in #73), delete it; if not, keep it and write down why.

The budget for the main thread (measured with a microbenchmark of exactly these steps, `docs/import-measurements/rename-2026-12-02/`): with `link()`, 28 to 30 µs per JPEG (the master and 3 thumbnails) and 31 to 33 µs per RAW+JPEG pair or RAW file with a development; about 5 µs more in a library of 100,000 photos. **The limit is 50 µs more main-thread time per file than `struct-base`. The target is 35 to 40 µs.** Both are the median of interleaved runs, on `real3k`, `raw600`, `rawjpeg600` and P8 (3,000 into 100,000). If the result is above the target, find what costs the rest before you go on, and write it down.

Done when:

- `BatchImport.vala` and `ThumbnailWriter.vala` have no `ThumbnailWriterJob`, `import_workers`, `ready_thumbnails`, `flush_import_jobs` or `max_outstanding_import_jobs`, and the import calls no `import_failed()` (grep: 0).
- `ImportRequest` has no `in_memory`, `contents`, `associated_contents`, `written` or `discard_unwritten()`, and `CameraImportJob.download()` claims and blacklists nothing.
- `undo()` deletes only staged files (and, after a row that could not be created, only what that step moved).
- The main thread is within the budget above. Files/s are not lower beyond the spread of the runs. There are no more main-loop stalls over 20 ms (`stalls_over_20ms`) than at `struct-base`.
- H1, the matrix and `cam2-import.sh` say SAME. A new case has files with the same name (two folders with `IMG_0001.JPG`, and two camera files with one name): its names are the same in 5 runs, and numbered in the order of the files.
- New invariants: a cancel leaves no staging directory, and a start-up after a crash in the middle of an import (kill the process) deletes the staging that was left, and imports none of it.
- Bytes read for the lazy cases stay at 1.00 per corpus byte.
- The type registration check stays on: thumbnail code that runs on a worker can meet a class that is not registered yet.

### 8. The comment and the report

Write the comment at the top of `ImportPipeline.vala` again, last, for the code as it is. In it, follow one file from its item to its staged files, its final names, its row and its report, or to its `undo()`. Then write the report.

## Definition of done for the whole round

1. Every item is done, or stopped at an owner decision and said so.
2. `meson test` passes (`build.sh --test`), with the new tests of items 4, 5 and 7.
3. `equiv-matrix.sh --baseline struct-base NAME` says SAME for every default case, H1 says SAME, and `equiv-matrix.sh --invariants NAME` passes, with the new invariants of item 7. `THUMBNAIL_TOLERANCE=8`, as before; do not widen it. `cam2-import.sh` gives 0 differences.
4. Not slower: `real3k`, `raw600`, `rawjpeg600`, the two lazy cases, and P8 100,000, in files/s. Interleaved with `struct-base`, 3 runs or more, medians, on a machine whose load you report. The main thread: not higher for items 1 to 6, and within the budget of item 7 (limit +50 µs per file, target +35 to 40 µs) at the end. A change that is slower by more than the noise is not kept unless the owner agrees.
5. The table "What is there now", filled in again for the final HEAD, next to the old counts.
6. The net lines of non-test code (`git diff --shortstat f88ba7ee..HEAD -- src vapi`, without `BenchmarkImport.vala`), and for each item its own count. Not a gate, but a step that adds lines says why.
7. A report in `docs/import-v2-structure-report.md`: for each item, what changed, the check that shows it, and the numbers, and a plain list of what is not done or not checked.

## Order

H1 first. Then 1 and 2 (deletes, small). Then 3, 4 and 5, in that order: the decision is clearer with the cases of item 3, and `undo()` is called from item 4's `apply()`. Then 6, so that a photo has one set of thumbnails. Then 7, the largest, which needs the record of item 5 and the `apply()` of item 4. Then 8. One item per commit (or a short series per item), each building, passing the tests, the matrix and H1. Item 7 may be a short series (staging of the copies, the camera, the thumbnails, the clean-up at start-up), but each commit of it passes the gates.

## Decisions that are the owner's, not yours

- **Item 7 above the target.** If the main thread costs more than 40 µs per file more after you have looked for the cause, say what costs it and ask. Above 50 µs it is not kept.
- **Any change to the names of files in the library** other than the numbering of a collision in the order of the files, and any change to what the import reports for a file (H1).
- **Deleting the import's blacklisting** (item 7): show the camera runs, and ask.
- Anything outward except a normal push of `joe/import-v2-structure` to the fork `origin`: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- The listing in the pipeline (the `ImportListJob` on `feeder_workers`): left out on 2026-12-02 (the owner can bring it back). It is small, it runs once per import, and moving it would make the listing's failures outcomes and change when the "preparing" signals come.
- The other readers of a photo (`import-v2-readers-goal.md`).
- The MD5 of the legacy hashes (the fork-only XXH3 work).
- `BatchImport.check_file()` knowing a format by the extension.
- GStreamer reading the copy of a video.
- The public signals and the constructor of `BatchImport`: the import page, the library window and the camera use them.

## Known risk, not checked

A library on a network file system. After item 7 the main thread makes about 3 calls on the library's file system per JPEG and about 5 per pair (the thumbnails are in the local cache). At a 0.5 ms round trip that is 1.5 to 2.5 ms per file on the main thread. Reading the files over the network is slower than that, so the files/s should not change. A single call that stalls stops the main loop for as long as it stalls, which the tick budget cannot prevent. This is a guess, not measured. Write it in the report.

## How to work

- Build and test: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from the worktree.
- Equivalence: `build-aux/bench/equiv-matrix.sh --baseline struct-base NAME [CASE...]`, and `--invariants NAME`. The camera: `docs/camera-repro/cam2-import.sh`. Use `TMPDIR` for the results.
- Speed and library size: `docs/import-measurements/README.md` (the interleaved A/B pattern) and `.agents.d/populating-libraries.md` (seed the library for P8; do not fill it with imports). When builds are compared in one container, the one that runs first can be quicker, so alternate the order.
- The work volume of the bench is mounted with `noauto_da_alloc`, so a rename over an existing file costs less there than on a default ext4. Do not take a result there as proof that renaming over a file is cheap.
- Benchmarks share the lock `/tmp/shotwell-bench.lock`. The disk of the Docker VM is nearly full and shared: keep what a run writes small, and delete it after. Another session may work in other worktrees: work only in `~/scratch/shotwell-structure`, stage files by name, and do not stop containers that are not yours.
- A claim is measured, read from the code, or a guess, and says which. Comments describe the code as it is; the history goes in the commit message. Commits use the identity set in the repository; GitHub is `jbylund`; never `gh auth switch`.
