# Report: `BatchImport` is the commit and the reports

The goal is `import-v2-commit-goal.md`. The branch is `joe/import-v2-commit`, from `joe/import-v2-unit` at `5fdcc1fc`. Every claim says whether it was measured, read from the code, or is a guess.

## Where it started

- The baseline build `commit-base` (`5fdcc1fc`, image `shotwell-bench:p8`) passed `build.sh --test` with 24 of 24 (measured), before any change.
- `BatchImport.vala` has 863 lines at `5fdcc1fc` (measured). The other measures of "What is there now" are in "The measures, before and after".

## Step 0: where the main thread's time goes (`9b11ce65`, benchmark-only)

**What changed** (benchmark-only: `BenchCounters.vala`, `BenchmarkImport.vala`, `build-aux/bench`, and one-line hooks in `#if BENCHMARK`):
- **Self times.** A main-thread probe that runs inside another one is no longer counted in the other's time. Each `main_*` probe has `self_s` next to `total_s`, and `main_thread_callbacks_s` is the sum of the self times. Before, it was the sum of the totals. The display timer's probe contains the flush's, so the flush was counted twice (read from the code, and measured: at `commit-base` the sum is 2.94 s, of which 1.28 s is the flush, counted twice).
- **A measure apart from the probes.** `main_loop_busy_s` is the main loop's time outside `poll()`, from the start of the import to `import_complete`. It comes from a timed poll function on the default main context. With it come the main thread's CPU time, the time outside the probes, the number of iterations, and the iterations that run no probe (with the longest, and when it ended).
- **New probes:**
  - the pipeline's delivery tick;
  - the end of the listing;
  - the emission of `imported`, with its handlers;
  - the four parts of a flush (`import_many()`, the jobs' `complete()`, `Event.generate_many_events()`, the thaw and the commit);
  - the library window's frames (`before-paint` to `after-paint`);
  - the file monitors' events and their pending updates.

**Where the main thread's time goes at P8** (`commit-0`, 10 runs, medians; load average 8 to 18 on 18 cores; measured). The main loop is busy 2.59 s of the import's 2.66 s, and the main thread's CPU time is 1.97 s:

| Probe | Calls | Total (s) | Self (s) | Self, of the busy time | Longest (ms) |
|---|---|---|---|---|---|
| `main_flush_events` (in the flush: `Event.generate_many_events()`) | 15 | 0.941 | 0.941 | 36% | 130 |
| `main_process_prepared_file` (deciding and committing) | 3000 | 0.443 | 0.443 | 17% | 12 |
| `main_pipeline_delivery` (the delivery tick, less the outcomes) | 89.5 | 0.661 | 0.212 | 8% | 20 |
| `main_flush_import_many` (in the flush: `import_many()`) | 15 | 0.209 | 0.209 | 8% | 34 |
| `main_gtk_frame` (the window's frames) | 54 | 0.182 | 0.182 | 7% | 12 |
| `main_flush_commit` (in the flush: thaw and commit) | 15 | 0.108 | 0.108 | 4% | 18 |
| `main_monitor_file_event` | 6348 | 0.082 | 0.082 | 3% | 5 |
| `main_imported_signal` (`imported`, with its handlers) | 3000 | 0.070 | 0.070 | 3% | 12 |
| `main_flush_ready_sources` (the flush, less its parts) | 15 | 1.281 | 0.026 | 1% | 165 |
| `main_display_imported_timer` (the tick, less the above) | 18 | 1.292 | 0.019 | 1% | 171 |
| `main_listed`, `main_flush_complete_jobs`, `main_monitor_updates` | 1, 15, 6 | 0.009 | 0.009 | 0% | 9 |
| **All probes** (`main_thread_callbacks_s`) | | | **2.278** | **88%** | |
| Outside the probes | 2150 iterations | | 0.330 | 13% | |

Notes on the table:
- The two halves do not add up exactly: each is a median over the runs, taken on its own.
- **The flush is 1.28 s of the 2.59 s.** Most of it is `Event.generate_many_events()`, 0.94 s. `import_many()` is 0.21 s. This is the library's work, which the round leaves as it is.
- The delivery tick has 0.21 s of its own, besides `process_outcome()`. One guess, not measured: part of it is freeing each item after its outcome.

**Done when** (the goal's three checks):
- **The counters are disjoint** (read from the code): yes, by the self times.
- **Their sum is within 5% of the main thread's time** (measured): **not met**.
  - The goal said "of `main_thread_callbacks_s`". That field was itself the sum of the probes, so the check would have held whatever the probes covered. I measured against `main_loop_busy_s` instead.
  - The probes cover 85% to 90% of it (median 88%, 10 runs).
  - The 0.33 s outside them is in no one place. 0.15 s is in the iterations that run a probe: the main loop's own work and the sources dispatched next to a probe. 0.18 s is in 1,866 iterations that run no probe, about 0.1 ms each.
  - Only 2 iterations a run take more than 5 ms, 0.057 s together. The longest (30 to 51 ms) ends in the first 0.3 s of the import in 9 of 10 runs, before or at the first hand-over. It is not identified.
- **The table is in the report:** above.

**Check:** the step changes no product behaviour (read: every hook is in `#if BENCHMARK`). P8 files/s: `commit-base` 1177, `commit-0` 1129, −4%, not a difference the runs show (Mann-Whitney p = 0.33, permutation p = 0.51; measured). The build passes 24 of 24 (measured).

**The observers' record** (new, `SHOTWELL_BENCHMARK_OBSERVERS=FILE`, compared by `build-aux/bench/observers.py`).
- **What it records:** the import's signals, each addition to the collections with its sources, the benchmark's cancel, and `import_complete`. Each line has the main-loop iteration it came in.
- **What the script compares exactly:** the sources of `imported` in order, the failures with their files in order, the fatal errors, the end, and the total of the progress.
- **What it checks by rules:** what depends on the workers' speed, that is the bursts, `to_follow`, and the size and moment of each flush. A flush has the sources reported since the one before it. It comes at the end of the tick of its last `imported`, with 10 or more, or fewer once the import is cancelled, or else at the end of the import. Every source reported is in its collection at `import_complete`, and nothing comes after it.
- **The cases:** `s1-n99`, `s1-n99` with `SHOTWELL_FAIL_EVERY=7`, `s1-n99-pairs` with `SHOTWELL_FAIL_EVERY=7`, and `s1-n99` cancelled after 700 ms.
- **The cancel case depends on timing.** In it, what was imported and the names of the cancelled files (by source, or by library path once copied) differ between runs of one build, so only its rules are compared (measured).
- **A fix after the first runs** (`a9ed1b01`). The first version of the rule did not allow a flush at the end that comes after the last tick, or a small flush after a cancel. Both are in the records of `commit-0`, whose product code is `commit-base`'s, so the rule was wrong, not the build. The record now has the cancel, and the rule allows both.

## The checks of each step

Against `commit-base`, at `THUMBNAIL_TOLERANCE=8` (measured):
- the matrix's 23 default cases (the unit report says 22; the list in `equiv-matrix.sh` has 23);
- `collide-pairs`, plain and lazy;
- `raw600`, `rawjpeg600` and `s1-n99-pairs` with `RAW_DEVELOPER=SHOTWELL,OMP_NUM_THREADS=1`;
- `videos`, plain and lazy;
- the 17 invariant cases;
- the 5 crash checks.

The observers' record is compared with `commit-0`, two runs of each case (see step 0). The camera check (`cam2-import.sh`) is 6 runs against `cam-commit-base` with the order alternated, and 2 runs of the build against itself.

| Check | Step 1 (`commit-1`) | Step 2 (`commit-2`) | Step 3 (`commit-3`) |
|---|---|---|---|
| Matrix, 23 default cases | 23 SAME | 23 SAME | 23 SAME |
| `collide-pairs` (plain, lazy), the 3 SHOTWELL developer cases, `videos` (plain, lazy) | 7 SAME | 7 SAME | 7 SAME |
| Invariants, 17 cases | 17 hold | 17 hold | 17 hold |
| Crash checks, 5 | 5 exit 0 | 5 exit 0 | 5 exit 0 |
| Camera, 6 against `cam-commit-base` and 2 against itself | 8 of 8 with 0 differences | not run (not asked for) | 8 of 8 with 0 differences |
| Observers' record against `commit-0`, 3 cases × 2 runs | not run; `commit-2` has step 1 | 6 SAME, the rules hold in every record | 6 SAME, the rules hold in every record |
| Observers' record, cancelled after 700 ms, 2 runs | not run | the rules hold; what was imported differs, by timing | the rules hold; what was imported differs, by timing |

The cancelled case is not compared, only checked by its rules: in it, how many files were imported before the cancel depends on the workers' speed. For example, two runs of `commit-3` imported 30 and 8 photos, against 8 for `commit-0`. The flush sizes of the other cases differ between runs in the same way (for example 2 flushes against 4 for `n99`), and every flush follows the rule.

## Step 1: the listing and the making of the pipeline move out (`a47e8c11`)

**What changed** (read):
- **The listing.** `ImportList.start()` starts it. The worker of the listings (one at a time for all imports), the job and the timer that reports "preparing" while it lists are in `ImportList.vala`. BatchImport gives one callback, `on_listed(list, cancelled)`, for the end and for the cancel of the listing. Its two callbacks before did the same thing, except that the end went on to import the requests.
- **The pipeline.** `LibraryImportStages.start_pipeline()` makes the pipeline of a library import from the requests: the items (a download is a lazy item), the stages, the thread counts and the budget, with their tuning in a benchmark build. The stages' constructor is private now.
- **What stays in BatchImport:** the journal, the index (until step 2) and the delivery of the outcomes, which set its priority and its tick.
- **New in the code:** one function type, `ImportListedFunc`, the callback of the listing. It is not a type of one file (the unit round's end table), but a function's signature, as `ImportOutcomeFunc` is. No class is added.

**Done when** (measured):
- BatchImport has no `Workers`, no `ImportListJob`, no `tuned()`, and no thread counts or budget (grep: no line).
- The checks pass (the table above).
- P8: see "Speed".

## Step 2: the library's view moves to its own file (`f4da10af`)

**What changed** (read):
- BatchImport's nested class `Library`, which `decide()` asks about the library, is now `LibraryImportView`, in `src/import/LibraryImportView.vala`.
- It makes the index of the import when it is made: from the contents the library has (`get_known_hashes()`, which moves with it), or an empty one in a build without the detection of duplicates. BatchImport makes it when the import starts, where it made the index before.
- The name follows `LibraryImportStages` (the library's `ImportStages`). It is close to its interface's, `ImportLibraryView`, which is a reason to choose another name if the owner wants one.
- `decide()` and its test do not change.

**Done when** (measured): the class is not in `BatchImport.vala` (grep), and the checks pass.

## Step 3: one list and one tick from an outcome to the collections (`a814ce9e`)

**What changed** (read):
- **One list.** `display_imported_queue` (photos committed, not yet given to the observers) and `ready_sources` (given, not yet in the collections) are now one list, `handover`, in the order of the files. A count, `handed_over`, says how many at its head the observers have been given.
- **The tick.** `hand_over_timer()` is the display timer, still at 125 ms. Each tick does three things:
  - it gives the observers the next photos, for its 10 ms budget, with `to_follow` as before;
  - it counts each of them as done;
  - at its end, it hands the ones given over to the collections when there are 10 or more, or when the import is cancelled.
- **The flush.** `flush_handed_over()` takes them from the head of the list. Its work on the collections, in one transaction, is unchanged, and the end of the import still calls it. So the sources, their order, `to_follow` and the batches are as before.
- **The progress is counted in one function, `file_done()`:** a file's bytes and its count, the last one completing the import.
  - An imported file is counted in the tick, one brought back in `apply()`, and one that is not imported in `file_failed()`.
  - `report_failure()` reports, and no longer counts the bytes.
  - The files that the listing cannot import now count as files of the import, so they go through `file_failed()` like the others. Before, they added their bytes but were not counted, and the listing completed an import that had nothing else to do by a call of its own.
- **`CompletedImportObject`, the list's entry,** loses `batch_result`, which nothing read.

**Done when:**
- **One queue and one timer between an outcome and the collections** (read). After the pipeline gives an outcome, it goes through one list (`handover`) and one timer (the tick). The pipeline's reorder buffer and its delivery idle come before the outcome. Counted as the goal's table counted, that is 3 queues → 2 (the reorder buffer and `handover`). The timers stay 2 while importing (the delivery and the tick), and the tick was already the only timer after the outcome.
- **The progress is counted in one place** (grep): `report_progress()` is called with a size only in `file_done()`. Its other two calls pass 0, which reports "preparing" and counts nothing.
- **What the observers see is the same** (measured, the observers' record, see the table): the `imported` sources in order, the failures in order, the end, and in every record the rules of `to_follow`, of the batches and of `import_complete`.
- **P8:** see "Speed".
- **The same batches** (measured, by rule). The record cannot show the same sizes in two builds, because the sizes depend on the workers' speed. `commit-0` against itself gives different sizes too, for example 2 flushes against 4 for one case. What the record shows is that every batch follows the rule of `commit-base`: 10 or more at the end of a tick, any number once cancelled, the rest at the end.

## Step 4: what is left in `BatchImport`

Read at `a814ce9e`, 733 lines (863 at the start). The jobs, counted as in the goal's table: 7 → 4 (the decision, the commit, the hand-over and the reports), and the start of an import, which is short:

| Part | Where | Job |
|---|---|---|
| The public API | the constructor, `schedule()`, `user_halt()`, `get_name()`, the two `set_*()`, the signals, `ImportReporter` | the reports |
| The reports | `report_failure()`, `report_failures()`, `report_progress()`, `failed_size()`, `file_failed()`, `file_done()`, `report_completed()` | the reports |
| The start | `on_listed()`, `start_import()`: the journal, the library's view, the pipeline, and the delivery's priority and tick | between the two (see below) |
| The decision | `process_outcome()`, `case_of()`, `apply()`, `failure_of()`, `result_of()`, `duplicate_of()`, `revive()`, `reported_file()` | the commit |
| The commit | `import_ready()`, `not_imported()` | the commit |
| The hand-over | `CompletedImportObject`, `handover`, `hand_over_timer()`, `flush_handed_over()` | the commit (into the collections) and the reports (`imported`) |

What is not plainly the commit or the reports is **the start**, which is short:
- `on_listed()` reports the listing's failures and decides whether there is anything to import.
- `start_import()` makes the journal, the view and the pipeline (by `start_pipeline()`), wires the user's cancel to the pipeline's, and gives the delivery its priority (low, so that the window is drawn between ticks) and its tick budget.

It stays in BatchImport because the commit owns all of these:
- the journal is removed when the commit has registered the files (`report_completed()`);
- a fatal failure in `apply()` cancels the pipeline;
- the delivery's tick shares its budget with the hand-over's (`MAIN_LOOP_TICK_BUDGET_MSEC`).

Moving it would need a type that holds the import in flight. The owner decided (2026-12-04) that it stays in BatchImport.

## Speed

### P8, after steps 1 and 3

P8 (3,000 files into a library of 100,000), 10 runs of each build, interleaved, each run under the bench lock. Each step is measured against `commit-0`, which has the same probes as the steps and `commit-base`'s product code (measured). The tests are a Mann-Whitney U test and a permutation test of the difference of the medians, both two-sided.

**Load.** The first runs were made while other work loaded the machine (load average 12 to 27 on 18 cores). They were made again with a gate: a run starts only when the 1-minute load average is under 5. The numbers below are from the gated runs (load 3.4 to 5.0 at the start of each run). The loaded runs give the same answers (no difference the runs can see), with P8 about 20% slower for both builds.

| | `commit-0` | Step 1 (`commit-1`) | `commit-0` | Step 3 (`commit-3`) |
|---|---|---|---|---|
| Main thread, ms per file (median) | 0.589 | 0.605 (+2.7%, U p = 0.23, perm. p = 0.35) | 0.557 | 0.566 (+1.6%, U p = 0.36, perm. p = 0.58) |
| Files/s (median) | 1,519 | 1,424 (−6.2%, U p = 0.08, perm. p = 0.15) | 1,595 | 1,534 (−3.8%, U p = 0.45, perm. p = 0.38) |

Step 1's files/s was close to the test's threshold in these 10 pairs (p = 0.08), so 10 more pairs were run (gate under 8, load 5.2 to 7.8). Over the 20 pairs: the main thread 0.549 against 0.547 ms per file (−0.3%, U p = 0.85, perm. p = 0.92), and files/s 1,612 against 1,611 (−0.04%, U p = 0.73, perm. p = 1.00). Step 1 shows no difference.

Step 3's main thread, medians of the 10 gated runs (self times, in seconds):

| | `commit-0` | `commit-3` |
|---|---|---|
| Deciding and committing (`main_process_prepared_file`) | 0.390 | 0.396 |
| The pipeline's delivery | 0.218 | 0.208 |
| The tick (`main_display_imported_timer`, its own work) | 0.019 | 0.020 |
| The `imported` signal | 0.044 | 0.040 |
| The flush: `import_many` | 0.145 | 0.170 |
| The flush: the events | 0.623 | 0.621 |
| The flush: the commit of the transaction | 0.073 | 0.076 |
| GTK frames | 0.125 | 0.128 |
| The directory monitor | 0.026 | 0.033 |
| All the probes | 1.671 | 1.698 |
| The main loop's busy time | 1.785 | 1.886 |
| The main thread's CPU time | 1.430 | 1.465 |
| Probes / busy | 0.926 | 0.914 |

The longest tick and the stalls, before and after (medians of the 10 gated runs; p is the permutation test of the medians):

| | `commit-0` | `commit-3` | p |
|---|---|---|---|
| The longest tick (`main_display_imported_timer`, max) | 98 ms | 123 ms | 0.18 |
| The longest flush (its events) | 72 ms | 82 ms | 0.39 |
| Stalls over 20 ms | 13 | 13 | 1.00 |
| Their time | 0.851 s | 0.861 s | |
| The longest stall | 95 ms | 122 ms | 0.21 |
| Peak RSS | 926 MB | 941 MB | |

**The longest tick leans longer, by about 25 ms, and the runs cannot tell.** The longest tick is a flush: the tick hands the photos over at its end, as the display timer did. Its maximum spreads widely between runs of one build: 89 to 192 ms for `commit-0`, and 88 to 295 ms for `commit-3`. The loaded runs lean the same way (172 against 192 ms, p = 0.56). The number of stalls and their time are the same. The flush itself is unchanged (step 3), and the batches follow the same rule. So a longer longest tick would come from a larger largest batch, which depends on the timing. These are reported, not gated (the owner's decision).

The number of the directory monitor's events varies widely between runs of one build (from 581 to 12,840 for `commit-0`), with the timing of the writes.

### The other speed cases, after step 3

3 runs of each case and build, `commit-0` against `commit-3`, the order alternated, each run under the bench lock and the load gate (under 5). raw600 and rawjpeg600 exit 1 in every run of both builds, because the 55 CR3 files of the set do not import in this image (545 of 600, as in the matrix).

| Case | `commit-0` files/s | `commit-3` files/s | |
|---|---|---|---|
| raw600 | 126.1 (87 128 126) | 121.5 (116 122 121) | lower: 8 runs |
| rawjpeg600 | 141.0 (141 219 123) | 204.9 (132 222 205) | |
| rawjpeg600, lazy | 92.2 (92 127 82) | 87.3 (73 87 105) | lower: 8 runs |
| real3k | 577.7 (365 578 603) | 449.2 (388 560 449) | lower: 8 runs |
| real3k, lazy | 518.2 (518 552 335) | 517.1 (475 517 518) | lower by 0.2% |

real3k lazy's 0.2% is within one run's spread, so it was not run again (the owner's choice, to save time while the machine was loaded).

The 8 runs of the three lower cases (medians; each pair is a run of `commit-3` against the `commit-0` run next to it; p is a paired sign-flip test of the log ratios). raw600, rawjpeg600 lazy and real3k's first 3 runs started under a load of 5. real3k's runs 4 to 8 started under a load of 8 (6.6 to 8.0), because the machine's load did not fall under 5 for 3.5 hours.

| Case | `commit-0` | `commit-3` | Change of each pair | Lower / higher | p |
|---|---|---|---|---|---|
| raw600 | 84.7 | 92.2 | +27% +4% +60% +9% +55% −55% −3% +15% | 2 / 6 | 0.63 |
| rawjpeg600, lazy | 177.0 | 188.3 | −45% −55% +19% +8% +11% −5% −9% +23% | 4 / 4 | 0.45 |
| real3k | 538.7 | 527.3 | +5% +5% −2% −28% −16% +2% +5% +6% | 3 / 5 | 0.52 |

None of the three is lower in 8 runs, and none is a difference that the runs can see. The two slow pairs of rawjpeg600 lazy are two runs of `commit-3` in a row (87 files/s each), while a build started on the machine: the load was 4.9 when the second started and 9.0 when it ended. The runs made under a load of 12 to 27 earlier gave the same answer, with more noise.

Step 3 changes only the main thread's hand-over, and in these cases the main thread is busy for a part of each file's time only: 0.5 to 2.6 ms per file, against 1.9 ms (real3k) to 12 ms (raw600) per file of wall time.

## The measures, before and after

The goal's table, from `5fdcc1fc` (`commit-base`) to `a814ce9e` (`commit-3`):

| What | Before | After | How it is counted |
|---|---|---|---|
| Lines of `BatchImport.vala` | 863 | 733 | `wc -l` |
| Jobs in `BatchImport` | 7 | 4 (the decision, the commit, the hand-over, the reports) and the short start | read (step 4) |
| Queues between an outcome and the collections | 3 | 2 (the pipeline's reorder buffer, `handover`); 1 after the outcome | read |
| Timers of an import on the main loop | 2 while importing, 1 while listing | the same | read |
| Places that count the progress | 2 | 1 (`file_done()`) | grep |
| Main thread at P8, ms per file | 0.557 (`commit-0`) | 0.566, no difference the runs can see | P8, 10 gated runs interleaved, medians |
| Files/s at P8 | 1,595 (`commit-0`) | 1,534, no difference the runs can see | the same |
| The longest tick at P8 | 98 ms | 123 ms, leans longer, p = 0.18 | the same |
| Stalls over 20 ms at P8 | 13, 0.851 s | 13, 0.861 s | the same |

The goal's starting numbers (2.205 s of main thread, a longest flush of 93 ms, 13 stalls) were measured on `unit-end2`, on another day. They are not compared with today's runs. Each "before" here is `commit-0`, run interleaved with the "after" on the same machine at the same time.

The main thread is now accounted for (step 0). Its largest part is the events of the flush (0.62 s of 1.67 s in the gated runs), which this round leaves as it is (the owner's decision).

### Own base

`own-base` against `commit-3`: 20 cases SAME, 3 DIFFERENT. The 3 are `rawjpeg600` (3,815 differences), `ambiguous` (30) and `ambiguous` lazy (16). These are the differences the owners round decided on, and there are no others.


## Lines

Product code, from `5fdcc1fc` to `a814ce9e`, without the benchmark hooks (counted by a script over `git diff`; a comment line is one that starts with `//`, `*` or `/*`):

| Step | Code | Comments | Blank | Net |
|---|---|---|---|---|
| 1, the listing and the pipeline | +5 | +10 | −6 | +9 |
| 2, the library's view | +7 | +3 | 0 | +10 |
| 3, one list and one tick | −3 | −1 | −5 | −9 |
| All | +9 | +12 | −11 | +10 |

The benchmark hooks of step 0 are +46 lines, each in `#if BENCHMARK`. Step 2's +10 is the new file's own lines: its licence header and the class's declaration, and the fields and the constructor that were BatchImport's.

## Not done, or not checked

- **The 5% criterion of step 0 is not met, and the owner accepted step 0 as measured (2026-12-04).** The probes cover 88% of the main loop's busy time (85% to 90% over the runs, under load), and 91% to 93% in the gated P8 runs of `commit-0` and `commit-3`. Outside them are the main loop's own work in the iterations that run a probe (about 0.15 s), about 1,900 iterations with no probe (about 0.18 s), and two iterations over 5 ms (0.057 s). The criterion as written compared the probes with their own sum, which always passes; the report measures against the busy time instead.
- **One iteration of 30 to 51 ms early in the import is not identified.** No probe is in it. It is in every run of every build, so it is not a change of this round.
- **The same flush sizes in two builds** (step 3's last criterion) cannot be shown: the sizes depend on the workers' speed, and differ between two runs of one build. What is checked instead is that every flush follows the rule (step 3).
- **The import by hand in the real app was not done.** I cannot use a GUI. The app ran headless in every check: the matrix's folder imports go through BatchImport as the library window's do, and the camera check goes through the camera page's code with the stand-in camera. What no check covers is the dialogs and the window as a person sees them. The owner waived it for this round (2026-12-04). It can be done later in the bench container with GTK's Broadway backend (`gtk4-broadwayd`, from `libgtk-4-bin`, not in the image yet), which shows the window in a browser on the Mac.
- **The timers are counted as before.** Step 3 makes the queues 3 → 2 and keeps the timers at 2 while importing. The tick was already the only timer after the outcome, so there is no timer less.
- **Names the owner may want to change:** `LibraryImportView` (close to its interface's name, `ImportLibraryView`) and `ImportListedFunc`.
- **A change in what is counted:** the files that the listing cannot import now count as files of the import (step 3). What the observers see does not change (the progress totals are the same in the record), but `file_imports_to_perform` is larger by the number of those files.
- **The start of an import stays in BatchImport** (step 4): the owner's decision, 2026-12-04.
- **The speed cases were measured on a loaded machine.** With a gate on the load, P8, raw600 and rawjpeg600 lazy started their runs under a load of 5, and real3k's last 5 pairs and step 1's second 10 pairs under 8. None shows a difference. A quieter machine would give tighter numbers.
- **The longest tick at P8 leans longer at step 3** (98 against 123 ms, p = 0.18), with the same stalls. It is reported, not gated (the owner's decision).
- **No pull request, issue or comment.** The branch `joe/import-v2-commit` is pushed to the fork, normally; nothing else was sent.
