# Goal: the import writes its rows in one transaction a tick

This goal is for the engineer (or agent) who does the next round of work on the v2 import. It is the whole goal: run it with `/goal docs/import-v2-rows-goal.md` and no other prompt. Read it first. It says what the work is, what "done" means for each step, the order, the checks, and the decisions that are not yours. The background:

- `import-v2-events-report.md`: the round before this one. Its sections "What to target next" (the 12,000-file profile and where the import writes its bytes) and "An import of photos at a camera's resolution (jpeg24)" are where this goal comes from.
- `import-pipeline-design.md`: the design notes.

## The goal, in one paragraph

The main thread is the limit of an import of many small files: at P8 with 12,000 files it is about 90% busy and each worker about 45%. A third of the main thread is the photo's row: `ImportCommit.import_file()` calls `LibraryPhoto.import_create()` → `PhotoTable.add()` for each file, with no SQL transaction around it, so each `INSERT` is a transaction of its own. SQLite then makes a rollback journal, copies about 11 pages into it, writes them into `photo.db` and deletes the journal, 12,532 times: 1.1 GB written into a database of 47 MB, and about 24% of the main thread. This round puts the rows that one tick of the delivery writes into one transaction, then keeps the statements that run once per file prepared, then measures SQLite's settings without changing them.

**What an import gives does not change**: the same rows, files, thumbnails, events, reports, signals and progress that an observer sees, after a cancel too. The one change allowed is what a crash loses: the rows of the tick that was open, not only the row being written (see "Decisions").

**The principle (the owner's):** where two paths do one job, they go through the same code; code that a library already has is not written again; fewer lines should follow from that, and are not the aim.

## Where it starts

- Branch `joe/import-v2-rows`, worktree `~/scratch/shotwell-rows`, made from `joe/import-v2-events` at eb2ca6fb. Its first commit is this goal. Keep each later commit to one step.
- The baseline build is `rows-base`, from the goal's commit, built with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`. Run `build.sh --test` on it and write the result in the report before any change.
- **Pause the two other containers of the Docker VM for the whole round**: `docker pause magictcg_api magictcg_postgres` before the first measurement, and `docker unpause magictcg_api magictcg_postgres` at the end of the round, or when the round stops for any reason. They are not ours: pause and unpause only, nothing else; leave `hindsight` running. Their health checks run every second and took about 4 CPUs during an import. Say in the report that they were paused, and when.
- Count the measures of "What is there now" on the baseline, with the containers paused, and write them in the report. The report gives them again at the end. The events round's numbers were taken with the containers running, so compare only with this round's base.

## What is there now (read at eb2ca6fb, measured 2026-12-06 with the containers running)

| What | Now | How to count it |
|---|---|---|
| The SQL transaction around the import's rows | none: each `INSERT` of `PhotoTable.add()` and `VideoTable.add()` commits by itself. `ImportHandOver.flush()` has a transaction (`MediaSourceTransactionController`), for the event `UPDATE`s, not for the rows | read |
| Commits in a 12,000-file P8 import | 12,532 (one journal made and deleted for each) | `strace`; step 1 makes it a counter |
| Bytes written by that import | 2.31 GB in all: thumbnails 814 MB, `photo.db-journal` 558 MB, `photo.db` 555 MB, the copies 380 MB. All 564,000 write calls into the database and its journal are on the main thread | `strace -f -y`; `/proc/self/io` |
| The main thread at P8, 12,000 files | about 90% busy; the row (`PhotoTable.add()`) 32% of its samples, of which SQLite's journal and commit about 24%; preparing statements (`sqlite3Prepare`) 6%; the duplicate query 3% | the events round's profile |
| P8 | 2,280 files/s at 3,000 files, 2,276 at 12,000 (`evt-head`) | the events round's speed runs |
| `jpeg24` (3,000 photos of 6000×4000) | 578 to 604 files/s; the main thread 43–49% busy; every CPU busy decoding in the workers | the events round, 3 runs |
| Statements prepared for each file | the `INSERT` (`PhotoTable.add()`), the duplicate query (`get_duplicate_ids()`), the event's `UPDATE` (`set_event_id()`) at least; each is prepared, run once and finalized | read; step 1 counts them |
| SQLite's settings | `PRAGMA synchronous=OFF` (`DatabaseTable.init()`), nothing else: the journal is `delete`, pages of 4,096 bytes, the default page cache | read |

What the code says about a transaction around the rows (read at eb2ca6fb):
- `ImportPipeline.deliver_some()` is one main-loop callback, at `Priority.LOW`: it takes outcomes and calls `ImportCommit.commit()` for each until its tick budget (`MAIN_LOOP_TICK_BUDGET_MSEC`, 10 ms) is spent, the hand-over has no room, or the outcomes run out. At P8 with 12,000 files that is about 284 ticks, about 42 rows a tick. No other main-loop callback runs inside a tick, so a transaction that opens and closes in one tick is never seen open by other code of the main thread.
- `PhotoTable.add()` ends in `DatabaseTable.fatal()` (`error()`) on every error but `SQLITE_CONSTRAINT`, which fails the one file (`DATABASE_ERROR`). `VideoTable.add()` throws instead, and `Video.import_create()` fails the one file for any error, and the import goes on.
- In SQLite a constraint error undoes its own statement, not the transaction, so the other rows of the tick stay. Some other errors (`SQLITE_FULL`, `SQLITE_IOERR`, `SQLITE_NOMEM`, `SQLITE_BUSY`) can roll the whole transaction back, and then the tick's earlier rows are gone while their photos have been handed over. `sqlite3_get_autocommit()` says whether that happened. A failed `COMMIT` must be fatal too, as every other failed write is.
- `DatabaseTable.begin_transaction()` and `commit_transaction()` nest with a counter, so what the tick calls that opens its own transaction (`Tombstone.resurrect()`, `add_developments()`, `mark_online()`, `untrash()`) joins the tick's.
- After a crash, `ImportJournal.clean_up()` deletes at the next start each file that the import wrote and that has no row. So the copies of the rows that a crash loses are deleted, as the copies in flight are today. Their thumbnails stay under ids that the next import gives out again (`reserve_id()`), and that import writes over them.

## The steps

### 1. Counters, and the write split in the bench

- `BENCHMARK` counters in the result: the commits during the import (`sqlite3_commit_hook`, which counts autocommits too), and the statements prepared during the import, by their SQL text (the trace that `SHOTWELL_SQL_DEBUG` uses, or a counter in the one place statements are prepared if there is one), the 10 most frequent with their counts.
- `p8.sh` gets `STRACE_TEST=1` (the test import under `strace -f -y -qq -s 0`, the write, open, unlink and sync calls), and `build-aux/bench` a script that splits a trace's bytes by file (thumbnails, `photo.db-journal`, `photo.db`, the copies, other) with the calls, opens, unlinks and syncs of each. The image for it is `shotwell-bench:p8dbg` with `strace` added; put its Dockerfile in `build-aux/bench`. The events round's versions of both are in its scratchpad, `/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad/evt/wr/` (`sum.py`, `scen/p8.sh`, `img/Dockerfile`); start from them.
- **Done when** the base's numbers are in the report: commits, prepared statements per file, and the write split, for P8 at 12,000 files and for `jpeg24`; and the counters' build gives the same rows as the base (the fast checks).

### 2. One transaction for the rows of a tick

- `ImportPipeline.deliver()` takes, next to the function it calls for each outcome, a way for its caller to be told when a tick starts and ends (two delegates, or one that wraps the tick). The pipeline stays free of the database.
- `BatchImport` passes the committer's pair: the tick's first outcome opens a transaction (`DatabaseTable.begin_transaction()`), the end of the tick commits it. A tick that commits nothing opens nothing. A failed `COMMIT` is fatal (`DatabaseTable.fatal()`).
- One rule for the rows of photos and of videos: a constraint error (`SQLITE_CONSTRAINT`: the `UNIQUE` file name, or the id) fails that one file, and the tick's other rows stay; any other error is fatal (`DatabaseTable.fatal()`), as it is for photos today. `VideoTable.add()` and `Video.import_create()` change to it; write in the report what this changes for videos (read): a disk-full or I/O error on a video's row stops the program, where today it fails one file. No `sqlite3_get_autocommit()` case is needed.
- Each row is its own `INSERT`, run with the one prepared statement (step 3), not one `INSERT` of the tick's rows. Measured on a copy of a P8 database (12,000 rows into 100,000, 3 runs, the bench container, `synchronous=OFF`; scratchpad `evt/wr/ins/bench.py`): one commit a row 44 µs a row; one transaction a tick of 42 single-row `INSERT`s 12.1; one 42-row `INSERT` 11.0; one 42-row `INSERT ... ON CONFLICT DO NOTHING RETURNING id` 11.7 to 13.2; one transaction for all 12,000 rows 5.6. With the conflict handling that a multi-row `INSERT` needs to know which rows went in, it is no faster than single rows, and it would move the rows' writes to the end of the tick (after the photos are made and handed over), undo a file that conflicts there, need a statement for each number of rows, and meet SQLite's older limit of 999 values (38 rows of 26 columns).
- **A test** (`meson test` if it can be one, or a bench case): a constraint error in the middle of a tick fails that file only, and the tick's other rows are in the database after the commit.
- No transaction is open when a tick returns to the main loop, on every way out of `deliver_some()` (the budget, no room, the end of the outcomes, a cancel). A `BENCHMARK` assertion says so.
- Read whether any thread but the main one uses the connection during an import. If one does, stop and say so: its statements would join the main thread's transaction.
- **Done when** commits per import fall from about one per file to about one per tick (P8: about 300 at 12,000 files), and the database's and journal's bytes fall with them (the write split); the checks of this step pass; and the main thread's time per file at P8 with 12,000 files is lower in a first 3 runs against the base. (Amended 2026-12-07 by the owner's decision: files/s at P8 12,000 is bound by the workers' CPU, see item 4.)
- **Checks at this step:** the fast checks; the observers' record; the camera check (camera imports take the same delivery); the crash checks, and a crash series: kill the import at 10 times spread over a 12,000-file P8 import, start again each time, and check with `invariants.py` that every file in the library has a row and no copy is left without one; then import again into the same library and check that the new rows' thumbnails are their own (the lost rows' ids are given out again).

### 3. Statements prepared once

- One place keeps the prepared statements that the import runs for each file (from step 1's count: the `INSERT`s of `PhotoTable` and `VideoTable`, the duplicate queries, the event's `UPDATE`, and any other that runs once per file), keyed by their SQL text, and gives them out reset, with their bindings cleared. Not a copy of the same code in each table.
- Only the main thread uses them; say so where they are kept. They are finalized before the connection is closed (`DatabaseTable.terminate()`); read which close the binding uses (`sqlite3_close()` fails with statements left; `sqlite3_close_v2()` does not).
- A statement whose table changes (an upgrade's `ALTER TABLE`) is prepared again by SQLite itself (`prepare_v2`); nothing to do, but say it in a comment.
- **Done when** the statements prepared per file at P8 are under 0.1 (from step 1's counter), the checks pass, and P8 is not slower than step 2.

### 4. SQLite's settings, measured, not changed

- A `BENCHMARK`-only variable, `SHOTWELL_BENCHMARK_SQL_PRAGMAS`, runs its `PRAGMA`s after `DatabaseTable.init()`. The product's settings do not change in this round.
- Against step 3's build, P8 at 12,000 files and `jpeg24`, 5 runs each paired with step 3 and no `PRAGMA`s, for each of: `journal_mode=TRUNCATE`; `journal_mode=PERSIST`; `journal_mode=WAL`; `cache_size=-65536` (64 MB); `temp_store=MEMORY`. Also the start-up of a library of 100,000 photos (`run-startup.sh`) for `WAL` and `cache_size`.
- **Done when** the report has, for each setting, files/s, the main thread's ms per file, the bytes written and the peak memory, with a rank test, and next to it what the setting costs or risks (read from SQLite's documentation and from Shotwell's code, and say which). At least: `WAL` makes `photo.db-wal` and `photo.db-shm` next to the database, stays set in the file once set, does not work on a network file system, and changes what a copy of `photo.db` alone holds: read how Shotwell makes `photo.db.bak` at start-up and what it would need (a checkpoint first). `PERSIST` and `TRUNCATE` leave a journal file next to the database. `cache_size` costs memory for as long as the program runs. Which one, if any, goes into the product is the owner's decision after the round.

### 5. Comments, design notes and the report

- Comments say what the code does now. The design notes (`import-pipeline-design.md`) say where the import's transaction is and why it is one a tick.
- The report, `docs/import-v2-rows-report.md` (see "Definition of done").

## Checks

The check rules of the events round, against `rows-base`, at `THUMBNAIL_TOLERANCE=8`, with that round's scratchpad scripts (`/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad/evt/`).

- **A commit that changes only comments or docs gets no checks.** `build-aux/bench/comments-only.py <parent>` proves that it changes no code. Its build and `meson test` still run if it is the head.
- **At each step, the fast checks:** `meson test`; the default matrix cases; the crash checks.
- **Step 2** as it says: the observers' record, the camera check, the crash series.
- **At the head, the full set:** the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, `formats-bad`, `formats-good` and `large-video` (plain and lazy), `videos` (plain and lazy), the 20 invariant cases, the crash checks and the crash series, the bug runs, the observers' record, the camera check, the hide check, the streamed checks (`SHOTWELL_LARGE_FILE_MB=1`), the `events-*` sets and the events oracle.
- **If the head fails a check that a step did not run,** find the step by running that check on each step's build, and say so in the report.
- **Against `own-base` at the end:** the same 15 SAME and 8 DIFFERENT as at the end of the events round.

The report says which build each row is of.

## Definition of done for the whole round

1. Steps 1 to 5 are done, or stopped at an owner decision and said so.
2. `meson test` passes.
3. Every check above passes where it runs, or its differences are the ones decided.
4. Faster where the rows were the cost, and not slower anywhere. **Amended 2026-12-07 by the owner's decision:** at P8 with 12,000 files the import is bound by the workers' CPU (every CPU of the VM is busy at the base and the head; the main thread is under 5% of the samples, measured), so there "faster" means the main thread's time per file is lower at a rank test, not files/s; files/s must not be lower. P8 at 3,000 files keeps the files/s criterion. Every speed run goes back to back with no load gate, each run paired with the base (one base run, one head run, in turn), with the 1-minute load at its start recorded, and the two containers paused:
   - P8 at 3,000 files and at 12,000 files: 10 runs each against the base, medians and a rank test. Give files/s, the main thread's ms per file and its busy share.
   - `jpeg24`: 8 runs against the base, means and a rank test. It is bound by decoding, so it is not expected to be faster; it must not be slower.
   - `real3k`, `raw600`, `rawjpeg600` and the lazy cases: 3 runs each, 8 for any case that is lower in 3, and 16 for any still lower in 8, with means, and a rank test for any case run 8 times or more.
   - If P8 is slower, find the step by building each step.
5. The structure is the measure: about one commit per tick, not per file; under 0.1 statements prepared per file at P8; the database's and journal's bytes at P8 12,000 before and after (the write split at the base and the head).
6. A profile of P8 at 12,000 files at the head, as in the events round (main thread with DWARF stacks, every process with frame pointers, cut to the import), with what it says the next round could target.
7. A report, `docs/import-v2-rows-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the table of step 4, settings against what they cost;
   - the lines of product code (code, comment and blank lines, without tests, docs, `build-aux` and the benchmark-only code) against `rows-base`, and the comment density;
   - when the containers were paused and unpaused;
   - the cost of the round's checks (wall time of each kind), as the events round gave it;
   - a plain list of what is not done or not checked.

## Order

Steps 1 to 5, in that order: the counters first, because every later step is measured with them; then the transaction, the large item; then the statements, which are measured against it; then the settings, measured on top of both, so that what they add is what is left after the code uses the database well.

## Decisions that are the owner's, not yours

Decided already (the earlier rounds):
- No index of the library outlives an import. The camera page asks once per refresh, at most 5 a second.
- The two pacers of the main thread, the page's refresh limit, and the camera page's preview loader stay as they are.
- The duplicate rule is the hash alone. A later copy of a file that failed is a "File error".
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable.
- Files above 512 MB are streamed. Every write of the import fails with the `FileError` of its errno.
- The RAW developer is chosen once, in the worker.
- A setting that names files in the library changed during an import takes effect at the next import.
- A commit that changes only comments or docs gets no checks.
- P8 is measured at 3,000 and 12,000 files; `p8.sh` keeps 3,000 as its default.
- Speed runs go back to back with no load gate, each paired with the base.
- The day of an event stays as it is (half-open is fork issue jbylund/shotwell#77, not this round).

Decided for this round (2026-12-06):
- One rule for the rows of photos and videos: a constraint error fails the one file, any other error is fatal (step 2).
- Single-row `INSERT`s with one prepared statement, in the tick's transaction, not one multi-row `INSERT ... ON CONFLICT DO NOTHING RETURNING` a tick: measured no faster once the conflict handling is in (step 2).
- Group the rows' writes, and keep the statements that run once per file prepared ("as close to a free win as possible").
- SQLite's settings are measured, with what each costs, and not changed: the owner expects them to come with tradeoffs, and decides after the round.
- Pause `magictcg_api` and `magictcg_postgres` for the round, and unpause them at its end.
- `jpeg24` is measured too, to show that an import of a camera's photos is not slower.

Chosen by this goal; the owner may change it before the round starts:
- **The transaction is one a tick of the delivery**, not one a flush, not one for the whole import, and not one per N rows. A tick is one main-loop callback, so no other code of the main thread sees the transaction open; its size is bounded by the tick's 10 ms; and the flush keeps its own transaction for the events. One for the whole import would hold the transaction across the main loop, where a user's edit would join it. One a flush would need the rows written in the flush, a larger change.
- **A crash loses the rows of the open tick** (at P8 about 42 rows, 10 ms of work), not only the row in flight. At the next start their copies are deleted, as the copies in flight are today; for files imported in place, the photos are not in the library, as for any file whose row was not written, and an import of them again adds them.

Still the owner's during the round:
- **Any change to SQLite's settings in the product.**
- **Any change to what a crash loses beyond the open tick's rows,** or to what `clean_up()` deletes.
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob`, or what a signal reports.
- **A rise of the main thread's time at P8, or a lower files/s, that the runs show to be real**, at P8 or `jpeg24`.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- Writing the event's id in the row's `INSERT` instead of an `UPDATE` in the flush.
- A `UNIQUE` index on the content hash (`xxh3`), so that the database holds the duplicate rule that the import keeps today. It needs a decision for libraries that already have two rows with one hash (their upgrade would fail), allows the rows not yet hashed (`NULL`), and is one index a table: a photo and a video with one hash would not be duplicates, which the owner finds right (such a pair can only be a hash collision). Later, with the owner.
- Drawing the page (8% of the main thread at P8, the bench's software renderer), the sidebar (3%), and the objects made, counted and freed (GObject 15%, GLib 11%, libc 17% by library).
- The main loop busy for the whole 2 s after an import's end (`main_loop_busy_after_completion_s`).
- Decoding at a camera's resolution, which bounds `jpeg24` (libjpeg 83% of the samples); a 33 MP set.
- Merging the pacers; one path for pairs; removing the benchmark code.

## How to work

As in the events round (`import-v2-events-goal.md`, "How to work"), and:
- The speed runs go back to back, paired with the base, with no load gate (`LOAD_MAX` is 1000 by default in the scratchpad's `p8-multi.sh` and `speed-gated.sh`).
- Every claim in the report says whether it was measured, read, or a guess.
- Subagents run on Sonnet (`model: "sonnet"`).
