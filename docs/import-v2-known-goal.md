# Goal: one answer to what the library knows, one way to make a thumbnail, and the small duplications

This goal is for the engineer (or agent) who does the next round of work on the v2 import. It is the whole goal: run it with `/goal docs/import-v2-known-goal.md` and no other prompt. Read it first. It says what the work is, what "done" means for each step, the order, the checks, and the decisions that are not yours. The background:

- `import-v2-rows-report.md`: the round before this one. Its section "What to target next" says that P8 at 12,000 files is bound by the workers' CPU (decoding and scaling), not by the main thread.
- The review of the import's structure after that round (2026-12-07, in the conversation that wrote this goal; its findings are in "What is there now" below).
- `import-pipeline-design.md`: the design notes (P5 the thumbnails, P6 the decision, P10 the commit).

## The goal, in one paragraph

Three things are done two or more ways in the import today. First, what the library knows about a file: the workers ask a per-import `ImportIndex` (by XXH3), and the committer asks the collections, then the database (`get_duplicate_ids()`, one `SELECT` a file), then the trash and the offline bins, where a lookup by contents walks the whole bin. The index's own header says it is "a filter, not the decision", so the two can disagree, and code exists for each way they do. Second, a thumbnail: about six paths make one, with two size rules and three scalers (an area average, gdk-pixbuf's `HYPER`, and `BILINEAR`); a photo smaller than the largest size is enlarged with `HYPER`, which is likely most of the workers' gdk-pixbuf time at P8. Third, small things written twice or by hand where Gee or GLib has them. This round makes one known-file index that both the workers and the committer ask, one thumbnail path with one size rule and one scaler, and then the small tidy-ups.

**What an import gives does not change**: the same rows, files, events, reports, signals and progress that an observer sees, after a cancel and a crash too. The one change allowed is the thumbnails' pixels: their sizes stay the same, their pixels may differ within a tolerance that step 3 measures (see "Decisions").

**The principle (the owner's):** where two paths do one job, they go through the same code; code that a library already has is not written again; fewer lines should follow from that, and are not the aim.

## Where it starts

- Branch `joe/import-v2-known`, worktree `~/scratch/shotwell-known`, made from `joe/import-v2-rows` at 608b1284. Its first commit is this goal. Keep each later commit to one step, or to one item of step 5.
- The baseline build is `known-base`, from the goal's commit, built with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`. Run `build.sh --test` on it and write the result in the report before any change.
- **Pause the two other containers of the Docker VM for the whole round**: `docker pause magictcg_api magictcg_postgres` before the first measurement, and `docker unpause magictcg_api magictcg_postgres` at the end of the round, or when the round stops for any reason. They are not ours: pause and unpause only, nothing else; leave `hindsight` running. Say in the report when they were paused and unpaused.
- Count the measures of "What is there now" on the baseline, with the containers paused, and write them in the report. The report gives them again at the end.

## What is there now (read at 608b1284; the numbers measured in the rows round, 2026-12-06 and 07)

The known-file questions:

| What | Now | How to count it |
|---|---|---|
| `ImportIndex` (`src/import/ImportIndex.vala`) | per import: a set of the library's XXH3s (every photo and video, any state), a map of the revivable ones (trash or offline) to their master file, and the first file of each XXH3 in this import. Built from `get_known_hashes()` and `get_revivable()` (`LibraryImportView.vala`). Asked by the workers (`in_library()`) to skip a duplicate, and by the committer (`earlier_in_import()`) | read |
| What `decide()` asks (`ImportDecision.ask_library()`) | in this order: the file's photo and video in the collections (`photo_of_file`, `video_of_file`); for a video, the database (`duplicate_video_id`), then the offline bin by file and by contents; the index (`earlier_in_import`); the database (`duplicate_photo_id`); then the trash and the offline bin, by file and by contents. `ImportLibraryView` has 11 methods for it | read |
| The database's duplicate query | `PhotoTable.get_duplicate_ids()` / `VideoTable`: `SELECT id ... WHERE filename=? OR xxh3=?`, once a file on the main thread: 12,000 at P8 12,000; 27 of the main thread's 1,170 samples (2.3%) in the rows round's head profile | the rows round's counters and profile |
| A lookup by contents in the trash or the offline bin | `MediaSourceHoldingTank.fetch_by_hashes()` walks every source of the bin (`MediaDataRepresentation.vala:333`), once for each duplicate whose photo is not found by file | read; not measured (no set has a large trash) |
| Statements prepared per file | 0.0008 at P8 (the kept statements of the rows round) | the rows round's counters |

The thumbnails:

| What | Now | How to count it |
|---|---|---|
| The sizes | `LARGE` 512, `BIG` 360, `MEDIUM` 128 (`ThumbnailCache.Size`), each a best fit that enlarges (`Scaling.for_best_fit(scale, true)`) | read |
| Size rule 1, `photo_thumbnail_sizes()` | the image fitted to `BIG * 2` (720) first, then each size fitted to that | read |
| Size rule 2, `untransformed_thumbnail_sizes()` | each size fitted to the image as shown | read; whether the two rules ever give different sizes is for step 2 to count |
| The paths that make an import's thumbnails | (a) a JPEG: `JpegAnalyzer` → `ThumbnailMaker.from_jpeg()`, a DCT-scaled decode and `JpegScaled.scale_area()`, rule 1; null if a size is larger than the decode, then (b) `generate_for_photo()` with `JfifReader.scaled_read()` → `GlycinReader.scale_down()`, which is an area average when shrinking and `scale_simple(HYPER)` when not; (c) any other format: `generate_for_photo()` with `DecodedPictureReader.scaled_read()`, `HYPER`; (d) a RAW's development: `generate_for_untransformed_photo()`, a full decode and `BILINEAR`, rule 2; (e) the camera JPEG of a pair: `JpegAnalyzer` with rule 2; (f) a video's frame: `generate_for_video_frame()`, `HYPER` | read |
| P8's photo | 357×233, so every size but `MEDIUM` is an enlargement, and every P8 file goes (a) → (b) and is enlarged to 720×470 with `HYPER` | read |
| The workers at P8 12,000 | all CPUs of the VM busy; of all samples gdk-pixbuf 27%, libjpeg 22%; in the workers' samples gdk-pixbuf about 48%, libjpeg 25%, `scale_area` 13%; the decode scope about 5.7 ms of CPU a file. That the gdk-pixbuf time is the `HYPER` enlargement is read from the code, not from the stacks | the rows round's all-threads profile |
| Thumbnail bytes at P8 12,000 | 814 MB, for 380 MB of copies | the rows round's write split |

The small duplications (read at 608b1284 unless marked):

| What | Where |
|---|---|
| `made.record(x); made.hold(x);` three times | `LibraryImportStages.vala:376`, `:516`, `:535` |
| `is_large` twice, as `int64` and as `uint64` | `ImportPipeline.vala:497`, `LibraryImportStages.vala:357` |
| The first failure that aborts, three times (reported by a sweep, verify first) | `ImportList.fail` (62–75), `ImportCommit.failed` (103–110), `BatchImport.report_failure` (124–139) |
| The list of files without their pairs, rebuilt three times (reported, verify first) | `ImportList.pair_files` (228–233), `camera/ImportPage.vala` `auto_match_raw_jpeg` (1232), `BenchmarkImport.vala:358` |
| `completion_list`, a `HashMap` that is only iterated, so the order in which completions are told is undefined | `ImportHandOver.vala:128–168` |
| Removing many items from a list one by one where `remove_all()` with a `HashSet` does it (reported, verify first) | `ImportList` |
| `ImportEvents.place()` keeps a sorted list by hand where a `TreeSet` does it (reported, verify first) | `ImportEvents.vala` |
| `content_hash_file()` and `content_hashes_file()` read a file the same way (reported, verify first) | `ContentHash` |
| `ByteBudget` polls its cancellable every 100 ms where `Cancellable.connect()` wakes it (reported, verify first) | `ByteBudget` |
| `FolderWalk` asks for `standard::*` and passes a null cancellable (reported, verify first) | `FolderWalk.vala:23` |
| A path joined by hand where `Path.build_filename()` does it (reported, verify first) | `LibraryFiles.vala:44` |

Rejected already, with reasons, in `import-v2-safe-goal.md` ("Not in this round"): `BoundedQueue`, `ReorderBuffer`, `ByteBudget` as a semaphore, `BlockReader` against GIO, the journal as a `KeyFile`, `FolderWalk` as async, `fallback_copy`, a `HashMultiMap` for pairing. Do not take them up again.

## The steps

### 1. One known-file index, asked by the workers and the committer

- One per-import index answers every question of `ask_library()` but the file's own photo or video in the collections, which are hash maps already: by contents (XXH3) and by master file, it gives the photo or video, its id, and its state (registered, offline, trash). It is built at the import's start from the same reads as today's index (one query for the hashes and states, not one a file), and it replaces `ImportIndex`'s set and revivable map; `first_in_import` stays in it.
- The workers ask it as they do today (to leave a duplicate alone). The committer's `decide()` asks the same index, in the same order as today, so the duplicate rule, the order of the questions and what each answer means do not change; only where the answer comes from. The database's duplicate query and the walks of the trash and offline bins are gone from the import. The header of the index then says what it is: the import's one answer to what the library knows.
- **The index stays current during the import.** It is told on the main thread of what the import itself adds (as `imported()` is today) and of what changes the library outside the import while it runs: a photo or video added (the library monitor, another import), removed, trashed, restored, or marked offline or online. Use the collections' signals (their contents-altered and their bins' signals), not a new path in each place that changes the library. The workers read it under its mutex, as today.
- `ImportLibraryView` keeps only what the index cannot answer; say in the report how many methods it has after.
- `-Ddupe_detection=false` still detects nothing.
- **A test** (`meson test` if it can be one, or a bench case): a photo trashed, one restored and one removed from the library while an import runs, each with a file of the import that has its contents; the decisions are those of the base for the same order of events.
- **Done when** the duplicate queries during an import are 0 (a `BENCHMARK` counter, from the statements' counter of the rows round), the checks of this step pass, and the main thread's time per file at P8 12,000 is lower in a first 3 runs against the base, with files/s not lower.
- **Checks at this step:** the fast checks; `collide-pairs` (plain and lazy); the hide check; the observers' record; the camera check (the camera page asks the same questions); the bug runs.

### 2. One size rule

- Count, over every set of the checks, whether the two size rules ever give a different size for one photo (a script that runs both on each photo's dimensions as shown, with every orientation). Write the count in the report.
- If they never differ, keep one of them (the simpler, `untransformed_thumbnail_sizes()`, or one function that both callers use) and remove the other. If they differ for any photo, stop and ask the owner which wins: it changes the size of some thumbnails, which this round does not allow by itself.
- **Done when** one function gives the sizes of every thumbnail the import makes, and every thumbnail the checks make has the size it has at the base.

### 3. One way to make a thumbnail

- One function makes the three thumbnails of a decoded image (an RGB pixbuf, turned to the photo's orientation): each size from the smallest image already in hand that is at least that size, or from the image itself when it is smaller. One scaler: an area average when shrinking (`JpegScaled.scale_area()`, as `scale_down()` uses) and one cheaper filter than `HYPER` when enlarging (`BILINEAR` by default; measure it against `HYPER` and say which). No intermediate image at 720 is made unless it is one of the sizes.
- Every path of "What is there now" ends in it: the JPEG's DCT-scaled decode, `generate_for_photo()`, `generate_for_untransformed_photo()`, the camera JPEG of a pair, and the video frame. What differs between them is only how the image is decoded. `ThumbnailMaker.from_jpeg()` no longer gives up when a size is larger than the decode.
- The thumbnails made after the import (`LibraryPhoto.generate_thumbnails()`, a rotation, an edit) are out of this round unless they share a function that changes; if one does, say so in the report and check it.
- **The tolerance is measured.** Compare every thumbnail of the default matrix cases, `formats-good`, `videos`, `jpeg24` and P8 3,000 with the base's: the mean and the largest difference per channel (of 255), and the share of pixels that differ by more than 8, by set and by path (a)–(f). Write them in the report. The checks' `THUMBNAIL_TOLERANCE` is then the largest difference measured, rounded up, if the mean is under 2 of 255 in every set (`scale_down()`'s own comparison with `HYPER` gave 0.6 to 1.9). If the mean is 2 or more in any set, stop and ask the owner, with a few of those thumbnails side by side with the base's.
- **Done when** every thumbnail has the base's size, the pixels are within the tolerance, the checks pass, and P8 is faster: files/s at P8 3,000 and 12,000 higher at a rank test (10 runs each against the base), with the workers' CPU per file lower in a profile. `jpeg24` is not slower.
- **Checks at this step:** the fast checks; `formats-bad`, `formats-good` and `large-video` (plain and lazy); `videos` (plain and lazy); the SHOTWELL developer cases with `OMP_NUM_THREADS=1`; the camera check; the streamed checks.

### 4. The design notes, after steps 1 to 3

- P6 says where the answer to "what does the library know" comes from and how it stays current. P5 says the one size rule, the one path and the one scaler, and the tolerance with its numbers.

### 5. The small tidy-ups

One commit for each item, in this order; each item that a sweep reported is read first, and if it is not as reported, say so in the report and leave it.

1. `ImportMadeFiles.claim(x)` (or the name that fits) for the `record` and `hold` pair.
2. One `is_large`, in one place, with one type.
3. One helper for "the first failure that aborts the import", used by the three places, if they are one rule; if they are three rules, say how they differ and leave them.
4. One function for the list of files without their pairs, used by the three places.
5. The Gee and GLib changes: `completion_list` in the order of insertion (a `LinkedHashMap` is not in Gee: use an `ArrayList` beside the map, or a `TreeMap` by sequence) and say whether that changes the order an observer sees; `remove_all()`; a `TreeSet` in `ImportEvents.place()` if it keeps the events' order and is not slower at `events-*`; `content_hash_file()` through `content_hashes_file()`; `ByteBudget` woken by `Cancellable.connect()`; `FolderWalk` asking only for the attributes it reads, with the walk's cancellable; `Path.build_filename()`.

- **Done when** each item is done or left with its reason, and the fast checks pass at each commit that changes code.

### 6. Comments, design notes and the report

- Comments say what the code does now. The report, `docs/import-v2-known-report.md` (see "Definition of done").

## Checks

The check rules of the rows round, against `known-base`, with that round's scratchpad scripts (`/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad/evt/` and `.../scratchpad/rows/`). `THUMBNAIL_TOLERANCE=8` until step 3, then the tolerance that step 3 measures.

- **A commit that changes only comments or docs gets no checks.** `build-aux/bench/comments-only.py <parent>` proves that it changes no code. Its build and `meson test` still run if it is the head.
- **At each step, the fast checks:** `meson test`; the default matrix cases; the crash checks. And the checks that the step names.
- **At the head, the full set:** the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, `formats-bad`, `formats-good` and `large-video` (plain and lazy), `videos` (plain and lazy), the 20 invariant cases, the crash checks and the crash series, the bug runs, the observers' record, the camera check, the hide check, the streamed checks (`SHOTWELL_LARGE_FILE_MB=1`), the `events-*` sets and the events oracle.
- **If the head fails a check that a step did not run,** find the step by running that check on each step's build, and say so in the report.
- **Against `own-base` at the end:** the same 15 SAME and 8 DIFFERENT as at the end of the rows round, with the thumbnails compared at the measured tolerance; any other difference is a thumbnail's pixels within it, or a failure.
- **Speed runs never overlap check runs** (the bench lock, `/tmp/shotwell-bench.lock`).

The report says which build each row is of.

## Definition of done for the whole round

1. Steps 1 to 6 are done, or stopped at an owner decision and said so.
2. `meson test` passes.
3. Every check above passes where it runs, or its differences are the ones decided (the thumbnails' pixels within the tolerance).
4. Faster where the work was cut, and not slower anywhere. Every speed run goes back to back with no load gate, each run paired with the base (one base run, one head run, in turn), with the 1-minute load at its start recorded, and the two containers paused:
   - P8 at 3,000 and at 12,000 files: 10 runs each against the base, medians and a rank test. Files/s higher at both (step 3's criterion); the main thread's ms per file and its busy share not higher.
   - `jpeg24`: 8 runs against the base, means and a rank test. It must not be slower.
   - `real3k`, `raw600`, `rawjpeg600` and the lazy cases: 3 runs each, 8 for any case that is lower in 3, and 16 for any still lower in 8, with means, and a rank test for any case run 8 times or more.
   - If P8 is slower, find the step by building each step.
5. The structure is the measure: 0 duplicate queries in an import; no walk of a bin; one function for the sizes; one function that makes the three thumbnails, with one scaler for shrinking and one for enlarging; the number of `ImportLibraryView` methods before and after.
6. A profile of P8 at 12,000 files at the head, as in the rows round (main thread with DWARF stacks, every process with frame pointers, cut to the import), with what it says the next round could target, and the workers' CPU per file before and after.
7. A report, `docs/import-v2-known-report.md`, with:
   - for each step and each item of step 5: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - step 3's pixel table and the tolerance it gave;
   - the lines of product code (code, comment and blank lines, without tests, docs, `build-aux` and the benchmark-only code) against `known-base`, by step, and the comment density;
   - when the containers were paused and unpaused;
   - the cost of the round's checks (wall time of each kind);
   - a plain list of what is not done or not checked.

## Order

Step 1 first: it is the largest, and the structure of the decision it leaves is what step 5's items sit in. Then step 2, the size rule, because step 3's one path needs one rule and step 2 may stop at an owner decision. Then step 3, measured against the base for its pixels and its speed. Step 4 writes the design notes while steps 1 to 3 are fresh. Step 5 last: its items are small, and some may disappear in steps 1 to 3.

## Decisions that are the owner's, not yours

Decided already (the earlier rounds):
- No index of the library outlives an import. The camera page asks once per refresh, at most 5 a second.
- The duplicate rule is the hash alone. A later copy of a file that failed is a "File error".
- The decision is made on the main thread, in the order of the files (P6).
- The two pacers of the main thread, the page's refresh limit, and the camera page's preview loader stay as they are.
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable; at P8 12,000 the import is bound by the workers' CPU.
- Files above 512 MB are streamed. Every write of the import fails with the `FileError` of its errno.
- The RAW developer is chosen once, in the worker.
- One SQL transaction a tick of the delivery; a crash loses the open tick's rows.
- SQLite's settings do not change; WAL is out (it does not work on a network file system).
- A commit that changes only comments or docs gets no checks.
- P8 is measured at 3,000 and 12,000 files; `p8.sh` keeps 3,000 as its default.
- Speed runs go back to back with no load gate, each paired with the base.
- The day of an event stays as it is (fork issue jbylund/shotwell#77).

Decided for this round (2026-12-07):
- The scope is the three items, in this order: the known-file index, one thumbnail path with one size rule, the small tidy-ups.
- **The thumbnails' pixels may change; their sizes may not.** The same dimensions as today, small photos enlarged as today, with one scaler; the checks compare the thumbnails at a tolerance that step 3 measures.

Chosen by this goal; the owner may change it before the round starts:
- **The index follows the library's changes during the import** through the collections' signals, so its answer is the one the database and the bins give today. The other way, an index read once at the start and not kept current, would make a file a duplicate of a photo removed during the import; it is simpler, and the owner may prefer it.
- **The committer asks the index, in order, on the main thread**; the decision does not move into the workers. The workers ask the same index to leave a duplicate alone, as today. With the committer's question a map lookup, moving the decision would save little on the main thread (measured: the duplicate query is 2.3% of it) and would need the order of the files in the workers.
- **`BILINEAR` for enlarging**, unless step 3's measure shows another is as cheap and closer to the base.

Still the owner's during the round:
- **Which size rule wins, if the two ever differ** (step 2).
- **A thumbnail mean difference of 2 of 255 or more in any set** (step 3).
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob`, or what a signal reports.
- **A rise of the main thread's time at P8, or a lower files/s, that the runs show to be real**, at P8 or `jpeg24`.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- `fallback_copy` (`LibraryFiles.vala:276`, used by `LibraryFiles.duplicate()` on a network file system): it never checks `fclose()` or a flush, and its `len < 0` and `out_len < 0` checks are dead (the values are `size_t`). It is upstream code outside the import; a fork issue or an upstream fix, with the owner.
- The thumbnails made after an import (rotation, edits, `LibraryPhoto.generate_thumbnails()`), unless step 3 changes a function they share.
- Freeing the photo's metadata in the worker (16% of the main thread at P8 12,000 in the rows round's profile).
- Writing the event's id in the row's `INSERT` instead of an `UPDATE` in the flush.
- A `UNIQUE` index on the content hash.
- The workers' decode at a camera's resolution (`jpeg24`), and a 33 MP set.
- The peak memory that rose in the rows round (+30 MB at P8 12,000, +55 MB at `jpeg24`, not explained).
- The page and the sidebar while importing.
- Merging the pacers; removing the benchmark code.

## How to work

As in the rows round (`import-v2-rows-goal.md`, "How to work"), and:
- The speed runs go back to back, paired with the base, with no load gate (`LOAD_MAX` is 1000 by default in the scratchpad's `p8-multi.sh` and `speed-gated.sh`).
- Every claim in the report says whether it was measured, read, or a guess.
- Subagents run on Sonnet (`model: "sonnet"`).
