# Goal: one way for each thing the import does, and the bugs the review found

For the engineer (or agent) who does the next round of work on the v2 import. This is the whole goal: run it with `/goal docs/import-v2-one-way-goal.md`, with no other prompt. Read this first. It says what the work is, what "done" means for each step, the order, and the decisions that are not yours. The background:

- `import-v2-tidy-report.md`: the round before this one, and its open items.
- The four commits after that report, on `joe/import-v2-simple` (`27d8fe56`..`21d385a6`): the import reads a set of the library's XXH3 for one import only, and the camera page's "Hide imported" asks the library once a refresh, at most 5 refreshes a second. No index of the library outlives an import.
- `import-pipeline-design.md`: the design notes. Some of them no longer match the code (step 6).
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import.

## The goal, in one paragraph

A review of the import at `21d385a6` (2026-12-05) found the core in the right shape: a serial dispatcher, readers, workers and a memory budget; decisions in file order; a pure, tested `decide()`; `ImportMadeFiles` with its journal; one rule to choose a RAW development; no state kept current by signals. It also found four places where one thing is done two or three ways, and four bugs from before this work. This round fixes the bugs and makes each of those things one way. **Outside the bugs and the decisions below, what an import gives does not change**: no name, mode, row, thumbnail, report or signal that an observer sees.

**The principle (the owner's, from the owners round):** where two paths do one job, they go through the same code. A copy kept equal by hand is in the wrong place.

## Where it starts

- Branch `joe/import-v2-one-way`, worktree `~/scratch/shotwell-one-way`, made from `joe/import-v2-simple` at `21d385a6`. Its first commit is this goal. Keep each later commit to one step of the order below.
- Baseline build: `oneway-base` from the goal's commit (the product code of `21d385a6`), built with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`. Run `build.sh --test` and write the result in the report before any change.
- Count the measures of "What is there now" on the baseline, and write them in the report. The report gives them again at the end.

## What is there now (read at `21d385a6`)

| What | Now | How to count it |
|---|---|---|
| Bugs found by the review | 3 read from the code, 1 not checked (below) | read; a test each |
| Rules for "this file is a duplicate" | 2: the workers' `ImportIndex` (XXH3 alone), and the main thread's SQL (`PhotoTable.get_duplicate_stmt`: `filename OR ((xxh3 OR legacy md5) AND file_format)`, with the format from the file's name) | read |
| Places a refusal is kept | 3: `ImportAnalysis.kind/result/refused_file`, `ImportWritten.refused` (and `write_photo` can change `PhotoAnalysis.result`), merged back in `BatchImport.case_of` (`BatchImport.vala:298-311`) | read |
| Ways a unit's files are written | 2: a copy (`metadata` from the bytes, time from the source file) and a download (`get_download_metadata()`, `get_download_time()`), in `LibraryImportStages.write_files` (`:395-441`) | read |
| Times the modification time is taken for one photo | 3: the source file's or the download's, then `final_timestamp` from the written file (`:447`), which is the one the row gets | read |
| Where a file refused by its name is refused | after it is read and hashed (`LibraryImportStages.analyze`, `:328-335`), though its kind is known at the listing (`ImportFileKind.of`) | read |
| Design notes that do not match the code | P6, P10, P12, P15, P16, section 4, section 5's note, and the `ImportIndex` comment on tombstones (`ImportIndex.vala:11`) | read |
| Product lines | to be counted | `git diff --stat` without tests, docs, `build-aux` and benchmark-only files |

## The bugs

All four are there before this round. Each fix comes with a test that fails before it.

- **A. A file whose size changes while it is read ends the whole import as a disk failure.** `BufferedFileReader.read()` and `read_member()` throw `IOError.FAILED` when the bytes read differ from the size (`BufferedFileReader.vala:49-50`, `93-94`). `ImportResult.convert_error` maps `IOError.FAILED` to `DISK_FAILURE` (`ImportResult.vala:115-116`), which is an abort: every file not done yet fails with it. It happens when `LibraryMonitor` auto-imports a file that is still being written. **Fix (the owner's, 2026-12-05):** a file that changed while it was read is a `FILE_ERROR` of that file, and the import goes on. So is a file that grew while it was read (today its first `size` bytes are imported): the read checks that the file ends where its size said. A real read error (`EIO`, also `IOError.FAILED` from `BlockReader.make_error`) stays a disk failure: the short read needs its own error, not a change of the mapping.
- **B. After a disk-full abort, files cancelled before they were read are reported as the user's cancel.** `decide()` gives `abort_result` only to a file with no error (`ImportDecision.vala:181-182`). A file that the abort cancelled has `IOError.CANCELLED` and no hashes, so step 2 reports it as `USER_ABORT` (`:184-191`). Fix: a file cancelled during a non-user abort gets `abort_result`.
- **D. With RAW+JPEG pairs, the progress never reaches 100%.** The listing's total counts each member's size, the JPEG too (`ImportList.vala:81-115`); `BatchImport.progress_size()` counts only member 0 (`BatchImport.vala:186-190`). Fix: the progress of a unit is the size of all its members, as the listing counted them.
- **E (not checked). A later duplicate of a file that then fails is reported as a duplicate of a file that is not in the library.** The workers' index names the first file with the contents (`earlier_in_import()`); if that file fails at the commit, the later one is still reported as its duplicate. Step 0 finds out whether this is real. If it is, it is fixed in step 1 like the others; if it is not, the report says why.

## The steps

"Done" is a check (a grep, a test, a count or a run), not an argument.

### 0. Measure, and the tests of the bugs (benchmark and tests only)

- The tidy round's open check: 8 interleaved runs of `rawjpeg600` and `real3k-lazy`, `oneway-base` against `tidy-base`.
- A test for each of A, B, D that fails on `oneway-base`, and a test or a run that shows whether E is real.
- A test for the misnamed copy (a copy of a library photo under a name of another format), which shows today's report (`FILE_ERROR`, "its contents were in the library … and are not now"). Step 2 changes it.

Done when: the numbers are in the report, and each test fails on `oneway-base` (or the report says why one cannot be made).

### 1. The bugs

One commit each, with its test.

Done when: the tests pass and the checks pass with no difference outside the fixed cases.

### 2. One rule for a duplicate

The workers' index and the main thread's query use the same rule (the owner's, 2026-12-05): equal XXH3 is a duplicate, whatever the file is named; for a legacy row (MD5 only), equal MD5. The SQL drops `file_format`. A misnamed copy is reported as already imported, not as an error.

Also look at the SQL's `filename=?` term: `ask_library()` asks for the file by its path before it asks for its contents (`ImportDecision.vala:225-240`). If the term only finds what that has found already, it goes.

Done when: one function says what a duplicate is, and the workers and the SQL both follow it (read, and the test of step 0 gives the decided report); the checks pass, and the misnamed-copy test is the only difference.

### 3. One place for a refusal

A refusal is one field of the item (the result and the file the report names), set by the stage that refuses: the analysis, or the write. `ImportWritten.refused` goes, `write_photo` does not change `PhotoAnalysis.result`, and `BatchImport.case_of` copies the field and merges nothing.

Done when: a grep for `refused` finds one field and its setters; the checks pass with no difference.

### 4. One way to write a unit's files

A copy and a download are one path. What differs is only where the bytes come from (the read of the source file, or the job's download) and the metadata and time that name the folder come from the bytes for both, as a copy does now (`photo.metadata`, and the file's time where the bytes have none; the owner's, 2026-12-05). A camera import's folder can change in rare cases, such as when gphoto's EXIF fetch at preview time failed or differed from the file: the report says in which cases of the camera check, if any.

The modification time is taken once, from the written file, and that value is the row's.

Done when: one call writes the unit for both; `query_file_modified` is called once per photo (grep); the checks and the camera check pass, with only the decided difference.

### 5. A file refused by its name is refused in the listing

`ImportRequest.of` knows the kind from the name. A file given by itself that is `UNSUPPORTED` or `NOT_AN_IMAGE` fails in the listing, with no read, and the pipeline sees only photos and videos. `ImportAnalysisKind.REFUSED_BY_NAME` and step 2's branch in `decide()` go.

What changes (the owner's, 2026-12-05): an unreadable non-image given by itself is reported as `NOT_AN_IMAGE` (or `UNSUPPORTED_FORMAT`), not as `FILE_ERROR`, because it is not read. The benchmark's fault injection (`fail_every`, `skip_every`, `LibraryImportStages.vala:338-345`) uses `refused_by_name`; it moves to a hook that does not shape the product code (the reader, or the listing).

Done when: no file refused by its name is read (a count in a benchmark run, or a test); the checks pass with only the decided difference.

### 6. The design notes and the comments match the code

P6, P10, P12, P15, P16, section 4 and section 5's note, and the `ImportIndex` comment on tombstones, say what the code does after steps 1 to 5.

Done when: each named part is read against the code, and the report lists what changed.

### 7. What is left

Count the measures of "What is there now" again. List what the review found that this round did not do, and why.

## Checks, for each commit

Against `oneway-base`, at `THUMBNAIL_TOLERANCE=8`:
- the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, and `videos` (plain and lazy);
- the 20 invariant cases;
- the crash checks (folders and lazy jobs);
- the observers' record (`build-aux/bench/observers.py`) against the benchmark build of `oneway-base`: compare what does not depend on timing;
- the camera check (`cam2-import.sh`, 6 runs with the order alternated, and 2 self runs) after steps 1, 2, 4 and 5;
- the hide check (`cam2-hide-check.sh`, thumbs, mixed and pairs cards) after steps 2 and 4.

Against `own-base` at the end: only the differences decided in the owners round, and those decided for this one.

## Definition of done for the whole round

1. Steps 0 to 7 are done, or stopped at an owner decision and said so.
2. `meson test` passes, with the new tests.
3. Every check above passes at each commit, or its differences are the ones decided.
4. Not slower: P8 after step 5 and at the end, 10 runs interleaved, medians, each run started under a load gate (the 1-minute load average under 5), with the load reported. Then `real3k`, `raw600`, `rawjpeg600` and the lazy cases, 3 runs each, and 8 for any case that is lower in 3.
5. Fewer product lines than `oneway-base`, or the report says why not.
6. A report, `docs/import-v2-one-way-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code, without tests, docs, `build-aux` and the benchmark-only files;
   - a plain list of what is not done or not checked.

## Order

Steps 0 to 7, in that order. The bugs come first because A can stop an import of many files for one file. The duplicate rule comes before the refusal because both change `decide()`, and the rule changes a report. The write paths come after, so that their diff is only the write. The refusal by name is last of the code steps because it changes what enters the pipeline.

## Decisions that are the owner's, not yours

Decided already:
- No index of the library outlives an import; the camera page asks once a refresh, at most `LIBRARY_REFRESHES_PER_SECOND` (5) a second (2026-12-05). Do not bring back a session-long set.
- The two pacers of the main thread (the delivery idle and the hand-over timer), the page's refresh limit, and the camera page's preview loader stay as they are (2026-12-05).
- The names `LibraryImportView` and `ImportListedFunc`; the flush into the collections; the start of an import in `BatchImport` (2026-12-04).
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable (unit round).

Decided for this round (2026-12-05):
- Scope: A, B, D, E if real, and steps 2 to 6. Pairing the camera's files once is out (see "Not in this round").
- Bug A: a file that changed or grew while it was read is a `FILE_ERROR` of that file; a real read error stays a disk failure.
- The duplicate rule: the hash alone (XXH3, or MD5 for a legacy row), whatever the file is named.
- The camera's folder and time come from the downloaded bytes, as a copy's do.
- An unreadable non-image given by itself is reported by its name (`NOT_AN_IMAGE` or `UNSUPPORTED_FORMAT`).
- The branch `joe/import-v2-one-way` and the baseline `oneway-base`.

Still the owner's during the round:
- **Any change to what the import gives** beyond the decisions above.
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob`, or what a signal reports.
- **A thumbnail that differs beyond the tolerance**, in any case.
- **A rise of the main thread's time at P8, or a lower files/s**, that the runs show to be real.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- **Pairing the camera's RAW+JPEG files once.** The page pairs them (`ImportPage.vala:1206-1235`, with `ImportList.find_pairs`) and hands both files as jobs, and the listing pairs them again (`ImportList.pair_files`). Pairing once means the page hands a pair as one job: a change to `BatchImportJob`, and it is tied to the open question of "Delete from camera" for a selected part of a pair (F5).
- The camera preview loader as a second ordered pipeline next to `ImportPipeline`: the largest change, with the most risk to the page.
- The main thread's time per file in `real3k`, higher since the tidy round's thumbnail step (0.392 → 0.441 ms), with the same files/s.
- The no-duplicate-detection build handled in two places.
- One error dialog per file on a fatal error, and the camera that stays claimed after an import: both upstream's, in the callers.

## How to work

As in the tidy round (`import-v2-tidy-goal.md`, "How to work"):
- **Load:** the machine is shared. Start every timed run under a load gate (`sysctl -n vm.loadavg`, the 1-minute value under 5), and report the load of each run. Interleave the builds. A case that is lower in 3 runs gets 8.
- **Long runs:** run chains of runs under `nohup`, so that they survive the end of a session, and leave a file when they end.
- **P8 and the matrix:** P8 takes the bench lock, and the matrix does not. Do not run them at the same time. The hide check does not take the lock: run it under `locked.py`.
- **Camera patches:** build the camera builds with `cam2-build.sh` (`git apply --recount`); the macOS `patch` tool rejects these patches.
- **The hide check:** compare against the parent commit, not an older base that has bugs this one fixed.
- **Claims:** a claim is measured, read from the code, or a guess, and says which.
- **Containers:** do not stop containers that are not yours.
- **Identity:** commits as the repo's configured author (check `git config user.email` first, and stop if it is not the personal one); pushes to `origin` only.
