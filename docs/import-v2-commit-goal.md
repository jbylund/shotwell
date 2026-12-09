# Goal: `BatchImport` is the commit and the reports

For the engineer (or agent) who does the next round of work on the v2 import. Read this first. It says what the work is, what "done" means for each part, the order, and the decisions that are not yours. The background:

- `import-v2-owners-goal.md`, item 8 (stretch, not done): the item that this round does.
- `import-v2-carriers-design.md`, "What is left out": why `CompletedImportObject` was left for this round.
- `import-v2-unit-report.md`: the round before this one, which made the six steps one type each.
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import.

## The goal, in one paragraph

The pipeline is now the six steps, with one type each. What comes after the pipeline is not: `BatchImport.vala` (863 lines) still does seven jobs. It schedules the listing and owns its callbacks and the progress timer. It tunes and builds the pipeline. It holds the library adapter that `decide()` reads. It applies the decisions and commits the rows. It hands the photos to the observers and to the collections. And it makes the reports. Between an outcome and the collections there are three queues and two timers. This round leaves `BatchImport` with two jobs, the commit and the reports, and makes the path from an outcome to the collections one queue with one tick. **What an import gives does not change**: no name, mode, row, thumbnail, report, or signal that an observer sees.

**The measure (the owner's, 2026-12-04):** `BatchImport` does the commit and the reports, and nothing else. There is one queue and one timer between an outcome and the collections. This round is about the structure: the time of a tick, and the main thread's time, are measured and reported, not gated. The owner expects performance to follow from a simple structure, so a change that makes the structure simpler and the numbers worse is reported, with the numbers, to the owner.

**The principle (the owner's, from the owners round):** where two paths do one job, they go through the same code. Here that means the progress is counted in one place, and a photo goes to the observers and to the collections by one route.

## Where it starts

- Branch `joe/import-v2-commit`, worktree `~/scratch/shotwell-commit`, made from `joe/import-v2-unit` at its head (`5fdcc1fc`, accepted by the owner; its product code is that of `5bb356d8`). Keep each commit to one step of the order below.
- Baseline build: `commit-base` from that commit, built with `shotwell-bench:p8`. Run `build.sh --test` and write the result in the report before any change (the unit round ended at 24 of 24).
- Count the measures of "What is there now" on the baseline, and write them in the report. The report gives them again at the end.

## What is there now (read and measured at `5bb356d8`, `unit-end2`)

| What | Measure at the start | How to count it |
|---|---|---|
| Lines of `BatchImport.vala` | 863 | `wc -l` |
| Jobs in `BatchImport` | 7: listing, building the pipeline, library adapter, decision, commit, hand-over, reports | read (the list below) |
| Queues between an outcome and the collections | 3: the pipeline's reorder buffer, `display_imported_queue`, `ready_sources` | read |
| Timers of an import on the main loop | 2 while importing (the pipeline's delivery, the display timer at 125 ms), and 1 while listing (the throbber) | read |
| Places that count the progress | 2 (`apply()` for a duplicate or a failure, `display_imported_timer()` for an import) | read |
| Main thread at P8 | 2.205 s for 3,000 files (0.735 ms per file) | P8, median of 10 runs |
| Its parts at P8 | deciding and committing (`main_process_prepared_file`) 0.394 s; the display timer 0.900 s in 13 ticks; the flush into the collections 0.909 s in 14 calls | P8 counters, medians |
| The longest tick | the flush, 93 ms (median of the largest), against a tick budget of 10 ms | P8 counters |
| Main-loop stalls over 20 ms at P8 | 13, 0.866 s in all, the longest 93 ms | P8 `main_loop_lag`, medians |

Two things in this table are read, not measured, and step 0 measures them:
- The display timer calls `flush_ready_sources()` at its end (`BatchImport.vala`:858). So its 0.900 s probably includes the flush's 0.909 s, and the counters overlap.
- If they do overlap, about 0.9 s of the 2.205 s is in no counter. It could be the pipeline's delivery, `import_ready()`, or the handlers of the `imported` signal.

The jobs, with where they are now:

| Job | In `BatchImport` now | Where it goes (proposed) |
|---|---|---|
| Listing | `schedule()`, `on_work_sniffed_out()`, `on_sniffer_cancelled()`, `on_sniffer_working()`, the static `feeder_workers` | next to `ImportListJob`, in `src/import/ImportList.vala` |
| Building the pipeline | `start_import()`'s items and stages, `tuned()`, `READ_THREADS`, `BUDGET_MB`, `get_work_threads()`, `get_known_hashes()` | one place in `src/import/` that makes a library import's pipeline from the requests |
| Library adapter | the class `Library : ImportLibraryView<ImportRequest>` (about 70 lines) | its own file in `src/import/` |
| Decision | `process_outcome()`, `case_of()`, `apply()`, `failure_of()`, `result_of()`, `duplicate_of()`, `revive()` | stays: this is the commit |
| Commit | `import_ready()`, `not_imported()` | stays |
| Hand-over | `display_imported_timer()`, `flush_ready_sources()`, `CompletedImportObject`, the two lists | one queue and one tick (step 3) |
| Reports | the signals, `report_*()`, `file_failed()`, `file_imported()`, `file_import_complete()`, the manifest | stays |

## The steps

"Done" is a check (a grep, a test, a count or a run), not an argument.

### 0. Account for the main thread (benchmark-only)

The counters must not overlap, and between them they must cover the main thread's time at P8. Add counters where step 0 finds time that no counter has, for example the pipeline's delivery, `import_ready()`, and the `imported` signal's handlers in the benchmark.

Done when:
- At P8 on `commit-base`, the counters are disjoint (read from the code).
- Their sum is within 5% of `main_thread_callbacks_s` (measured, 10 runs).
- The report has the table of where the main thread's time goes.

No product code changes in this step. Everything after it is measured against this table.

### 1. The listing and the building of the pipeline move out

- The listing's scheduling, its callbacks and its throbber go to `src/import/ImportList.vala`. `BatchImport` is given the requests (or the failures and the end of the listing) by one callback.
- The making of the pipeline goes to `src/import/`: the items from the requests, the stages, the index, the journal, and the tuning by environment variables in a benchmark build. `BatchImport` asks for a started pipeline, and is given its outcomes.

Done when:
- `BatchImport` has no `Workers`, no `ImportListJob`, no `tuned()`, and no thread counts or budget (grep).
- The matrix, the invariants, the crash check and the camera check pass (see "Checks").
- P8 shows no difference that the runs can see.

### 2. The library adapter moves out

`Library : ImportLibraryView<ImportRequest>` goes to its own file in `src/import/`, with the index it holds. `decide()` and its test do not change.

Done when: the class is not in `BatchImport.vala` (grep), and the checks pass.

### 3. One queue and one tick from an outcome to the collections

Today, an imported photo goes through four stages:
1. The pipeline's reorder buffer, taken by the delivery's idle source, with a 10 ms budget.
2. `display_imported_queue`, taken by a 125 ms timer that emits `imported` for each photo until its 10 ms budget runs out.
3. `ready_sources`, which is flushed into the collections, in a transaction, when it has 10 or more photos. The flush runs at the end of that same timer tick.
4. The collections.

A flush moves every photo the tick handed over, about 230 at P8, and takes about 93 ms, so the 10 ms budget is not kept.

The step: one queue of the photos to hand over, and one tick that takes from it. Each tick does this:
- emits `imported` for each photo (with `to_follow` as now);
- counts the progress;
- hands the photos to the collections in the same batches as now (when 10 or more are ready, at the end of the tick that made them ready, and at the end of the import), in one transaction.

**The flush stays as it is (the owner's decision, 2026-12-04).** What a flush does is the library's work, not the import's: `import_many()` into the collections, `job.complete()`, and the events, in one transaction on the collections. Its 93 ms are measured in step 0 and reported, and are not changed in this round. The import decides only when the photos are handed over and how many at a time, and that pace stays the same.

`CompletedImportObject` becomes the entry of that one queue, or goes. The carriers design said that whoever changes the queues decides what their entries hold.

Done when:
- There is one queue and one timer between an outcome and the collections (read, grep).
- The progress is counted in one place (grep).
- The `imported` signal gives the same sources, in the same order, with the same `to_follow` rule, and `import_complete` comes after the last photo is in the collections (a test, see "Checks").
- At P8, 10 runs interleaved:
  - the main thread's time is not higher, by a test of the difference;
  - files/s is not lower;
  - the longest tick and the stalls over 20 ms are reported, before and after.
- The photos reach the collections in the same batches as before: the observers' record (see "Checks") has the size of each flush, and two builds give the same sizes.

### 4. What is left in `BatchImport`

Count the jobs and the lines again. If something other than the commit and the reports is still in `BatchImport`, list it, say why, and ask before moving it.

## Checks, for each commit

The same as the unit round, against `commit-base`, at `THUMBNAIL_TOLERANCE=8`:
- the default matrix cases;
- `collide-pairs`, plain and lazy;
- the SHOTWELL developer cases with `OMP_NUM_THREADS=1`;
- `videos`, plain and lazy;
- the 17 invariant cases;
- the crash checks (folders and lazy jobs);
- the camera check (`cam2-import.sh`, 6 runs with the order alternated and 2 self runs) after steps 1 and 3 and at the end.

Against `own-base` at the end: only the differences decided in the owners round.

New for this round: a test of what the observers see. It records the `imported` signals (the source, the `to_follow` value), the `progress` signals, `import_job_failed`, the size of each flush into the collections, and the order of `import_complete` against the last photo in the collections, for a folder import of `s1-n99` and of `s1-n99-pairs` with `SHOTWELL_FAIL_EVERY`. Two builds give the same record, except for the timing of `progress`. This can be a benchmark-only log in `BenchmarkImport.vala`, compared by a script in `build-aux/bench`.

At the end, one import by hand in the real app as well: a folder from the library window, and a camera (or the camera stand-in) from the camera page. The record cannot show what the window looks like while photos arrive.

## Definition of done for the whole round

1. Steps 0 to 4 are done, or stopped at an owner decision and said so.
2. `meson test` passes, with the tests that change.
3. Every check above passes at each commit.
4. Not slower: P8 after steps 1 and 3 and at the end, 10 runs interleaved, medians, with the load reported, and with the step 0 table before and after. Then `real3k`, `raw600`, `rawjpeg600` and the lazy cases, 3 runs each, and 8 for any case that is lower in 3.
5. A report, `docs/import-v2-commit-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code, without tests, docs, `build-aux` and the benchmark-only files;
   - a plain list of what is not done or not checked.

## Order

Steps 0 to 4, in that order. Step 0 comes first, so that the main thread's time is known before anything moves. Steps 1 and 2 only move code, and step 3 is the one that changes behaviour, so it is measured against both steps before it.

## Decisions that are the owner's, not yours

Decided already:
- This round is the structure: tick times and the main thread's time are reported, not gated (2026-12-04).
- The flush into the collections, and the pace of the hand-over, stay as they are: the flush is the library's work (2026-12-04).
- The branch `joe/import-v2-commit` and the baseline `commit-base` (2026-12-04).
- What an import gives does not change (every round so far).
- A main-thread difference at P8 that is within the noise, with the same files/s, is acceptable: report it, and do not chase it (unit round).
- Units that collide are numbered in the order the workers finish (ids round).

Still the owner's:
- **Any change to the public API of `BatchImport`**: its constructor, its signals, `ImportReporter`, or what a signal reports. It has 5 callers: `LibraryMonitor`, `main`, `BenchmarkImport`, the camera's `ImportPage` and `LibraryWindow`.
- **Any change to what an observer sees**: the sources of `imported`, their order, `to_follow`, or when `import_complete` comes.
- **The pace of the hand-over**: any change to how many photos go into the collections in one transaction, or how often. It is not in this round.
- **A rise of the main thread's time at P8, or a lower files/s**, that the runs show to be real.
- **A type that is not in the unit round's end table**, or a change to `BatchImportResult` or `PhotoThumbnails`.
- **Anything outward** except a normal push of `joe/import-v2-commit` to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- Thumbnails by one path (owners goal, item 7).
- The questions that the owners round left open: the B3 `DISK_FAILURE` abort, the report name of a download, and the camera page's pairing of a selected subset.
- The pair's date when the RAW file has no readable EXIF date.
- `BatchImportResult` and the manifest's shape.
- The cost of the flush into the collections (`import_many()`, the events): the library's, for a later round.

## How to work

As in the unit round (`import-v2-unit-goal.md`, "How to work"), with what that round learned:
- **Matrix runs:** each run of the matrix needs its own `TMPDIR`, because the results are named by the time and the build. The summary line of a case shows the last line of `equiv.py`: for a DIFFERENT case, read the lines below it.
- **Memory:** check P8's `peak_rss_mb`, not only the time. The load moves the time, but not the memory.
- **Shell quoting:** the matrix script must parse with `/bin/bash` (3.2), not only with Homebrew's bash. An apostrophe in a comment inside a heredoc inside `$(...)` breaks it.
- **Claims:** a claim is measured, read from the code, or a guess, and says which.
