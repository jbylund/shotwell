# Report: the split round

This is the report of the round in `import-v2-split-goal.md`, on branch `joe/import-v2-split`. Each number says how it was found: **measured** (a run or a count), **read** (from the code) or a **guess**.

## In short

- `BatchImport` is now three classes with one job each. `BatchImport` (258 lines, from 669) keeps the listing, the counts and the signals. `ImportCommit` turns an outcome into a row. `ImportHandOver` gives the imported photos to the library.
- Each way a file ends up not imported goes through `failed()`, `exists()` or `stopped()`. Each of them undoes what the file made, in one place, and then reports it. `ImportCommit` has a unit test of 10 cases, and the two listing paths have one of 7 cases (`ImportList`).
- "Is this a download?" is asked of the job in 2 places (from 7 calls and a wrapper).
- The RAW developer is chosen once, in the worker. The committer takes that choice, and a photo is never developed on the main thread at import.
- The readers and the workers are two `GLib.ThreadPool`s. `BoundedQueue`, its test, the reader and worker threads' own code and `readers_running` are gone. The queues' bound is now kept by slots, which are two `ByteBudget`s used as counts.
- What an import gives did not change. Every check passed at every step, with the same results as the base (measured).
- Product code: −11 code lines, +6 comment lines, −17 blank lines, −22 in all (measured). Step 2 added 33 code lines and step 3 removed 44.
- Not slower (measured): at P8, the base's median is 1779 files/s and the head's 1787. After step 3 it was 1772 for the base, 1802 at step 0 and 1819 at step 3. `rawjpeg600` and `real3k`, run 16 times each, show no difference: the means are within 1.7%, and the rank tests give p = 0.53 and p = 0.69. See "Speed".
- Own-base gives the same 15 SAME and 8 DIFFERENT as at the end of the safe round (measured).

## Builds and tests

| Build | From | `meson test` |
|---|---|---|
| `split-base` | d00e75ae (the goal) | 26 of 26 |
| `split-c0` | eae7f583 (step 0) | 26 of 26 |
| `split-c1` | 065d4bb5 (step 1) | 26 of 26 |
| `split-c2` | 3fdf3349 (step 2) | 27 of 27 (adds `import-commit`) |
| `split-c3` | a03d64b0 (step 3) | 26 of 26 (adds `import-commit`, removes `bounded-queue`) |
| `split-c4` | b4f29abe (step 4, comments and notes) | 26 of 26 |
| `split-list` | the worktree at the listing test's commit (test files only) | 27 of 27 (adds `import-list`) |

The camera builds are `cam-split-*` and `camh-split-*`. They have the stage counters through `docs/camera-repro/cam2-stage-counts.patch`.

## The steps

### 0. Measures and tests, before any change (eae7f583)

**What changed.** `ImportStageCounts` (benchmark builds only, `#if BENCHMARK || STAGE_COUNTS`) records four numbers:

- the most items at once in the read stage;
- the most items at once in the work stage;
- with lazy jobs, the most units downloaded and not yet read;
- the most bytes held in the budget.

An item counts in a stage from the start of its wait for the stage until it is handed on or has its outcome. The benchmark's JSON has them as `stage_most`.

The unit test of the not-imported paths needs the committer to exist, so it was written in step 2.

**The counts on the base code** (measured; for one run the table gives that run's count, for several runs the range):

| Case | Reading | Working | Units ahead | Most held |
|---|---|---|---|---|
| P8 (10 runs) | 13 | 85 | 0 | 3 MB |
| `rawjpeg600` (3 runs) | 13 | 27 to 31 | 0 | 897 to 1017 MB |
| `rawjpeg600`, lazy (3 runs) | 1 | 13 | 1 | 386 to 393 MB |
| camera check (runs of `cam-split-c1`, the same pipeline) | 1 to 2 | 6 to 10 | 1 to 2 | 170 to 279 MB |

### 1. One answer to "is this a download?" (065d4bb5)

**What changed.** `ImportRequest.downloads` is set once, from the job, when the request is made. `paired()` keeps its first member's answer. `needs_prepare()` is removed, and every site that has a request reads `request.downloads`. `ImportList` asks the job itself, because it makes the request's file from the job.

**Measured.** `downloads()` is called in 2 places: `ImportList.vala:122` and `LibraryImportStages.vala:62`. The code lines did not change (+9 −9).

### 2. BatchImport in its parts (3fdf3349)

**What changed.**

- `ImportCommit` (new, 295 lines): `commit()` → `case_of()` → the decision → `failed()`, `exists()`, `revived()` or `import_file()`. It also holds `failure_of()`, `duplicate_of()` and `revive()`.
- `ImportHandOver` (new, 170 lines): `CompletedImportObject`, `add()`, `tick(imported, done)` and `flush()`. The callbacks are passed on each call, so the hand-over keeps no reference to `BatchImport`.
- `BatchImport` (258 lines) keeps the listing, the counts and progress, the signals and `report_failure()`. Its public API is the same.
- The RAW developer: `Photo.set_import_development(RawDevelopment)` uses the worker's `development.developer` as it is. `RawDevelopment` lost `wanted`, `embedded_available`, `used` and `delete_if_unused()`. The rule is in `RawDevelopment.choose()` only (read).

**The not-imported paths and the unit test** (`test/testImportCommit.vala`, stubs in `test/ImportCommitStubs.vala`):

| Path | Goes through | Test case |
|---|---|---|
| a listing that fails | `ImportList.fail()`, then `BatchImport.report_failure()` | `import-list`: `job-fails`, `folder-fails`, `refused` |
| a listing that is cancelled | `ImportList`, then `BatchImport.on_listed()` | `import-list`: `cancelled-before`, `cancelled-while-listing`, `cancelled-before-it-runs` |
| decision `FAILED` | `failed()` | `failed` |
| decision `EXISTS` | `exists()` | `exists`, `exists-offline` |
| a cancel before the row | `stopped()` | `stopped` |
| `import_create` fails | `failed()` | `row-failed` |
| a disk-full or disk-failure stop | `failed()` | `disk-full` |
| a user halt | `failed()` | `user-halt` |
| `REVIVED` | `revived()` | `revived`, `revived-in-place` |

There is also an `import` case for a file that is imported.

The two listing paths are tested where they happen, in `ImportList` (`test/testImportList.vala`, stubs in `test/ImportListStubs.vala`; added after step 4, test files only). The test checks that a job that fails, a folder that cannot be read and a file refused by its name each give a failure and no request. It also checks a cancel: before the listing, every job is reported as `USER_ABORT`; during it, the listing stops after the job it was listing; before the listing's job runs, `ImportList.start()` gives the list once, as cancelled. Nothing is made at the listing, so nothing is undone or handed over. `BatchImport.on_listed()` hands these failures to `file_reported()`, the same function that the committer reports through. That function needs `BatchImport`, so it is not unit-tested; the matrix (`SKIP_EVERY`, `FAIL_EVERY`) and the observers' `cancel` runs cover it. `failed()`, `exists()` and `stopped()` each call `undo()` and then report (read). `import_create` fails only with `DATABASE_ERROR`, which is not an abort result. So the one abort check in `failed()` changes no outcome (read).

**Measured.** Code: +33 lines. `BatchImport` lost 269 lines, and the two new classes have 311. Each new class has its own fields, constructor and callbacks, and the comments that say what it owns. The developer cases (SHOTWELL, `OMP_NUM_THREADS=1`) are SAME. So are the observers' records, apart from timing (see "Checks").

### 3. The readers and the workers as GLib thread pools (a03d64b0)

**What changed.**

- `readers` and `workers` are `ThreadPool<ImportItem>.with_owned_data(…, N or M, exclusive)`. Items are added with `pool.add()`, which takes ownership; in vala-0.56, `push()` does not.
- The dispatcher stays one thread. It numbers the items, waits for the window and runs a camera's download in order.
- The pipeline joins the pools with `ThreadPool.free(readers, false, true)`, then the workers.
- The queues' bound: the dispatcher takes one of 3N read slots before it adds an item to the readers. A reader takes one of 3M work slots before it hands the item on, and keeps its read slot while it waits. Each slot is given back when its item leaves the stage.
- The slots are two `ByteBudget`s, used as counts with `acquire(1, cancellable)`. A cancel during the wait for a slot becomes the item's outcome (`give_up()`), so every item still gets its outcome in its place.
- Removed: `BoundedQueue` (72 lines) and its test, `read_loop`, `work_loop`, the thread arrays and `readers_running`.
- New test: `/import-pipeline/cancel-waiting`. It runs with 1 reader and 1 worker, cancels 50 files while the dispatcher waits for a slot, and checks that the import ends.

**Measured.** Code: −44 lines. `BoundedQueue` accounts for −49. The pipeline gained 6, for giving back the slot on each way out of `read()`.

**The counts against step 0** (measured, runs interleaved under the load gate):

| Case | Step 0 | Step 3 |
|---|---|---|
| P8, 10 runs each | 13 reading, 85 working, 3 MB, every run | the same, every run |
| `rawjpeg600`, 3 runs each | 13 reading, 28 to 36 working, 923 to 1139 MB | 13 reading, 32 to 34 working, 987 to 1118 MB |
| `rawjpeg600` lazy, 3 runs each | 1 reading, 13 to 14 working, 1 unit, 393 to 417 MB | 1 to 2 reading, 13 working, 1 to 2 units, 394 to 417 MB |
| camera, 6 runs of each (the base build has no counters) | `cam-split-c2`: 1 reading, 6 to 10 working, 170 to 279 MB | `cam-split-c3`: 1 reading, 6 to 9 working, 170 to 279 MB |

The ranges overlap and the highs are not higher, except for the lazy case's one run of 2 reading and 2 units. A run of `cam-split-c1` (before the pools) also had 2 reading and 2 units ahead. So this comes from where the count starts, not from the pools (measured; the reason is a guess).

### 4. Comments and design notes (b4f29abe)

The design notes name `ImportCommit` and `ImportHandOver`: section 4 "as built", P7 for the pools and slots, and P10 for the RAW developer and `flush()`. So does the comment at the top of `ImportPipeline.vala`. `comments-only.py` finds no code change in this commit (measured).

### 5. What is left

See "Not done".

## Checks

Every check was run against `split-base`, at `THUMBNAIL_TOLERANCE=8` (measured):

| Check | c0 | c1 | c2 | c3 |
|---|---|---|---|---|
| matrix, developer, formats, videos and invariant cases | 34 SAME, 20 HOLDS | 34 SAME, 20 HOLDS | 34 SAME, 20 HOLDS | 34 SAME, 20 HOLDS |
| crash checks | 5 of 5 exit 0 | 5 of 5 | 5 of 5 | 5 of 5 |
| streamed matrix (`SHOTWELL_LARGE_FILE_MB=1`) | 26 SAME, 5 HOLDS | 26 SAME, 5 HOLDS | 26 SAME, 5 HOLDS | 26 SAME, 5 HOLDS |
| streamed counts (s1-n99, pairs, rawjpeg600) | 126, 173, 1200 streamed | the same | the same | the same |
| camera check (6 alternated runs, 2 self runs) | 0 differences | 0 | 0 | 0 |
| hide check (thumbs, mixed, pairs) | | | SAME | SAME |
| bug runs | disk full: exit 1, 9 imported, 90 failed; large files peak 108 to 121 MB | the same | the same | the same |

**The observers' records.** Two runs at each step, against the base. The only differences are timing:

- In `pairsfail`, the progress totals differ by 1 against 0, in both directions between runs.
- In `cancel` (at c1, and at c0), 87 against 99 imported at 700 ms.

There were 0 rule problems in every run.

**Step 4** had no per-step checks. It changes only comments and docs (proved with `comments-only.py` against step 3), and the owner decided on 2026-12-05 that such a commit gets no checks. Its build and unit tests, own-base, the final P8 and the speed cases were run on `split-c4`.

**Against own-base at the end** (`split-c4`, measured): 15 SAME and 8 DIFFERENT. The cases and their verdicts are the same as at the end of the safe round (`diff` against its record: no difference).

## Speed

**P8 after step 3** (10 runs each, interleaved, each started at a 1-minute load under 5, which ran from 2.65 to 5.26; measured):

| Build | Median files/s | Median main-thread ms per file |
|---|---|---|
| `split-base` | 1772 | 0.496 |
| `split-c0` | 1802 | 0.489 |
| `split-c3` | 1819 | 0.495 |

**P8 at the end** (10 runs each, interleaved, under the gate; the 1-minute load was 4.06 at the start and 3.13 at the end; measured):

| Build | Median files/s | Median main-thread ms per file |
|---|---|---|
| `split-base` | 1779 | 0.497 |
| `split-c4` | 1787 | 0.494 |

**The speed cases** (`split-base` against `split-c4`, the order alternated, each run under the gate, which held the load from 2.75 to 5.80; measured). Two cases were lower after 3 runs, so they were run 8 times:

| Case | Runs | `split-base` files/s | `split-c4` files/s | Main-thread ms per file (base, head) |
|---|---|---|---|---|
| `raw600` | 3 | 133.5 (130 134 139) | 134.6 (135 131 135) | 1.222, 1.243 |
| `rawjpeg600` | 8 | 342.2 (319 371 373 370 329 355 295 285) | 323.0 (422 286 341 295 305 303 351 356) | 0.721, 0.717 |
| `rawjpeg600` lazy | 3 | 216.1 (216 222 206) | 222.0 (278 222 201) | 0.581, 0.571 |
| `real3k` | 8 | 676.2 (576 676 677 661 593 695 680 699) | 649.5 (619 662 625 610 659 655 698 644) | 0.329, 0.338 |
| `real3k` lazy | 3 | 626.2 (609 627 626) | 639.9 (640 660 627) | 0.287, 0.283 |

The medians are the first number. `rawjpeg600` exits with 1 on every run of both builds, because 55 of its 600 files are not imported by design.

After 8 runs, the medians of `rawjpeg600` and `real3k` were 5.6% and 3.9% lower, but the runs overlapped widely (an exact rank test gave p = 0.67 and p = 0.33). So both cases were run to 16 runs per build (measured; the 1-minute load was 2.87 at the start and 5.35 at the end):

| Case | Runs | `split-base` median, mean files/s | `split-c4` median, mean files/s | Rank test | Main-thread ms per file (base, head) |
|---|---|---|---|---|---|
| `rawjpeg600` | 16 | 324.0, 323.6 | 306.6, 318.1 | p = 0.53 | 0.712, 0.711 |
| `real3k` | 16 | 676.0, 660.3 | 660.6, 662.7 | p = 0.69 | 0.328, 0.334 |

The runs of `rawjpeg600` range from 268 to 373 files/s for the base and from 260 to 422 for the head, so its median moves by more than the difference between the builds. The means differ by 1.7% for `rawjpeg600` and are equal for `real3k`. The main thread's time per file is the same, and P8 is not slower. The round is not slower.

## The measures of "What is there now"

| What | Before (`split-base`) | After (b4f29abe) |
|---|---|---|
| `BatchImport.vala` | 669 lines, five jobs | 258 lines: the listing, the counts and the signals. The commit is in `ImportCommit` (295) and the hand-over in `ImportHandOver` (170) |
| Paths by which a file is not imported | 9, undone in three different places | the same 9. The seven after the listing are undone in `undo()`, through `failed()`, `exists()`, `stopped()` and `revived()` |
| Unit tests of the commit | none | 10 cases of `import-commit` for the 7 paths after the listing and an import; 7 cases of `import-list` for the 2 listing paths |
| Places that ask "is this a download?" | 7 calls and `needs_prepare()` | 2 calls. `item.prepare != null` is still the pipeline's form of the same answer |
| Rules for the RAW developer at import | 2 | 1 (`RawDevelopment.choose()`, in the worker) |
| The pipeline's threads | a dispatcher thread, N + M threads of its own, three loops, `readers_running`, `BoundedQueue` (72 lines and a test) | the dispatcher thread and two `GLib.ThreadPool`s, with slots in two `ByteBudget`s |
| Back-pressure | the window, the queues, the budget | the window, the slots (the same 3N and 3M), the budget |

## Lines of product code

These lines are measured with `lines2.py`, over `src/`. They exclude tests, docs, `build-aux`, `BenchCounters.vala`, `BenchmarkImport.vala` and the `#if BENCHMARK` blocks.

| Step | Code | Comment | Blank | All |
|---|---|---|---|---|
| 0 | +0 | +0 | +2 | +2 |
| 1 | +9 −9 = 0 | 0 | −1 | −1 |
| 2 | +344 −311 = **+33** | +8 | −3 | +38 |
| 3 | +100 −144 = **−44** | −2 | −12 | −58 |
| 4 | 0 | 0 | −3 | −3 |
| The round | +452 −463 = **−11** | +6 | −17 | **−22** |

**Why step 2 rose.** The split gives each job a class of its own. The two new classes carry fields, constructors and callback delegates that were shared state in one class before. The undo for the three not-imported paths that left the files in different places is now in one function. That removed lines, but fewer than the class boundaries added.

**Comment density** (`comment-density.py --import`, measured): 0.17 comment lines per code line (607 of 3596). The highest in one file is 0.32, in `ImportIndex.vala`. The limits are 0.18 and 0.35.

## Not done, or not checked

- **The reader gives back its read slot by hand on three ways out.** A future way out that forgets it would leak a slot. One `try`/`catch`/`finally` in `read()` would hold this rule by construction. This is queued in `docs/import-v2-next-round.md`.
- **`item.prepare != null`** in the pipeline is a second form of the download answer. It is the pipeline's own state (a unit with a prepare step), not a question to the job, so it was left as it is.
- **The step 0 unit test** was written in step 2, because it needs the committer.
- Not in this round, as the goal says: the settings read from workers, the main thread's disk I/O, the order of the duplicate checks, the hand-over backlog that has no bound, pairing the camera's files once, the fixed 2 GB budget, and the main thread's time in `real3k`.

## For the owner

- The new classes are named as decided: `ImportCommit` and `ImportHandOver`. No other names are proposed.
- No public API of `BatchImport` changed. No stage counter and no main-thread time rose.
- No files/s fell: `rawjpeg600` and `real3k` were run 16 times each, because they were lower in 3 runs, and they show no difference (see "Speed"). Nothing in this round is waiting on you.
- The next round's candidates are in `docs/import-v2-next-round.md`.
