# Report: the import's last known bugs, large files streamed, and leaner code

The goal is `import-v2-safe-goal.md`. The branch is `joe/import-v2-safe`, from `joe/import-v2-one-way` at `0bc311ef`; the goal is `63be3bcb`. Every claim says whether it was measured, read from the code, or is a guess.

## In short

- The three bugs of the review are fixed, each with a test or a run that showed it on the baseline (measured):
  - A disk-full stop gives one error dialog, not one for each file left: 1 `fatal_error` against 90, on a full disk at the 10th write of `s1-n99`.
  - The undo record holds only the names its unit claimed (a unit test that failed before the fix).
  - A failed write is a failure before it is a duplicate: a copy that failed is no longer revived with its source outside the library as the master, and the file that found the disk full stops the import there (two rows of the decision table that failed before the fix).
- The fourth suspect, a non-user abort from `import_create()`, is not a bug: both `import_create()`s return only `SUCCESS` or `DATABASE_ERROR` (read from the code).
- A file above 512 MB is streamed into the library and not held in memory. Two 700 MB videos: peak memory 1,502 MB on the baseline, 106 MB streamed, from 85 MB before the import starts; the sources are read once (1,400 MB for 1,400 MB of files). Name, folder, row and thumbnails are as on the baseline, for the guess that is right and for the one that is moved (measured). A camera file above the size is downloaded into its file (the camera check with a build that streams every file above 1 MB, at step 3: 0 differences in 4 runs, measured).
- The checks with every file streamed (`SHOTWELL_LARGE_FILE_MB=1`) found a bug of step 2 before it was pushed: a streamed photo's copy was written again from a mapping of itself, which the in-place write of step 3 truncated (up to 600 of 600 files "File error"). It is fixed in step 2; with the fix every bench set imports what the baseline imports with every file streamed (measured).
- Nine of the ten replacements of the survey are made (step 3). `FileSetContentsFlags.NONE` writes the claimed file in place in the GLib of the bench image (read from GLib 2.88's code), so the journal no longer looks for temporary files. The tenth, `set_contents_full()` for the thumbnails, made P8 7% slower (measured, p 0.002), so the thumbnails keep their own write, with the decided fix: a full disk is `DISK_FULL`.
- Comments: 0.27 comment lines per code line in the import (954 to 3,533) to 0.17 (590), at most 0.32 in one file (measured with `comment-density.py`); the rest of Shotwell is 0.11.
- The checks are as the baseline at every step, apart from the decided differences (measured). Against `own-base`, the head gives the same 15 SAME and 8 DIFFERENT, case by case, as the one-way round's end did: only the differences decided in the earlier rounds.
- Product code, without tests, docs, `build-aux` and benchmark code: +952 −966 lines, net −14; code lines +244, comment lines −301 (measured). The code is more by the streaming lane.
- Not slower (measured, each run under the load gate): P8 at the end (`safe-c4d`) 1792 against 1768 files/s (p 0.23), main thread 0.496 against 0.501 ms a file (p 0.43). A first version of step 3 was 6% slower at P8 (p 0.002); a bisect and two probe builds found the cause, `set_contents_full()` for the thumbnails, and the branch's step 3 does not use it. On the head, `raw600` and `rawjpeg600` are level in files/s in 8 runs (p 0.72, 0.28), and the lazy cases and `real3k` were higher in 3.
- One change to an API that the goal leaves to the owner: `BatchImportJob.download_to()` is new (with a default that writes the bytes of `download()`), for the decided camera item; only the camera's job overrides it.

## Where it started

- The baseline build `safe-base` (the goal's commit `63be3bcb`: the product code of `0bc311ef`; image `shotwell-bench:p8`) passed `build.sh --test` with 24 of 24 (measured), before any change.
- The camera and hide-check builds of the base are `cam-safe-base` and `camh-safe-base`, built from `63be3bcb` with the camera patches.
- The observers' record of the base is `safe-base`'s, 2 runs of 4 cases.

## The commits

| Step | Commit | What |
|---|---|---|
| goal | `63be3bcb` | the goal |
| 0 | `fc4b4cac` | tests and benchmark hooks that show the bugs |
| 1 | `524b1d7d` | the three bugs |
| 2 | `df830066` | a file above 512 MB is streamed |
| 3 | `82c94545` | what GLib and Shotwell already do is not written again |
| 4 | `0d7d1962` | comments |
| 5 | `56f614ec` | the design notes |
| 6 | this report | |

Two commits were fixed before the branch was pushed, and the commits after each were put again on the fixed one, so the branch has no commit with either fault:
- Step 2's first version had the bug in "In short" (found by the streamed checks). Builds: `safe-c2`, `safe-c3`, `safe-c4` of the first versions; `safe-c2b` and `safe-c3b` of the fixed step 2.
- Step 3 as first put on the fixed step 2 (`6750ab60`, build `safe-c3b`) made P8 7% slower; the thumbnails' write was the cause (see step 3). Its next version (`79481d49`, `safe-c3c`; head `58f5c6e1`, `safe-c4c`) kept the thumbnails' own write, and was measured for speed and checked in full.
- The last version of step 3 (`82c94545`, `safe-c3d`; head `0d7d1962`, `safe-c4d`) gives a write's error as the `FileError` of its errno, as `set_contents_full()` does, and adds a test of it. Every check of the goal ran again on both: the checks, the observers, the camera, the streamed checks, own-base, P8 after step 3 and at the end, and the speed cases.
The builds of the branch are `safe-c1`, `safe-c2b`, `safe-c3d` and `safe-c4d`.

## The checks of each step

Against `safe-base`, at `THUMBNAIL_TOLERANCE=8` (the scratchpad's `checks.sh`): the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, `formats-bad` and `formats-good` (plain and lazy), `large-video` (plain and lazy), the 20 invariant cases, the 5 crash checks. Then the observers' record (2 runs of 4 cases), the camera check (6 runs with the order alternated and 2 self runs) after steps 1, 2 and 3, and the hide check (3 cards) after step 1. From step 2, also with every file streamed (`SHOTWELL_LARGE_FILE_MB=1`): the cases of the matrix that import photos, against the baseline (`stream1.sh`), and a count of what each bench set imports (`streamcount.sh`).

All measured; `meson test` is from `build.sh --test` of each build.

| Build (step) | `meson test` | Matrix: SAME, HOLDS | Crash | Observers | Camera | Hide check | Every file streamed: matrix; imported |
|---|---|---|---|---|---|---|---|
| `safe-base` | 24 of 24 | | | (the record) | | | |
| `safe-c0` (0) | 24 of 26: the 2 new tests of the bugs fail, as they should | | | | | | |
| `safe-c1` (1) | 26 of 26 | 34, 20 | 5 of 5 | timing only | 0 differences, 6 + 2 self | SAME on 3 cards | |
| `safe-c2b` (2) | 26 of 26 | 34, 20 (`safe-c2`'s: below) | 5 of 5 (`safe-c2`'s) | timing only (`safe-c2`'s) | 0 differences, 6 + 2 (`safe-c2`'s) | | 26 SAME, 5 HOLDS; as the base |
| `safe-c3b` (3) | 26 of 26 | 34, 20 | 5 of 5 | timing only | 0 differences, 6 + 2; every file above 1 MB streamed: 0 differences, 4 runs | | 26 SAME, 5 HOLDS; as the base |
| `safe-c3c` (3, `79481d49`) | 26 of 26 | (`safe-c4c`'s) | | | | | |
| `safe-c4c` (4, `58f5c6e1`) | 26 of 26 | 34, 20 | 5 of 5 | timing only | 0 differences, 6 + 2 | | 26 SAME, 5 HOLDS; as the base |
| `safe-c3d` (3, the branch's) | 26 of 26, with `/buffered-file-reader/disk-full` | 34, 20 | 5 of 5 | timing only | 0 differences, 6 + 2 | | |
| `safe-c4d` (4, the branch's) | 26 of 26 | 34, 20 | 5 of 5 | timing only | 0 differences, 6 + 2 | | 26 SAME, 5 HOLDS; as the base |

"Timing only": the second `cancel` case imports another number of files before the cancel (74 against 87, for example), and once (`safe-c4d`) a `pairsfail` run had one progress tick where the base's had none, all with 0 rule problems; two runs of the base differ from each other in the same way.

`safe-c3c` differs from `safe-c3b` only in how a thumbnail is written (the same bytes, by another call); its checks are those of `safe-c4c`, whose code is `safe-c3c`'s with comments taken out (`comments-only.py`). The same holds for `safe-c3d` and `safe-c4d`. `safe-c3b`'s row is of `6750ab60`, the step 3 that was slower at P8.

`safe-c2b`'s checks without streaming are `safe-c2`'s, the first version of step 2: the fix changes only what a streamed member gives the writer, and at the default size only `large-video` has a streamed member. `safe-c2b`'s bug runs, `large-video` and the streamed checks were run again.

"As the base" in the last column: with every file streamed, `s1-n99` imports 99 of 99 (plain and lazy), `s1-n99-pairs` 99 of 99, `rawjpeg600` 545 of 600 (the 55 CR3 files are skipped, as on the base), `videos` 14 of 14 (plain and lazy).

own-base (the owners round's base, against `safe-c4c` and again against `safe-c4d`; measured): 15 SAME and 8 DIFFERENT each time, the same result for each of the 23 cases as the one-way round's `oneway-c5` against `own-base`. The 8 are the owners round's (`rawjpeg600`, `ambiguous`, `ambiguous` with lazy jobs) and the one-way round's lazy-job folders (`s1-n99`, `s1-n99-pairs`, `corrupt-jpeg`, `s1-n99` with `FAIL_EVERY=7`, `dupes`, all with lazy jobs; `ambiguous` with lazy jobs has both). The one-way report counted 9, as it counted `ambiguous` with lazy jobs in both groups. This round decided no difference against `own-base`.

## Step 0: tests and hooks that show the bugs (`fc4b4cac`, tests and benchmark only)

- `SHOTWELL_BENCHMARK_DISK_FULL_AT=n`: the write of the n-th unit finds the disk full (`IOError.NO_SPACE`). The benchmark's result counts the `fatal_error` signals (`fatal_errors`) and gives the peak memory of the process (`peak_rss_mb`, `VmHWM`) and its peak when the measured import starts (`peak_rss_mb_before_import`).
- `test/testUniqueUnit.vala`: `generate_unique_unit()` with a stem whose second name is taken; the record is told only the names the unit holds at the end.
- Two rows of the decision table: a copied file whose copy failed, of a photo in the trash whose master is gone, is a failure; a write that found the disk full, of a duplicate, is the stop.
- `test/testImportJournal.vala`: `ImportJournal.clean_up()` deletes what a left journal names and the library does not know. The goal's "What is there now" had no test of it. `ImportJournal.library_has()` moved to `LibraryImportView`, its only caller's view of the library, so that the journal builds in a test.
- The bench set `large-video`: two videos of 700 MB, one whose modification time is the day of its metadata (`big-sameday.mp4`) and one whose modification time is on another day (`big-otherday.mp4`).

On the baseline (measured):

| Bug | Test or run | On `safe-c0` |
|---|---|---|
| Error dialogs after a disk-full stop | full disk at the 10th write of `s1-n99` | 90 `fatal_error` (9 imported, 90 "Disk full"); `ImportQueuePage` opens a dialog for each |
| Names in the undo record that the unit did not claim | `/unique-unit/...` | fails |
| A failed write revived, or reported as a duplicate | the two rows | fail |
| Memory for one file | `large-video` | peak 1,502 MB (82 MB before the import); 1,511 MB with lazy jobs |
| Code that deletes files, untested | `/import-journal/...` | passes: the journal was right, and now has a test |

The non-user abort of `import_create()` (read from the code): `LibraryPhoto.import_create()` and `Video.import_create()` (`BatchImport.vala:423`, `:429`) return only `SUCCESS` or `DATABASE_ERROR`, and `ImportResult.is_nonuser_abort()` is true only for `DISK_FULL` and `DISK_FAILURE` (`ImportResult.vala:83-91`). So `not_imported()` is never given an abort, and there is nothing to stop: not a bug, and step 1 has no fix for it.

## Step 1: the bugs (`524b1d7d`)

- **One error dialog for a stop.** `fatal_error` is emitted for the first failure that stops the import only. The files the stop leaves are still reported with its result, as the one-way round's fix B decided. Measured: 1 `fatal_error` on the disk-full run (90 before), with the same 9 imported and 90 "Disk full".
- **The undo record holds only what the unit claimed.** `generate_unique_unit()` looks at every name of a stem and claims them under the claim lock, so a stem is not given back for a name of this process, and `write_files()` records the names that `write_unit()` returns. The journal is still told of each name before its claim (`ImportMadeFiles.tell()`, then `record()`), so a killed process still cleans up. A name given back after a race with another process stays in the journal, where it is harmless (the clean-up deletes only a file the library does not know, and the other process's file is known once it commits; a guess for the time between), and not in the record, whose undo would delete what the other process made.
- **A failed write is a failure before it is a duplicate.** `decide()` looks at a file whose copy failed, or whose error stops the import, before it asks the library.

The tests of step 0 pass (26 of 26). The checks are as the base: the disk-full run is not in the matrix, and no case of the matrix has a failed write that is also a duplicate.

## Step 2: a file above 512 MB is streamed (`df830066`)

What changed (read from the code):

- A member above `LARGE_FILE_MB` (512; `SHOTWELL_LARGE_FILE_MB` in a benchmark build) goes to `ImportStages.stream_member()` in place of `read()`. `LibraryImportStages` claims the names of the unit in the folder of the file's modification time (a download's: `get_download_time()`), with the name the file has, as `write_unit()` does (`LibraryFiles.claim_unit()`). It streams the file into the claimed name in 1 MB blocks and hashes each block as it goes (`BufferedFileReader.stream()`). Nothing goes through the byte budget for it.
- The claim (the claimed files and their `ImportMadeFiles`) goes with the unit's first `FileFacts`. `FileFacts.release()` deletes it unless the write took it (`take_claim()`), so a duplicate, a refusal, an error or a cancel deletes the copy, through `ImportMadeFiles`; a killed process cleans it up from the journal.
- A photo is analysed from a `MappedFile` of the copy; a video's metadata is read from the copy.
- The write (`LibraryFiles.write_claimed()`) writes the members that were read whole into the claimed names. If the date of the metadata gives another folder than the guess (`folder_for()`), it claims names in that folder, records them, moves the files there (`File.move`, `NOFOLLOW_SYMLINKS | OVERWRITE` onto its own claimed name) and gives the guessed names back (`ImportMadeFiles.forget()`).
- A camera file above the size is downloaded straight into its claimed name: `BatchImportJob.download_to(File dest, Cancellable?)`, whose default writes the bytes of `download()`; the camera's job opens the file and gives its descriptor to `CameraFile.create_from_fd()` (`gp_file_new_from_fd`), which closes it. `download_to()` is new in the API of `BatchImportJob`; the camera item of the goal needs it. The file is then hashed from its copy, by the reader (`FileFacts.downloaded_to`).
- A file above the size that is not copied (imported where it is) is only read and hashed, in blocks, and a photo of it is mapped for its analysis.
- In a RAW+JPEG unit, a member above the size is streamed and the other is read whole.
- Benchmark: `large_files_streamed` and `large_units_moved` in the result. The bytes read are the result's `proc_self_io`, which earlier rounds added.

The large file of step 0 (`large-video`, measured on `safe-c4c`; `safe-c2b`, `safe-c3b` and the branch's head `safe-c4d` within 8 MB of it, with the same counts and names):

| Run | Peak memory: before the import, end | Streamed, moved | `rchar` | `read_bytes` | Names |
|---|---|---|---|---|---|
| `safe-base` | 82 → 1,502 MB | | | | `2019/06/15/big-otherday.mp4`, `2026/11/29/big-sameday.mp4` |
| `safe-c4c` | 85 → 106 MB | 2, 1 | 1,400 MB | 1,400 MB | the same |
| `safe-base`, lazy jobs | 85 → 1,511 MB | | | | both `2026/11/29` |
| `safe-c4c`, lazy jobs | 85 → 112 MB | 2, 0 | 2,800 MB | 1,400 MB | the same |

- The peak is under `LARGE_FILE_MB` plus the process's baseline (512 + 85 MB): the goal's line.
- A folder import reads the sources once: 1,400 MB for the two 700 MB files. A download reads its source once and its copy once more, for the hash: 2,800 MB read, 1,400 MB of them from the disk (the copy is in the page cache).
- The moved file is `big-otherday.mp4`: its modification time is on another day than its metadata, so the guess was wrong and it was moved to its metadata's folder, as the baseline names it. With lazy jobs neither is moved: a download's video has no metadata when it is written, so its folder is its job's time on the baseline too.
- Its rows and thumbnails are as the base's: `large-video` is SAME in the matrix (plain and lazy).

How many of the large files of the bench sets were moved: of the default bench sets, only `large-video` has files above 512 MB, and 1 of its 2 was moved; it was made so. With every file streamed (`LARGE_FILE_MB=1`), every unit of `s1-n99` (99), `s1-n99-pairs` (99) and `rawjpeg600` (545) was moved: the bench corpus's files have modification times from when the corpus was made, not from when they were shot. So the bench sets do not tell how often the guess is right for a card or a camera; the owner's guess (most files need no move) is not measured by this round.

### The bug the streamed checks found

On the first version of step 2, the streamed checks were as the base. On the first version of step 3, with every file streamed, `s1-n99` imported 72 of 99, `s1-n99-pairs` 25 of 99 and `rawjpeg600` 0 of 600; the rest were "File error" (measured). The cause (read from the code, then shown by the fix): for a streamed photo, the facts held a mapping of the copy as their contents, and the write wrote those contents again into the claimed file, which is the copy. Step 2's `set_data()` wrote a temporary file and renamed it over the copy, so the result was right, at the cost of a second write of each large file. Step 3's in-place write truncates the claimed file first, which empties the mapping it is writing from. The fix is in step 2: a streamed member gives the writer no contents (`write_files()`, `read.copy != null`), so the copy is not written again. With the fix, every bench set imports what the base imports with every file streamed, at step 2 and at step 3 (table above).

## Step 3: what GLib and Shotwell already do (`82c94545`)

Each item of the goal's table, and what was made (read from the code):

| # | What changed |
|---|---|
| 1 | `LibraryFiles.write_file()` writes with `FileUtils.set_contents_full(path, data, len, FileSetContentsFlags.NONE, 0666)`. In GLib 2.88 (the bench image's), `NONE` opens the file with `O_RDWR \| O_CREAT \| O_NOFOLLOW`, truncates it with `ftruncate(0)` and writes it in place, with no `fsync`; for a symlink it falls back to the temporary file and rename of `CONSISTENT` (read from GLib's code). So the journal no longer looks for temporary files next to its names: `ImportJournal.delete_with_temporary()` is gone, and the test `temporary` became `/import-journal/names-only` |
| 2 | Not made as the survey said: `set_contents_full()` for the thumbnails made P8 7% slower (below). `ThumbnailCache.write_in_place()` keeps its own `open()`, `write()` and `close()`, with the write loop that the stream uses (`BlockReader.write_all()`, which retries on `EINTR`). The error of a write, there and in the stream, is the `FileError` of its errno, as `set_contents_full()` gives it (`BlockReader.make_write_error()`), so every write of the import fails the same way. A full disk is `FileError.NOSPC` (`DISK_FULL`, which stops the import), not `FileError.FAILED` (`FILE_ERROR`): the decided fix is kept. A test writes to `/dev/full` and gets `DISK_FULL` (`/buffered-file-reader/disk-full`) |
| 3 | `ContentHasher` is XXH3 only; the MD5 of a `ContentHashesBuilder` is a `GLib.Checksum`. `HashAlgorithm`, `content_hash_data()` and `content_hash_bytes()` are gone; the callers and tests use the XXH3 calls |
| 4 | `BufferedFileReader.hash()` of bytes is `content_hashes_bytes()` |
| 5 | `read()` and `read_member()` share one helper, and a file that cannot be looked at gets `BlockReader.make_error()`. This fixed a bug: `read()` cast the `Error` of `IOError.from_errno()` to an int, so its code was a pointer (and the build's pointer-cast warning is gone) |
| 6 | `ByteBudget` has one `acquire(bytes, Cancellable? = null)` |
| 7 | `RawJpegPairing` splits a name with `disassemble_filename()`; `ImportJournal`'s split went with `delete_with_temporary()` |
| 8 | `FolderWalk` asks `Util.is_dir_nomedia_ignored()` |
| 9 | `FolderWalk` has no `Wanted` callback |
| 10 | one benchmark helper, `LibraryImportStages.tuned()` |

The checks are as the base (table above).

### P8 after step 3, and the thumbnails' write

All measured, each run started under the load gate, the order of the builds turned each run; p from a Mann-Whitney test.

P8 at step 3 as first built (`6750ab60`, `safe-c3b`), 10 runs each, load 4.95 to 2.60 at the runs' starts: 1653 against 1758 files/s for `safe-base` (p 0.002), main thread 0.528 against 0.511 ms a file (p 0.006). Slower, and the runs show it to be real.

To find the step, 8 runs of each of four builds (load 5.02 at the start, 4.08 at the end):

| Build | files/s, median | main thread, ms a file |
|---|---|---|
| `safe-base` | 1782 | 0.493 |
| `safe-c1` (step 1) | 1776 | 0.505 |
| `safe-c2b` (step 2) | 1777 | 0.499 |
| `safe-c3b` (step 3, `6750ab60`) | 1647 | 0.521 |

Then, to find the item of step 3, two builds of `6750ab60` with one item put back each (not on the branch), 6 runs each (load 7.53 at the start, the gate held each run under 5; 4.20 at the end):

| Build | files/s, median | main thread, ms a file |
|---|---|---|
| `safe-c2b` | 1779 | 0.495 |
| `safe-c3b` | 1659 | 0.528 |
| `safe-c3b`, the library copy with `set_data()` again (item 1 back) | 1640 | 0.534 |
| `safe-c3b`, the thumbnails with their own write again (item 2 back) | 1823 | 0.491 |

So item 2 was the cost, and item 1 was not. Why `set_contents_full()` is slower for a thumbnail is a guess: for each of the three thumbnails of a photo it adds an `ftruncate()` and an `fallocate()` (GLib 2.88's code) to the `open()`, `write()` and `close()` of the old code; the library copy had the `fallocate()` before too (`set_data()`). The next step 3 (`79481d49`) kept the thumbnails' own write (item 2 in the table). P8 of it (`safe-c3c`), 10 runs each, the gate opening at loads 3.56 to 4.99: 1812 against 1778 files/s for `safe-base` (p 0.34), main thread 0.487 against 0.493 ms a file (p 0.16). Not slower. The branch's step 3 (`82c94545`) has the same thumbnail write; it differs only in the error of a failed write.

## Step 4: comments (`0d7d1962`)

`build-aux/bench/comment-density.py` counts comment lines (a line that holds only a comment) per code line; the license block is not counted. `--import` takes the files of the goal's set: `src/import`, `BatchImport.vala`, `LibraryFiles.vala`, and the Vala files of `src/threads` and `src/util` that upstream does not have. `build-aux/bench/comments-only.py REF` checks that the files changed since `REF` differ only in comment and blank lines.

Measured:

| | Comment lines | Code lines | Density | Highest in one file |
|---|---|---|---|---|
| `safe-base`, the goal's files (`src/import`, `BatchImport.vala`, `LibraryFiles.vala`) | 795 | 2,918 | 0.27 | |
| `safe-base`, with the new files of `src/threads` and `src/util` | 902 | 3,327 | 0.27 | |
| before step 4 (`82c94545`), `--import` | 954 | 3,533 | 0.27 | |
| after step 4 (`0d7d1962`), `--import` | 590 | 3,533 | 0.17 | 0.32 (`ImportIndex.vala`; `BatchImportJob.vala` 0.31) |
| after step 4, the goal's files only | 506 | 3,150 | 0.16 | |
| upstream `src/` | 7,454 | 65,363 | 0.11 | |

The goal gave 855 comment lines for the baseline; the script gives 795, because it does not count the license block at the top of each file. `comments-only.py 82c94545` at `0d7d1962`: only comment and blank lines changed (23 files, 0 with code changes). The build passes (26 of 26).

## Step 5: the design notes (`56f614ec`)

`import-pipeline-design.md`: P1 has an "As built (2026-12-05, the safe round)" note, with the numbers of step 2; P7 says one `acquire()`, and that nothing above 512 MB goes through the budget; P16 says every file is written in place (the copy with `set_contents_full()`, a thumbnail with its own write); section 4's note on large files is no longer open.

## Speed

All measured, each run started under the load gate (1-minute load under 5), the order of the two builds turned each run; p from a Mann-Whitney test.

### The branch's head (`safe-c4d`)

P8, 10 runs each, at the end, the gate opening at loads 2.59 to 4.99 (5.93 at the start, 3.23 at the end):

| | `safe-base` | `safe-c4d` | p |
|---|---|---|---|
| files/s, median | 1768 | 1792 | 0.23 |
| main thread, ms a file, median | 0.501 | 0.496 | 0.43 |

P8 after the branch's step 3 (`safe-c3d`), 10 runs each, the gate opening at loads 2.98 to 4.63: 1868 against 1813 files/s (p 0.33), main thread 0.485 against 0.492 ms a file (p 0.50).

The other cases, 3 runs each, and 8 for the two that were lower in 3 (load 3.16 to 6.80 at the runs' ends):

| Case | `safe-base` files/s | `safe-c4d` files/s | p | main ms a file, base / c4d | p |
|---|---|---|---|---|---|
| `raw600`, 8 runs | 132.7 (138 127 139 131 131 135 139 126) | 134.6 (126 135 139 140 127 134 139 134) | 0.72 | 1.227 / 1.236 | 0.57 |
| `rawjpeg600`, 8 runs | 304.0 (278 307 301 329 318 285 277 308) | 329.3 (238 259 341 317 371 308 344 371) | 0.28 | 0.688 / 0.709 | 0.23 |
| `rawjpeg600`, lazy | 247.4 (271 247 201) | 270.7 (271 240 289) | | 0.557 / 0.588 | |
| `real3k` | 673.6 (683 657 674) | 681.1 (681 680 697) | | 0.353 / 0.331 | |
| `real3k`, lazy | 641.8 (640 644 642) | 642.4 (626 661 642) | | 0.292 / 0.278 | |

None is slower. The raw sets exit 1 on every build (their 55 CR3 files are not supported), as in the rounds before.

### The version before it (`safe-c4c`)

The same runs on `safe-c4c` (`58f5c6e1`), whose code differs from the head only in the error of a failed write:

P8 (3,000 files into a library of 100,000), 10 runs each, on `safe-c4c`, the gate opening at loads 2.82 to 4.95 (5.47 at the start, 4.12 at the end):

| | `safe-base` | `safe-c4c` | p |
|---|---|---|---|
| files/s, median | 1760 | 1781 | 0.11 |
| main thread, ms a file, median | 0.508 | 0.496 | 0.27 |

P8 after step 3 is in step 3: 1812 against 1778 files/s (p 0.34) for the branch's step 3, after the first step 3 was 6% slower.

The other cases, 3 runs each (load 3.46 to 6.32 at the runs' ends):

| Case | `safe-base` files/s | `safe-c4c` files/s | main ms a file, base / c4c |
|---|---|---|---|
| `raw600` | 133.4 (130 133 139) | 131.1 (139 123 131) | 1.333 / 1.219 |
| `rawjpeg600` | 342.0 (342 371 297) | 326.6 (351 305 327) | 0.674 / 0.659 |
| `rawjpeg600`, lazy | 246.2 (247 246 240) | 239.4 (239 240 233) | 0.563 / 0.584 |
| `real3k` | 653.3 (624 653 698) | 638.0 (592 638 693) | 0.362 / 0.332 |
| `real3k`, lazy | 627.5 (628 639 625) | 644.5 (660 596 644) | 0.294 / 0.287 |

The raw sets exit 1 on every build (their 55 CR3 files are not supported), as in the rounds before.

`raw600`, `rawjpeg600` (plain and lazy) and `real3k` were lower in 3, so they ran 8 times each (runs 4 to 8 added to the 3; the gate held each start under 5, and the load was 3.76 to 8.08 at the runs' ends):

| Case | `safe-base` files/s | `safe-c4c` files/s | p | main ms a file, base / c4c | p |
|---|---|---|---|---|---|
| `raw600` | 135.0 (130 133 139 135 130 139 135 144) | 136.4 (139 123 131 135 138 139 135 139) | 1.00 | 1.299 / 1.272 | 0.72 |
| `rawjpeg600` | 308.2 (342 371 297 286 286 342 276 319) | 321.6 (351 305 327 286 352 352 317 295) | 0.57 | 0.670 / 0.719 | 0.16 |
| `rawjpeg600`, lazy | 246.8 (247 246 240 247 271 247 234 279) | 243.6 (239 240 233 206 247 247 298 270) | 0.57 | 0.563 / 0.578 | 0.19 |
| `real3k` | 663.0 (624 653 698 673 595 698 653 697) | 665.7 (592 638 693 579 635 695 699 698) | 0.88 | 0.358 / 0.335 | 0.06 |

None is slower in files/s. The one-way round's open figure, `raw600`'s main thread (9% higher in its 8 runs, p 0.06), is 2% lower here (p 0.72): it is not seen again. `rawjpeg600`'s main thread is 7% higher in the 8 runs, with p 0.16 and higher files/s; not shown to be real, and within what the goal accepts (a main-thread difference within the noise with the same files/s).

## The measures of "What is there now", before and after

| Measure | Before (`0bc311ef`) | After (`56f614ec`) |
|---|---|---|
| Error dialogs after a disk-full stop | 90 on a full disk at the 10th write of `s1-n99` (measured) | 1 (measured) |
| Names in the undo record that the unit did not claim | the names of a stem that was given back (a failing test) | none (the test passes) |
| A photo revived with a file outside the library as its master | possible (a failing row) | not: a failed copy is a failure (the row passes) |
| Memory for one file | its size: 1,502 MB peak for two 700 MB videos (measured) | at most 512 MB for a file read whole; a larger one is streamed: 106 MB peak for the same videos, 112 MB as downloads (measured) |
| Hand-written code that a library has | the 10 items of the survey | 9 done; the thumbnails keep their own write, as GLib's was 7% slower at P8 (measured) |
| Comment lines per code line | 0.27 by the script (795 of 2,918; 0.29 in the goal, which counted the license blocks), up to 0.95 in one file | 0.17 (590 of 3,533, with the new files of `src/threads` and `src/util`), at most 0.32 in one file |
| Tests of the code that deletes files | none for `generate_unique_unit()` or `ImportJournal.clean_up()` | `/unique-unit/...` and `/import-journal/...`; 26 test programs (24 before) |
| Product lines | | +952 −966, net −14 (below) |

## Lines of product code

Measured with the scratchpad's `lines2.py`: `src/`, without `BenchCounters.vala`, `BenchmarkImport.vala` and the `#if BENCHMARK` blocks of product files, from `63be3bcb`:

| To | Code | Comments | Blank | All |
|---|---|---|---|---|
| step 1 (`524b1d7d`) | +85 −46, net +39 | net +10 | net +8 | +122 −65, net +57 |
| step 2 (`df830066`) | +424 −109, net +315 | net +61 | net +58 | +576 −142, net +434 |
| step 3 (`82c94545`) | +487 −243, net +244 | net +59 | net +43 | +661 −315, net +346 |
| step 4 (`0d7d1962`), the end | +488 −244, net +244 | +381 −682, net −301 | net +43 | +952 −966, net −14 |

So there are fewer product lines than in `safe-base` (14), but more code lines (244): the streaming lane and the camera download into a file are about 276 code lines of step 2, and step 3 took away 71 (86 in its first version, which also took the thumbnails' write loop). Tests, docs and `build-aux` are not counted.

## What is left

What the big-picture review found that this round did not do. The goal put each of them out of the round. Each is the review's finding, not checked in this round, except where it says so:

- **Splitting `BatchImport`** into the commit and the hand-over, with tests that drive it, and the "is this a download?" checks in one place (about 7, the review's count): the next round (the owner's).
- **The readers and workers as two `GLib.ThreadPool`s** (~100 lines less): not in this round (the owner's). GLib's pool queue has no bound, so it needs P8 and the camera check to show that it is not slower and holds no more.
- **The RAW developer is chosen twice**: in the worker (`RawDevelopment.make()`), and again on the main thread "by the same rule" (`add_developments` in `BatchImport`). If the two differ, `set_raw_developer()` can develop on the main thread and the thumbnails are made again. The review's fix: pass the worker's choice as final.
- **Workers read settings** (GSettings) during their writes.
- **Disk I/O on the main thread**: `has_master_file()` (`LibraryImportView`), and `ImportManifest.add_result()` (a `query_is_directory()` for each aborted file).
- **Videos and photos check for duplicates in another order.**
- **The hand-over backlog has no bound**: each `CompletedImportObject` holds a preview pixbuf, and the window does not cover the hand-over list. Whether it grows in practice is a guess.
- **The main thread's time for each file in `real3k`**, higher since the tidy round, with the same files/s: not looked into.
- **Pairing the camera's RAW+JPEG files once** (the page and the listing both pair them).
- **The byte budget is a fixed 2 GB**, whatever the machine's memory (the review's guess: too much for 4 GB). Now that no file above 512 MB goes through it, it could be made smaller without refusing a file; not tried.

## Not done, or not checked

- **A large photo** is tested only with every file streamed (`LARGE_FILE_MB=1`): the bench has no photo above 512 MB. The large file at the default size is a video.
- **A large camera file** is checked only with a camera build that streams every file above 1 MB (`cam2-stream-all.patch`, as a camera build has no benchmark variables), at step 3 (`cam-c3s` from `6750ab60`): 2 runs on each of the pairs card (173 of its 198 files above 1 MB) and the mixed card (10 of 87), against `cam-safe-base`, 0 differences, the same 99 and 81 imported (measured). No camera file above 512 MB, and no real camera, was tried.
- **How often the guess of the folder is right** for a card or a camera is not measured: the bench corpus's modification times are not the days the files were shot, so every unit of it is moved when it is streamed.
- **`safe-c2b`'s checks without streaming** are those of the first version of step 2 (`safe-c2`); see "The checks of each step".
- **Old journals with temporary files** left by builds before step 3 (a write killed between `set_data()`'s temporary and its rename): the journal no longer looks for them, so such a temporary stays in the library's folder (read from the code). It needs a killed import of an earlier build of this fork; no release has that build.
- **A failed write's error** other than a full disk was not made in a check: the `FileError` of each errno is GLib's (`g_file_error_from_errno()`), the same as for the library copy; on the base a thumbnail's failed write was `FILE_ERROR` for every errno, and now `EIO` is `DISK_FAILURE`, which stops the import, as for the library copy (measured with GLib 2.88 in the bench image: `EIO` is `FileError.IO`; `EFBIG` and `EDQUOT` are `FAILED`, `FILE_ERROR`).
- **`download_to()`** is an addition to the API of `BatchImportJob`, with a default; only the camera's job overrides it.
- **A name given back after a race with another process** stays in the journal (step 1); its harm is a guess, as above.
- No pull request, issue or comment was made; the branch is pushed to the fork.
