# Goal: the import's last known bugs, large files that do not fit in memory, and leaner code

For the engineer (or agent) who does the next round of work on the v2 import. This is the whole goal: run it with `/goal docs/import-v2-safe-goal.md`, with no other prompt. Read this first. It says what the work is, what "done" means for each step, the order, and the decisions that are not yours. The background:

- `import-v2-one-way-report.md`: the round before this one, its checks and its open items.
- `import-pipeline-design.md`: the design notes, with "As built (2026-12-05)" notes. P1 plans a streaming lane for large files that was never built (step 2).
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import.

## The goal, in one paragraph

A big-picture review of the import at `0bc311ef` (2026-12-05: an independent read of the code, its main claims checked against the code) found the shape sound: one flow from the listing to the commit, a generic pipeline, a pure decision function, the camera and folder imports sharing nearly all of it, and the hard parts unit-tested. It found three bugs that the earlier rounds brought in, and one hole: every file is read whole into memory, so a 6 GB video needs 6 GB of RAM where upstream streams the copy. This round fixes the bugs, streams files above 512 MB, replaces hand-written code where GLib, GIO or Gee already do the job, and brings the comments down to a density close to the rest of Shotwell. **Outside the bugs and the decisions below, what an import gives does not change**: no name, mode, row, thumbnail, report or signal that an observer sees.

**The principle (the owner's):** where two paths do one job, they go through the same code; and code that a library already has is not written again.

## Where it starts

- Branch `joe/import-v2-safe`, worktree `~/scratch/shotwell-safe`, made from `joe/import-v2-one-way` at `0bc311ef`. Its first commit is this goal. Keep each later commit to one step of the order below.
- Baseline build: `safe-base` from the goal's commit (the product code of `0bc311ef`), built with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`. Run `build.sh --test` and write the result in the report before any change.
- Count the measures of "What is there now" on the baseline, and write them in the report. The report gives them again at the end.

## What is there now (read at `0bc311ef`)

| What | Now | How to count it |
|---|---|---|
| Error dialogs after a disk-full stop | one for each file left: `report_failure()` emits `fatal_error` for every report with a non-user abort (`BatchImport.vala:153-165`), every file left gets the abort result (`ImportDecision.decide`, step 1), and `ImportQueuePage.on_fatal_error` opens `AppWindow.error_message` for each (`ImportQueuePage.vala:181-183`). Upstream reports the files left as `USER_ABORT`, so it shows about one | a count of `fatal_error` in a benchmark run (step 0) |
| Names in the undo record that the unit did not claim | the names of a stem that was given back: `claim_telling()` tells `before_claim` (the record) before it claims (`util/file.vala:47-60`), and `generate_unique_unit()` deletes the names of a part-claimed stem but they stay in the record (`:98-125`). `ImportMadeFiles.undo()` deletes every name in the record | a unit test (step 0) |
| A photo revived with a file outside the library as its master | possible: `decide()` asks the library (step 3) before it looks at a write error (step 4, `ImportDecision.vala:190-200`), and `apply()` gives the revived photo `case_.copy ?? file` as its master (`BatchImport.vala:322-324`), the source when the copy failed. The same order lets the file that hit a full disk be reported as a duplicate or revived | decision-table rows (step 0) |
| Memory for one file | its size: `BufferedFileReader.read()` allocates the whole file (`BufferedFileReader.vala:48`), and the budget (2 GB, `LibraryImportStages.vala:244`) lets a file larger than itself through when nothing else is held (`ByteBudget.vala`). A camera download is also held whole (`DiscoveredCamera.load_image`) | peak memory of an import of one large file (step 0) |
| Hand-written code that a library has | to be counted from the survey (step 3) | read |
| Comment lines per code line | 0.29 in the import (855 comment, 2,918 code: `src/import`, `BatchImport.vala`, `LibraryFiles.vala`), up to 0.95 in one file (`FileFacts.vala`); 0.13 in the rest of Shotwell (upstream `src/`) | the script of step 4 |
| Tests of the code that deletes files | none for `generate_unique_unit()` or `ImportJournal.clean_up()` | `meson test` |
| Product lines | to be counted | `git diff --stat` without tests, docs, `build-aux` and benchmark-only files |

## The steps

### 0. Tests and hooks that show the bugs, before the fixes

- A benchmark hook that makes the write of the n-th unit fail with a full disk (`IOError.NO_SPACE`), as `SHOTWELL_BENCHMARK_FAIL_WRITE_EVERY` makes it fail with `ACCES`, and a count of `fatal_error` in the benchmark's result.
- A unit test of `generate_unique_unit()`: a stem whose second name is taken; the names told to `before_claim` are only the names the unit holds at the end.
- Rows of the decision table: a copied file whose write failed (no copy) and whose contents are a photo in the trash or offline with its master gone; a file whose write failed with `DISK_FULL` and whose contents are a duplicate.
- A bench set with one file above 600 MB that imports (a video, made with `ffmpeg` or `gst-launch-1.0` in the bench image, or an uncompressed TIFF), and the peak memory of the import's process in the benchmark's result (the cgroup's `memory.peak`, or the process's `VmHWM`).
- Find out whether a non-user abort that `import_create()` returns stops the import (`BatchImport.not_imported`, `:536-541`, does not cancel the pipeline). If it does not, it is fixed in step 1 like the others.

Done when: each test or run fails, or shows the bug, on the baseline; the report gives the numbers (the count of dialogs, the peak memory).

### 1. The bugs

- **One error dialog for a stop.** `fatal_error` is emitted once for an import, for the first non-user abort. The files left are still reported with the abort's result (the one-way round's fix B).
- **The undo record holds only what the unit claimed.** A name goes into the record once its claim has succeeded; the journal can still be told first (it is what a killed process cleans up from, and a name in the journal that was never made is harmless).
- **A failed write is a failure before it is a duplicate.** `decide()` looks at a write error before it asks the library: a file whose copy failed is not revived and is not reported as a duplicate; one whose write hit a full disk stops the import there.
- **A non-user abort from the library stops the import**, if step 0 shows it does not.

Done when: the tests of step 0 pass; the benchmark run with a full disk at the n-th write gives 1 `fatal_error`; the checks pass with only the decided differences.

### 2. A file above 512 MB is streamed

A file whose size is above `LARGE_FILE_MB` (512; a bench variable may change it) is not held in memory. Its unit is named before it is analyzed, from a guess: the folder of the file's modification time (for a download, the time its job gives, `get_download_time()`), and the name the file has. The reader claims that name in the library, as `write_unit()` does, and reads the file in blocks, hashes each block and writes it to the claimed file as it goes. The file is analyzed from the library's copy. If the date of its metadata puts it in another folder than the guess, it is moved there: a name is claimed in that folder, the file is renamed to it, and the guessed name is given back. The guess is right when the file's modification time and its metadata give the same day, which is the common case for a file off a card or a camera (a guess; the round counts it). A duplicate or a refused file deletes the copy, through `ImportMadeFiles`, so that a killed process cleans it up from the journal. A file that is imported where it is (not copied) is only read and hashed.

A camera file above the same size is downloaded straight into its claimed file (`gp_file_new_from_fd`, bound as `CameraFile.create_from_fd`), not into memory, and named the same way.

Files at or under 512 MB are read as today. The GFX100's RAW files (about 256 MB) stay in memory. In a RAW+JPEG unit, a member above the size is streamed and the other is read as today.

Done when: the peak memory of the import of the large file of step 0 is under `LARGE_FILE_MB` plus the process's baseline (the report gives both); the large file is read from its source once (the bytes-read counters); its name, folder, row and thumbnails are as on the baseline, both when the guess is right and when it is moved (a large file whose modification time is on another day than its metadata, in the bench set); the benchmark counts the moves, and the report gives how many of the large files of the bench sets were moved; the checks pass.

### 3. What a library already does is not written again

A survey of the import's code against GLib, GIO, Gee and Shotwell's own helpers (2026-12-05, read from the code; the lines saved are its estimates) found these. Each is new code of the fork unless it says upstream.

| # | Where | Now | Instead | Lines |
|---|---|---|---|---|
| 1 | `LibraryFiles.write_file` (`LibraryFiles.vala:208`), `ImportJournal.delete_with_temporary` (`ImportJournal.vala:130-157`) | `FileUtils.set_data()` writes a temporary `name.XXXXXX` and renames it over the claimed file, so the journal has to find and delete left-over temporaries | `FileUtils.set_contents_full(path, data, len, FileSetContentsFlags.NONE, 0666)` writes the claimed file in place (GLib 2.66; the build asks for 2.88). One file made and one rename fewer per file. Check first that `NONE` opens the file with `O_TRUNC` and writes it in place, in the GLib the bench image has | ~25 |
| 2 | `ThumbnailCache.write_in_place` (`ThumbnailCache.vala:268-287`) | its own `open`/`write`/`close`, with no retry on `EINTR` | the same `set_contents_full(..., NONE, 0666)`. A full disk is then `FileError.NOSPC` (`DISK_FULL`, which stops the import) and not `FileError.FAILED` (`FILE_ERROR`): decided, a fix | ~18 |
| 3 | `src/util/ContentHash.vala:9-75` | a `HashAlgorithm` enum and a hasher that switches between MD5 and XXH3; every caller passes `XXH3_128`, and `content_hash_data()`/`content_hash_bytes()` are used only by tests | an XXH3-only hasher; `ContentHashesBuilder` holds a `GLib.Checksum` for the MD5 | ~30 |
| 4 | `BufferedFileReader.hash()` (`:68-73`) | builds and feeds a `ContentHashesBuilder` | `content_hashes_bytes()`, which exists | 3 |
| 5 | `BufferedFileReader.read()`, `read_member()` (`:25-119`) | the same allocate, hash, read and check steps twice; a copy of `BlockReader.make_error` | one private helper; `make_error` shared | ~12 |
| 6 | `ByteBudget.acquire()`, `acquire_or_cancel()` (`ByteBudget.vala:21-46`) | the same wait loop twice; the reader passes `new Cancellable()` to reach one of them | one `acquire(bytes, Cancellable?)` | ~8 |
| 7 | `RawJpegPairing.vala:22-32`, `ImportJournal.vala:64-67` | their own split of a name at the last `.` | `disassemble_filename()` (`util/file.vala`), the same rule | ~10 |
| 8 | `FolderWalk.vala:19` | its own `.nomedia` check | `Util.is_dir_nomedia_ignored()`, which upstream's folder search and `DirectoryMonitor` use: one rule in one place | 0 |
| 9 | `FolderWalk.vala:10,47`, `ImportList.vala:99` | a `Wanted` callback that every caller makes return true | no parameter | ~4 |
| 10 | `LibraryImportStages.vala:271-279, 309-313` | two benchmark helpers that read and parse an environment variable | one | ~4 (bench only) |

Rejected by the survey, with its reasons, so that they are not tried again: `BoundedQueue` (GLib has no bounded blocking queue with a close), `ReorderBuffer` (futures are no simpler), `ByteBudget` against `Semaphore` (it must grant one item larger than the limit), `BlockReader` against GIO streams (it reads 1 MB blocks into the final buffer with no copy, hashes each block as it comes and sets `posix_fadvise`; `load_contents` reallocs and would need a second hash pass), `ImportJournal` against `KeyFile` (an append-only list, flushed a line at a time), `FolderWalk` against the async enumerator (it runs on a worker), `fallback_copy` (upstream's, for NFS), and `Gee.HashMultiMap` for the pairing (reads less clearly).

The larger one, which is not in this round (the owner's, 2026-12-05): the pipeline's readers and workers as two `GLib.ThreadPool`s (`ImportPipeline.vala:162-218, 368-445`), which would remove `BoundedQueue`, the read and work loops and the thread arrays (~100 lines). GLib's pool queue has no bound, so the back-pressure would be only the reorder window and the byte budget: readers run further ahead, memory sits at the budget more often, and a camera downloads up to the window ahead. It needs P8 and the camera check to show that it is not slower and holds no more.

Done when: each replacement is made, or the report says why it was not (for 1: what `NONE` does); the checks pass; P8 is not slower.

### 4. Comments at the density of the rest of Shotwell

The comments of the import (`src/import`, `BatchImport.vala`, `LibraryFiles.vala`, and the new files of `src/threads` and `src/util`) come down to at most 0.18 comment lines per code line in all, and at most 0.35 in any one file. A comment stays when it says what the code cannot: why, an invariant, which thread, an order that matters, a reference to a design note. A comment that restates the code, or tells the history of a change, goes. The count is a short script, in `build-aux/bench/`, that the report runs before and after.

This step comes last of the code steps, so that the new code of steps 1 to 3 is counted.

Done when: the script gives at most 0.18 and 0.35; no code changes in the step's commits (`git diff -w` shows only comments and blank lines); the build passes.

### 5. The design notes match the code

P1 (the streaming lane), and any note that steps 1 to 4 make wrong, say what the code does.

### 6. What is left

Count the measures of "What is there now" again. List what the review found that this round did not do, and why.

## Checks, for each commit

Against `safe-base`, at `THUMBNAIL_TOLERANCE=8`:
- the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, and `videos` (plain and lazy);
- the 20 invariant cases, and the invariant cases that can change in this round (`formats-bad`, `formats-good`, the large file) also against the baseline by hand: an invariant case is not compared with the base by the matrix;
- the crash checks (folders and lazy jobs);
- the observers' record (`build-aux/bench/observers.py`) against the benchmark build of `safe-base`: compare what does not depend on timing;
- the camera check (`cam2-import.sh`, 6 runs with the order alternated, and 2 self runs) after steps 1, 2 and 3;
- the hide check (`cam2-hide-check.sh`, thumbs, mixed and pairs cards) after step 1.

Against `own-base` at the end: only the differences decided in the earlier rounds (the owners round's 3, and the one-way round's 6 lazy cases), and those decided for this one.

## Definition of done for the whole round

1. Steps 0 to 6 are done, or stopped at an owner decision and said so.
2. `meson test` passes, with the new tests.
3. Every check above passes at each commit, or its differences are the ones decided.
4. Not slower: P8 after step 3 and at the end, 10 runs interleaved, medians, each run started under a load gate (the 1-minute load average under 5), with the load reported. Then `real3k`, `raw600`, `rawjpeg600` and the lazy cases, 3 runs each, and 8 for any case that is lower in 3. The one-way round's `raw600` main thread (9% higher in 8 runs, p 0.06) is looked at again.
5. Fewer product lines than `safe-base`, or the report says why not.
6. A report, `docs/import-v2-safe-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code, without tests, docs, `build-aux` and the benchmark-only files, and the comment density;
   - a plain list of what is not done or not checked.

## Order

Steps 0 to 6, in that order. The bugs come first: one deletes a user's file, one points a photo at a USB stick. The streaming comes before the library replacements, because it changes the reader they may touch. The comments come last, so that they are counted on the code as it will be.

## Decisions that are the owner's, not yours

Decided already:
- No index of the library outlives an import; the camera page asks once a refresh, at most 5 a second.
- The two pacers of the main thread, the page's refresh limit, and the camera page's preview loader stay as they are.
- The duplicate rule is the hash alone. A later copy of a file that failed is a "File error" (2026-12-05).
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable.

Decided for this round (2026-12-05):
- Files above 512 MB are streamed (`LARGE_FILE_MB`); the GFX100's RAW files (about 256 MB) are not.
- A large file is written under a name guessed from its modification time (a download's from its job's time) and moved only when the date of its metadata gives another folder (step 2).
- Large camera downloads are streamed to their file in this round too: a 6 GB video does not sit in memory.
- A file whose copy failed is a failure: it is not revived and not reported as a duplicate; one whose write hit a full disk stops the import there (step 1).
- A thumbnail write that hits a full disk is `DISK_FULL` and stops the import (step 3, item 2).
- Comments: at most 0.18 comment lines per code line in the import, 0.35 in any one file (step 4).
- The pipeline's threads stay as they are; the `GLib.ThreadPool` idea of step 3 is not in this round.
- Splitting `BatchImport` is the next round.

Still the owner's during the round:
- **Any change to what the import gives** beyond the decisions above.
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob`, or what a signal reports.
- **A thumbnail that differs beyond the tolerance**, in any case.
- **A rise of the main thread's time at P8, or a lower files/s**, that the runs show to be real.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- **Splitting `BatchImport`** into the commit and the hand-over, with tests that drive it, and the "is this a download?" checks in one place (about 7 now). The next round, once this one has settled the reader and the failure paths.
- **Pairing the camera's RAW+JPEG files once** (the page and the listing both pair them).
- The RAW developer chosen in the worker and again on the main thread; the settings read from workers; the photo and video duplicate checks in another order; the hand-over backlog that has no bound. Each is from the review, not checked; the report of this round lists them for the next.
- The main thread's time per file in `real3k`, higher since the tidy round.

## How to work

As in the one-way round (`import-v2-one-way-goal.md`, "How to work"):
- **Load:** the machine is shared. Start every timed run under a load gate (`sysctl -n vm.loadavg`, the 1-minute value under 5), and report the load of each run. Interleave the builds. A case that is lower in 3 runs gets 8.
- **Long runs:** run chains of runs under `nohup`, so that they survive the end of a session, and leave a file when they end.
- **P8 and the matrix:** P8 takes the bench lock, and the matrix does not. Do not run them at the same time. The hide check does not take the lock: run it under `locked.py`.
- **Camera patches:** build the camera builds with `cam2-build.sh` (`git apply --recount`).
- **The hide check:** compare against the parent commit.
- **Claims:** a claim is measured, read from the code, or a guess, and says which.
- **Containers:** do not stop containers that are not yours.
- **Identity:** commits as the repo's configured author (check `git config user.email` first, and stop if it is not the personal one); pushes to `origin` only.
