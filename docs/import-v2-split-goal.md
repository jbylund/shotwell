# Goal: BatchImport in its parts, one answer to "is this a download?", and the pipeline's threads as GLib pools

For the engineer (or agent) who does the next round of work on the v2 import. This is the whole goal: run it with `/goal docs/import-v2-split-goal.md`, with no other prompt. Read this first. It says what the work is, what "done" means for each step, the order, and the decisions that are not yours. The background:

- `import-v2-safe-report.md`: the round before this one, its checks, and what it left.
- `import-pipeline-design.md`: the design notes, with their "As built" notes.
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import, and what bounds its memory.

## The goal, in one paragraph

The safe round left the import correct and safe for large files, and its code grew by 244 lines (the streaming lane). This round is about structure: each job in one place, no rule written twice, and no code that GLib already has. Fewer lines should follow from that; they are not the aim. `BatchImport` (669 lines) still does five jobs in one class, with nine paths by which a file ends up not imported, and has no unit test. The question "is this a download?" is asked of the job in 7 places. The pipeline runs its own threads, loops and bounded queues where GLib has thread pools. This round splits `BatchImport` into the parts it already has, asks the job once, and runs the readers and workers as two `GLib.ThreadPool`s with the same back-pressure as now. **What an import gives does not change**: no name, mode, row, thumbnail, report, signal or progress that an observer sees.

**The principle (the owner's):** where two paths do one job, they go through the same code; and code that a library already has is not written again.

## Where it starts

- Branch `joe/import-v2-split`, worktree `~/scratch/shotwell-split`, made from `joe/import-v2-safe` at its head. Its first commit is this goal. Keep each later commit to one step of the order below.
- Baseline build: `split-base` from the goal's commit, built with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`. Run `build.sh --test` and write the result in the report before any change. The camera and hide-check builds of the base are `cam-split-base` and `camh-split-base`.
- Count the measures of "What is there now" on the baseline, and write them in the report. The report gives them again at the end.

## What is there now (read at the safe round's head, 2026-12-05)

| What | Now | How to count it |
|---|---|---|
| `BatchImport.vala` | 669 lines, five jobs: listing and start (`schedule`, `on_listed`, `start_import`), the counts and progress (`report_progress`, `file_done`, `report_completed`), the commit (`process_outcome`, `case_of`, `apply`, `revive`, `import_ready`, `add_developments`, `failure_of`, `duplicate_of`), the hand-over to the library (`hand_over_timer`, `flush_handed_over`, `CompletedImportObject`), and the reports and signals (`report_failure`, `report_failures`, `report_outcome_failure`) | lines, and the methods of each job |
| Paths by which a file is not imported | 9: a listing failure, a cancelled listing, a decision `FAILED`, `EXISTS`, a cancel in `import_ready`, a failed `import_create`, a disk-full or disk-failure stop, a user halt, and `REVIVED` (imported as a revival, not handed over). They meet in `file_failed()` but undo the files they made in three different places (`apply()`, `not_imported()`, `written.made.undo()`) | read |
| Unit tests of the commit | none: `BatchImport` cannot be built in a test | `meson test` |
| Places that ask the job "is this a download?" | 7 calls of `BatchImportJob.downloads()` and the wrapper `ImportRequest.needs_prepare()`: `ImportList.vala:122`, `LibraryImportStages.vala:86, 154, 384, 488` (one local that gates four decisions), `BatchImport.vala:260, 271`. The pipeline's `item.prepare != null` is a second form of the same answer | `grep -n "downloads()"` |
| Rules for the RAW developer of an imported photo | 2: the worker's (`RawDevelopment.make()`, `LibraryImportStages.vala:574`) and the main thread's again "by the same rule" (`add_developments`, `BatchImport.vala:458-495`); if they differ, `set_raw_developer()` develops on the main thread and the thumbnails are made again | read |
| The pipeline's threads | a dispatcher thread, N reader threads and M worker threads that the pipeline starts and joins itself (`ImportPipeline.vala:158-181, 249-262`), their loops (`dispatch_loop`, `read_loop`, `work_loop`), a `readers_running` count to close the work queue, and `BoundedQueue` (72 lines, and its test) | lines |
| Back-pressure | three bounds: the window (the dispatcher waits while an item is `4(N+M)+16` ahead of the next outcome), the queues (at most 2N items wait for a reader and 2M for a worker, so at most 3N are in the read stage and 3M in the work stage), and the byte budget (2 GB). A camera downloads in the dispatcher, so it is at most about 3N units ahead of the readers | read; the counters of step 0 |

## The steps

### 0. Measures and tests, before any change

- Benchmark counters: the most items at once in the read stage (taken by the dispatcher and not yet given to a worker), in the work stage, and the most bytes held in the budget. With the camera's lazy jobs, the most units downloaded and not yet read. These are what step 3 must not raise.
- A unit test that builds what step 2 will call the committer (or, if it cannot be built before the split, the decision rows that drive it) for each of the 9 paths: what is reported, what is undone, what is handed over. If the test needs the split to exist, write it in step 2 and say so in the report.

Done when: the counters are in the benchmark's result and the report gives them on the baseline for P8, `rawjpeg600` (plain and lazy) and the camera check.

### 1. One answer to "is this a download?"

`ImportRequest` holds the answer, set once when it is made from its job, and every site that has a request reads it there. `ImportList` reads the job itself, as it makes the file of the request from it. `BatchImport.case_of()` reads the request (`copied = request.copies_file() || request.downloads`). `ImportRequest.paired()` keeps the answer of its first member (nothing makes a unit of a download and a file).

Done when: `downloads()` is called in 2 places (`ImportList`, and where an `ImportRequest` is made); the checks pass.

### 2. BatchImport in its parts

The split the review proposed, the owner's choice of names aside:
- **The committer** (`ImportCommit`): from an outcome to a row: `case_of`, `apply`, `revive`, `import_ready`, `add_developments`, `failure_of`, `duplicate_of`. It undoes what a file made in one place, for every path that does not import it.
- **The hand-over** (`ImportHandOver`): the list of imported photos, its timer and its flush (`hand_over_timer`, `flush_handed_over`, `CompletedImportObject`).
- **`BatchImport`** keeps the listing, the counts and progress, and the signals. Its public API does not change: its constructor, signals and methods, `ImportReporter`, `BatchImportJob`.

The paths by which a file is not imported go through one function each for "failed", "exists" and "stopped", and that function undoes the made files and reports the file. The unit test of step 0 drives the committer through each path with stubs of the library.

**The RAW developer is chosen once.** The worker chooses it (`RawDevelopment.make()`), and the committer takes that choice as final; `add_developments` no longer chooses it again by the same rule. A photo is then never developed on the main thread at import.

Done when: the test passes for the 9 paths; `BatchImport.vala` holds only the listing, counts and signals; the RAW developer's rule is in one place (read); the checks pass, the SHOTWELL developer cases among them; the observers' record is the base's apart from timing.

### 3. The readers and workers as GLib thread pools

The readers and the workers are two `GLib.ThreadPool<ImportItem>`s of N and M exclusive threads; a read task pushes its item to the work pool. The dispatcher stays one thread: it numbers the items in order, waits for the window, and runs a camera's download in order. The pipeline joins with `ThreadPool.free(pool, false, true)`, the read pool first.

A pool's queue has no bound, so the queues' bound is kept by counting: the dispatcher takes one of 3N read slots before it pushes to the read pool, a read task takes one of 3M work slots before it pushes to the work pool (and holds its item while it waits, as a reader now waits on a full work queue), and each task gives its slot back when its item leaves its stage. `ByteBudget` used as a count (an `acquire(1, cancellable)` per item) is such a counter already, and wakes on a cancel; use it, or say in the report why not. A cancel still gives every item an outcome in its place, and nothing stays held.

This removes `BoundedQueue` and its test, the three loops' thread code, the thread arrays and `readers_running`.

Done when: the counters of step 0 are not higher than the base's (the most items in each stage, the most bytes held, the camera's units ahead), in P8, `rawjpeg600` (plain and lazy) and the camera check; P8 is not slower; the camera check and the crash checks pass; the pipeline's unit tests pass, with a test that a cancel while the dispatcher waits for a read slot ends.

### 4. Comments and design notes

The new and moved code keeps the import at most 0.18 comment lines per code line, and 0.35 in a file (`build-aux/bench/comment-density.py --import`). The design notes (P-numbers that describe the threads, the commit and the hand-over) and the comment at the top of `ImportPipeline.vala` say what the code does.

### 5. What is left

Count the measures of "What is there now" again. List what the review found that is still not done, and why.

## Checks, for each commit

As in the safe round (`import-v2-safe-goal.md`, "Checks, for each commit"), against `split-base`, at `THUMBNAIL_TOLERANCE=8`: the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, `formats-bad`, `formats-good` and `large-video` (plain and lazy), `videos` (plain and lazy), the 20 invariant cases, the crash checks, the observers' record, the camera check (6 runs with the order alternated and 2 self runs) after steps 1, 2 and 3, the hide check (thumbs, mixed and pairs cards) after steps 2 and 3, and the streamed checks (`SHOTWELL_LARGE_FILE_MB=1`: the matrix cases that import photos, and what each bench set imports). Every check runs at every commit of a step, including a commit that was fixed and put again; the report says which build each row is of.

Against `own-base` at the end: the same 15 SAME and 8 DIFFERENT as at the end of the safe round.

## Definition of done for the whole round

1. Steps 0 to 5 are done, or stopped at an owner decision and said so.
2. `meson test` passes, with the new tests.
3. Every check above passes at each commit, or its differences are the ones decided.
4. Not slower: P8 after step 3 and at the end, 10 runs interleaved, medians, each run started under a load gate (the 1-minute load under 5), with the load reported. Then `real3k`, `raw600`, `rawjpeg600` and the lazy cases, 3 runs each, and 8 for any case that is lower in 3.
5. The structure is the measure (the owner's, 2026-12-05): each job of `BatchImport` in one place, one answer to "is this a download?", one rule for the RAW developer, and no thread code that GLib has. The report gives the lines of product code (code, comment and blank lines, without tests, docs, `build-aux` and the benchmark-only code) against `split-base`, and says why if the code lines rose.
6. A report, `docs/import-v2-split-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code and the comment density;
   - a plain list of what is not done or not checked.

## Order

Steps 0 to 5, in that order. The download answer comes first because the committer and the stages both read it, and it is the smallest. The split comes before the pools so that the pipeline change is checked on the split code, and a speed difference can be told from it.

## Decisions that are the owner's, not yours

Decided already (the earlier rounds):
- No index of the library outlives an import; the camera page asks once a refresh, at most 5 a second.
- The two pacers of the main thread, the page's refresh limit, and the camera page's preview loader stay as they are.
- The duplicate rule is the hash alone. A later copy of a file that failed is a "File error".
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable.
- Files above 512 MB are streamed; every write of the import fails with the `FileError` of its errno.

Decided for this round (2026-12-05):
- The RAW developer is chosen once, in the worker, and the committer takes it (step 2).
- The new classes are `ImportCommit` (from an outcome to a row) and `ImportHandOver` (the list, the timer and the flush to the library).
- `BatchImportJob.download_to()`, added in the safe round, stays.
- Fewer lines are not the aim; they should follow from the structure.

Still the owner's during the round:
- **Any change to what the import gives.**
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob`, or what a signal reports.
- **Other names for the new classes**, if the report proposes them.
- **A rise in the counters of step 0, a rise of the main thread's time at P8, or a lower files/s**, that the runs show to be real.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- The settings read from workers; the main thread's disk I/O (`has_master_file()`, `ImportManifest.add_result()`); the photo and video duplicate checks in another order; the hand-over backlog that has no bound; pairing the camera's files once; the fixed 2 GB budget.
- The main thread's time per file in `real3k`.

## How to work

As in the safe round (`import-v2-safe-goal.md`, "How to work"), and:
- Run the matrix with every file streamed (`SHOTWELL_LARGE_FILE_MB=1`) as well as at the default size: in the safe round it found a bug the default could not see.
- When P8 is slower, find the step by building each commit, then the item by building the step with one item put back; the safe round's report shows how.
- Subagents run on Sonnet (`model: "sonnet"`).
