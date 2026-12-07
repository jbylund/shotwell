# Report: the import writes its rows in one transaction a tick

Branch `joe/import-v2-rows`, from `eb2ca6fb` (the events round's head, built as `rows-base`). Goal: `docs/import-v2-rows-goal.md`. Every number below says whether it was measured, read (from the code or from SQLite's documentation) or is a guess. Measured numbers are from the benchmark container on this machine, with `magictcg_api` and `magictcg_postgres` paused (see "The containers").

## In short

- The rows of one tick of the delivery (about 40 at P8 with 12,000 files) are written in one transaction, not one each. Commits per 12,000-file import: 12,043 → about 366 (measured). The statements that run once per file or per event are prepared once and kept: 39,226 prepares → 10 (measured).
- The bytes written into the database and its journal at P8 12,000 fell from 1,114 MB to 436 MB under `strace`; the bytes the import wrote in all (`write_bytes`) fell from 1,901 MB to 1,434 MB (−25%) in the paired runs (measured).
- The main thread's time per file fell by 20% at P8 3,000, 15% at P8 12,000 and 15% at `jpeg24` (measured, p ≤ 0.0002). Files/s rose 2.2% at P8 3,000 (p < 0.0001); at P8 12,000 (+0.7%) and `jpeg24` (+0.4%) the difference is within the noise.
- **The goal's speed criterion is not met at P8 12,000** ("faster where the rows were the cost"; step 2's "faster in a first 3 runs"): the rows' cost is gone from the main thread, but the files/s are not shown to be higher. The reason (measured, the all-threads profiles): at P8 12,000 every CPU of the VM is busy at the base and at the head (idle under 0.4% and 2% of the samples), the workers take 67% to 71% (most of it decoding and scaling JPEGs), and the main thread under 5%. Taking 15% off the main thread frees well under 1% of the CPU, as the +0.7% says. Making P8 12,000 faster needs less work in the workers, which is not in this round's steps. **The owner accepted this and closed the round (2026-12-07).** The main thread is 77% busy at 12,000 files (90% before). In its profile SQLite's statements are now 14% of the samples (inclusive; SQLite's own code 4%), where the row alone was 32% and the prepares 6% in the events round's profile; the largest single item is the free of each photo's Exiv2 metadata, 16% (measured; where it is freed is read, the fix is a guess, see "What to target next").
- None of SQLite's settings (TRUNCATE, PERSIST, WAL, a 64 MB cache, temp tables in memory) is faster at p < 0.05 at P8 12,000, at `jpeg24` or at start-up (measured, 5 runs each). WAL is out by the owner's decision (it does not work on a network file system). PERSIST comes closest: 9% fewer bytes written and +2.0% files/s (p = 0.095). Which, if any, goes into the product is the owner's decision.
- Peak memory rose 30 MB (+3%) at P8 12,000 and 55 MB (+4.5%) at `jpeg24`, and fell 5 MB at P8 3,000 (measured, p ≤ 0.03). Not explained: the photos and previews that the hand-over holds did not rise (measured).
- Every check passes, and against `own-base` the head gives the same 15 SAME and 8 DIFFERENT as the events round (measured).

## The steps

| Step | Commit | What |
|---|---|---|
| 1 | `597e8846` | Counters: commits (`sqlite3_commit_hook`) and statements prepared, by SQL text (`sqlite3_trace_v2`; a statement whose run count is 0 when it starts was prepared for that run), in the benchmark's result as `"sql"`. `STRACE_TEST=1` in `p8.sh`, `build-aux/bench/write-split.py`, `Dockerfile.strace` |
| 2 | `97ecdd82` | One transaction a tick: `ImportPipeline.deliver()` takes a tick-end callback, `ImportCommit.commit()` opens the transaction at the tick's first row, `ImportCommit.end_tick()` commits it. One error rule for photo and video rows |
| 3 | `bcc0ace1` | `DatabaseTable.statement_of()`: on the main thread, one prepared statement kept for each SQL text, reset and with no bindings when given out; on any other thread a new statement, as before. Used by the photo and video `INSERT`s, the duplicate query, the update-by-id helpers, the event's `INSERT` and its two queries, `BEGIN` and `COMMIT` |
| 4 | `02db702e`, `980836f6` | `SHOTWELL_BENCHMARK_SQL_PRAGMAS` (benchmark builds only): each `name=value` is set as a `PRAGMA` when the database opens, read back, and given in the result as `"sql_pragmas"`. `980836f6` fixes that field (it was always empty: the static field's initializer ran after `init()` had set it; the settings themselves were set, as each run's log line shows) |
| 5 | `31d68277` and this report | The design notes (P10): where the transaction is and why it is one a tick, the error rule, what a crash loses, the kept statements |

### Step 1: the base's numbers (measured, `rows-c1` = the base with the counters)

- P8 12,000: 12,043 commits (12,531 under `strace`, which slows the main thread); 39,226 statements prepared, 3.27 a file, none off the main thread. Per file: the duplicate `SELECT`, the `INSERT`, the `UPDATE ... SET event_id`; per event (1,046): the event's `INSERT` and the two queries of its photos and videos; 43 `BEGIN`/`COMMIT` pairs (the flushes).
- The counters' build gives the same rows as the base (the matrix, 23 SAME; the crash checks).

### Step 2: one transaction a tick

- **What a tick is (read):** `ImportPipeline.deliver_some()` is one callback of the main loop at `Priority.LOW`; it commits outcomes until its 10 ms budget is spent, the hand-over has no room, or the outcomes run out. No other code of the main thread runs while the transaction is open, so a user's edit never joins it. The flush keeps its own transaction for the events (`ImportHandOver.flush()` → `begin_transaction_on_all()` → `DatabaseTable.begin_transaction()`); `begin_transaction()` nests with a counter, so what a row's commit calls that opens a transaction (`Tombstone.resurrect()`, `untrash()`, ...) joins the tick's.
- **The error rule (read; both tables now):** a constraint error fails only its file (SQLite undoes only that statement); any other error of the `INSERT`, and a failed `COMMIT`, stops the program (`error()`), as every other failed write of the database does. Before, `VideoTable.add()` threw and `Video.import_create()` failed only the file for any error. Kept so inside a tick's transaction, a video's `SQLITE_FULL` could roll back the tick's earlier rows after their photos had been handed over, and the import would go on.
- **What a crash loses:** the rows of the open tick, and the files in flight, as before. Their copies and thumbnails are in the import's journal, and `ImportJournal.clean_up()` deletes them at the next start (read; the goal said the thumbnails stay and are written over; they are deleted, as `LibraryImportView.library_has` keeps only thumbnails whose id has a row).
- **Tests:** `/import-pipeline/deliver-ticks` (each tick that delivers ends once, and the end of the delivery comes after it), `/import-commit/tick` (the commit opens one transaction a tick and `end_tick()` closes it), `/database-transaction/constraint-in-a-tick` (a real SQLite database: a constraint error in the middle of a tick fails that row, and the tick's other rows are there after the commit). 29 of 29.
- **Commits** at P8 12,000: 12,043 → 329 to 394 in 3 runs (measured). Both counts include the flushes' own commits (43 at the base), so about 300 ticks of about 40 rows (derived).
- **Checks (measured):** the matrix 23 SAME; crash checks 5/5; camera 0 differences; the observers' record SAME but for one run of the cancel case (see "The checks"); the crash series below.
- **The crash series (measured):** a 12,000-file import (`lib12k`) killed at 500, 1,000, ..., 5,000 ms. Each time, the next start kept every committed row, and `invariants.py` found no problem (every file in the library has a row and no copy is left without one); then an import of 3,000 more files gave 3,000 rows, none of whose thumbnails was missing or older than that import (the lost rows' ids are given out again). Copies with no row at the kill: 6 to 43 (the open tick's rows and the files in flight, not told apart); the start deleted them. The same series at the head: the same results (at 5,000 ms the import had finished).
- **P8 12,000, 3 runs against the base (measured, load 8 to 10):** main thread 0.403 → 0.352 ms a file (−13%); files/s 2,223 → 2,247 (+1%, within the noise). The goal asked for "faster in a first 3 runs"; the main thread was, the files/s were not clearly so. The head's 10 runs settle it (below).

### Step 3: statements prepared once

- P8 12,000: 10 statements prepared in the whole import, 0.0008 a file (3.32 at step 2) (measured). Each per-file text is prepared once and run 12,000 times.
- **What a kept statement costs (read):** about 10 statements stay prepared while the program runs. A kept statement that is not run to its end holds its read until the next `statement_of()` resets it (the comment says so). SQLite prepares a kept statement again by itself when the schema changes (`prepare_v2()`). `sqlite3_close()` fails while statements are left, so `DatabaseTable.terminate()` drops them first; a test checks that the main thread gets the same statement back, reset, and another thread its own.
- **Checks (measured):** matrix 23 SAME; crash checks 5/5; camera 0 differences in 6 runs and 2 of the base against itself.
- **P8 12,000, 3 runs against step 2 (measured, load 6 to 8):** main thread 0.340 → 0.332 ms a file (−2%); files/s 2,297 → 2,310. Not slower.

### Step 4: SQLite's settings, measured, not changed

Each setting against no `PRAGMA`, the same build (`rows-c4`), 5 rounds, the order rotated each round (measured, 22:27 to 22:48, load 4.6 to 13). Rank test: two-sided exact Mann-Whitney over all splits; at 5 against 5 the smallest p it can give is 0.008.

**P8, 12,000 files into 100,000**

| Setting | files/s | main ms/file | write_bytes | peak memory |
|---|---|---|---|---|
| none | 2,246 | 0.348 | 1,435 MB | 1,052 MB |
| `journal_mode=TRUNCATE` | +1.9% (p 0.55) | −4.7% (p 0.69) | same | 1,058 MB |
| `journal_mode=PERSIST` | +2.0% (p 0.095) | −4.7% (p 0.15) | 1,304 MB (−9%) | 1,055 MB |
| `journal_mode=WAL` | +0.3% (p 0.69) | −1.9% (p 0.55) | 1,307 MB (−9%) | 1,057 MB |
| `cache_size=-65536` | −0.4% (p 1.0) | −1.0% (p 0.84) | same | 1,075 MB |
| `temp_store=MEMORY` | −0.2% (p 1.0) | −1.6% (p 1.0) | same | 1,079 MB |

**`jpeg24`, 3,000 photos of 24 MP into 100,000**: none 609 files/s; TRUNCATE −7.0% (p 0.095), PERSIST −2.2% (p 0.69), WAL −7.1% (p 0.84), the cache −3.8% (p 0.84), temp in memory −6.9% (p 0.31). The spread of each setting's 5 runs is 10 to 20%, so none of these is a difference; the bytes are within 1% and the peaks 1,468 to 1,518 MB.

**Start-up of 100,000 photos** (`run-startup.sh`, a snapshot made by this round's build: 300 imported, 99,700 seeded, 3,324 events; 5 rounds; each run's result has the setting read back): none 0.92 s (0.89 to 0.94), WAL 0.91 s (0.89 to 0.98), the cache 0.92 s (0.90 to 0.93). No difference.

**What each one costs or risks**

| Setting | Cost or risk | Source |
|---|---|---|
| `TRUNCATE` | A zero-length `photo.db-journal` stays next to the database. Commits by truncating the journal instead of deleting it ("on many systems ... much faster", no change to the folder) | SQLite's docs (pragma.html) |
| `PERSIST` | The journal stays next to the database at its largest size (unless `journal_size_limit` is set); its header is zeroed at each commit | SQLite's docs |
| `WAL` | **Out (owner, 2026-12-06): it does not work on a network file system.** Also: it stays set in the file once set (every later connection, and an older Shotwell, sees it; SQLite 3.7.0 or later); `photo.db-wal` and `photo.db-shm` exist while the database is open, and the `-wal` can stay after a crash; it cannot be opened read-only without write access to the `-shm` file or the folder; the page size cannot change | SQLite's docs (wal.html) |
| `WAL` and `photo.db.bak` | The goal said the backup is made at start-up; it is made at the program's end (`main.vala`, after `Db.terminate()`): a copy of `photo.db` alone, then `sync()`. With WAL the copy is whole only if the close removed the `-wal` (`sqlite3_close()` checkpoints; it fails while a statement is left, and then nothing is checkpointed). The restore (`DatabaseTable.init()`) copies `photo.db.bak` over `photo.db` and leaves any `-wal` and `-shm` next to it, which SQLite could then apply to the restored file. It would need a checkpoint (or the backup API) before the copy, and the `-wal` and `-shm` removed before a restore | read (Shotwell's code) |
| `cache_size=-65536` | Up to 64 MiB of page cache for as long as the connection is open (the default is 2 MB); P8's peak was 23 MB higher, within the noise of 5 runs | SQLite's docs; measured |
| `temp_store=MEMORY` | Temporary tables and indices in memory; a compile-time setting can override it. The import makes none that the runs could see (no speed or byte difference) | SQLite's docs; measured |

Shotwell sets `PRAGMA synchronous=OFF` on every connection (read); this round does not change it.

## Before and after

The base's row of the goal's table, and the head's (measured at P8 12,000 unless it says otherwise).

| What | Base (`eb2ca6fb`) | Head (`980836f6`) |
|---|---|---|
| The transaction around the import's rows | none: each `INSERT` commits by itself | one a tick of the delivery (read) |
| Commits | 12,043 (12,531 under `strace`) | 366 (1,571 under `strace`: the slowed main thread fits fewer rows in a tick's 10 ms) |
| Statements prepared | 39,226, 3.27 a file | 10, 0.0008 a file |
| Bytes written, `strace` (one run each) | 2,365 MB: thumbnails 814, journal 558, database 556, copies 380 | 1,687 MB: thumbnails 814, copies 380, database 220, journal 216 |
| Write calls into the database and its journal, all on the main thread | 551,720; 12,531 journals made and deleted | 212,725; 1,571 journals |
| `write_bytes`, 10 paired runs | 1,901 MB (wchar 2,309, cancelled 602) | 1,434 MB (wchar 1,464, cancelled 135) |
| The main thread at P8 12,000 | 0.395 ms a file, 90% busy; SQLite about 30% of its samples (the events round's profile) | 0.336 ms a file, 77% busy; SQLite's statements 14% of its samples (inclusive), SQLite's own code 4% |
| P8 3,000, files/s | 2,290 | 2,340 |
| P8 12,000, files/s | 2,275 | 2,291 |
| `jpeg24`, files/s; main thread busy | 565; 44% | 568; 37% |
| `jpeg24` bytes into the database and its journal, `strace` | 273 MB (3,140 journals) | 104 MB (477 journals) |
| SQLite's settings | `synchronous=OFF` | the same |

## Speed against the base

Back to back with no load gate, each run paired with the base (one base run, one head run, in turn), the containers paused. The load at the start of each run is in the scratch logs; it was 2.4 to 10 (the benchmark's own VM).

| Case | Runs | files/s base → head | main ms/file base → head | main thread busy |
|---|---|---|---|---|
| P8 3,000 into 100,000 | 10 | 2,290 → 2,340, +2.2% (p < 0.0001) | 0.377 → 0.303, −20% (p < 0.0001) | 86% → 71% |
| P8 12,000 into 100,000 | 10 | 2,275 → 2,291, +0.7% (p 0.25) | 0.395 → 0.336, −15% (p < 0.0001) | 90% → 77% |
| `jpeg24` (means) | 8 | 575 → 567, −1.5% (median +0.4%, p 0.96) | 0.769 → 0.647, −16% (p 0.0002) | 44% → 37% |

The other cases (`run.sh --mode unthrottled`, one base run and one head run in turn; means, and a rank test for any case run 8 times or more). Each case went to 8 runs if it was lower in 3, and to 16 if still lower in 8.

| Case | Runs | files/s, mean, base → head | main ms/file, mean | rank test (files/s) |
|---|---|---|---|---|
| `raw600` | 16 (lower at 3 and at 8: −0.6%) | 124.8 → 126.1, +1.1% | 1.190 → 0.861, −28% | p 0.38 |
| `rawjpeg600` | 3 | 308.6 → 343.7, +11.4% | 0.649 → 0.447, −31% | |
| `rawjpeg600` lazy | 16 (lower at 3 and at 8: −1.6%) | 229.0 → 235.6, +2.9% | 0.560 → 0.439, −22% | p 0.49 |
| `real3k` | 8 (lower at 3) | 608.4 → 623.0, +2.4% | 0.332 → 0.223, −33% | p 0.65 |
| `real3k` lazy | 8 (lower at 3) | 585.6 → 596.9, +1.9% | 0.292 → 0.214, −27% | p 0.28 |

None is lower at its last count, and none differs at p < 0.05 in files/s; the main thread's time is 22% to 33% lower in each. `raw600` and `rawjpeg600` end with exit status 1 at the base and the head alike: 55 of their CR3 files are an unsupported format (measured; 545 of 600 imported, no fatal error).

**Peak memory (measured):** P8 3,000: 956 → 950 MB (p 0.03); P8 12,000: 1,029 → 1,059 MB (+30 MB, p 0.001); `jpeg24`: 1,440 → 1,506 MB (+55 MB, p 0.0002). The most photos the hand-over held, and their previews, did not rise (P8 12,000: median of the runs' highest 385 → 360 photos, previews 188 → 176 MB; `jpeg24` 103 → 105 photos). What does is not known; SQLite's page cache is about 2 MB by default (its docs), and the tick's transaction changes no setting, so it is not likely to be that (read, not measured). A guess: with the main thread taking outcomes sooner, the workers' memory (decoders, buffers) peaks at a different time.

## What to target next

A profile of P8 at 12,000 files with the head (measured, one run each; `shotwell-bench:p8dbg`, `perf record` at 499 Hz, cut to the import, 5.2 s). A profile slows the run, so its numbers are shares, not speed. Frames that perf could not name (arm64 pointer authentication) were named with `addr2line` from the process's maps (`perf-tools/resolve.py` of the events round).

**The main thread** (DWARF stacks, 1,170 samples in the import; inclusive):

| What | Samples | Share |
|---|---|---|
| Freeing a photo's metadata: `gexiv2_metadata_finalize` and the `free()`s under it (the stacks stop there, so its caller is not in the profile) | 184 | 16% |
| SQLite (`sqlite3_step`), of which the row (`library_photo_import_create` → `photo_table_add`) 98, the tick's `COMMIT` 38, the duplicate query 27 | 165 | 14% |
| Drawing the page (`gsk_renderer_render`, cairo, pixman) | about 120 | 10% |
| Signals (`g_signal_emit`) | 127 | 11% (overlaps the others) |
| The collections and views (`add_many`, sorted lists) | about 55 | 5% |
| The sidebar (`sidebar_branch_reparent`, `node_remove_child`) | 49 | 4% |
| The events branch's comparator, the event's name and dates | about 60 | 5% |

The libraries' own share of the main thread's samples: libc 19%, GLib 19%, GObject 17%, the kernel 14%, Gee 8%, Shotwell 7%, SQLite 4%.

Candidates for the next round, each a guess until it is measured:

1. **Free the metadata on the worker.** `PhotoAnalysis.metadata` (`PhotoAnalyzer.vala`) carries the photo's `PhotoMetadata` to the main thread; the row is made from it there (`Photo.vala`, `detected.metadata`), and the main thread then drops the last reference, so Exiv2's data of each photo is freed on the main thread (read, and the 16% above). Taking what the row needs in the worker and dropping the metadata there would move that 16% off the main thread.
2. **The page and the sidebar while importing** (about 15%): drawing and reparenting the sidebar for each flush.
3. **The event_id `UPDATE`** after each row's `INSERT` (one statement a file): could be set in the `INSERT`, if the event is known by then.

**All threads** (frame pointers, every process of the VM, cut to the import; measured, one run each):

| Who | Base (events round's head, containers running) | Head (containers paused) |
|---|---|---|
| The workers and readers (`pool-*`) | 67.5% | 70.8% |
| The main thread (`shotwell`) | 4.1% | 3.8% |
| Other processes of the VM | `curl` 12.0%, `psql` 11.5% (the containers' health checks), `docker-init` 2.4% | `fstrim` 17.1%, `wget` 5.9% |
| Idle | under 0.4% | 2.1% |

At the head, the libraries' share of all samples: the kernel 34%, gdk-pixbuf 27%, libjpeg 22%, Shotwell 8%, libc 4%, Exiv2 2%, SQLite 0.15%. So P8 at 12,000 files is bound by the CPU, and most of it is the workers' decoding and scaling; the main thread's work is a few percent of it. Two things follow. The first is what limits the files/s: less work in the workers (the decode at a reduced scale and the thumbnails' scaling), not the main thread. The second is noise: with the containers paused, the VM's own `fstrim` and an unknown `wget` took 23% of the CPU during the head's profile (measured; why they ran is not known), so any speed run can lose CPU to them.

## The checks

All at the head (`rows-head`, `980836f6`), measured, 22:51 to 23:26.

| Check | Result |
|---|---|
| `meson test` | 29 of 29 |
| The default matrix, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, `formats-bad`, `formats-good`, `large-video` and `videos` (plain and lazy), against `rows-base` | 36 SAME |
| The 20 invariant cases | 20 HOLDS |
| The crash checks | 5 of 5 |
| The crash series (10 kill times) | every kill time clean (see step 2) |
| The bug runs (a full disk at the 10th write; the large videos) | the same as the events round's head: the full disk stops with one fatal error after 9 photos; the large videos import, plain and lazy |
| The observers' record (2 runs of 4 cases) | SAME, 0 rule problems |
| The camera check (6 runs and 2 of the base against itself) | 0 differences |
| The hide check (3 cards) | SAME before the duplicates, after the answers and after the duplicates |
| The streamed checks (`SHOTWELL_LARGE_FILE_MB=1`) | 26 SAME, 5 HOLDS; the files streamed and the units moved the same as the base's |
| The `events-*` sets, plain and with the events oracle | 8 SAME |
| `own-base` | 15 SAME, 8 DIFFERENT: the same cases as the events round's head |

At step 2, one of two runs of the observers' cancel case was DIFFERENT (the head stopped at 87 photos and 12 cancelled, the base ran all 99), with 0 rule problems. The cancel case stops at 700 ms, and where it stops varies in both builds (known since the one-place round); both of the head's runs were SAME.

## Lines of product code

Over `src/`, without tests, docs, `build-aux`, the benchmark-only sources (`BenchCounters.vala`, `BenchmarkImport.vala`: `benchmark_sources` in `src/meson.build`) and the `#if BENCHMARK` blocks (measured, a scratch script `loc.py`, as in the events round).

| Step | Code | Comment | Blank |
|---|---|---|---|
| 1 | 0 | 0 | 0 |
| 2 | +27 | | |
| 3 | +24 | | |
| 4 | 0 | 0 | 0 |
| In all, against `eb2ca6fb` | +51 | +22 | +14 |

By file: `DatabaseTable.vala` +29 code (the kept statements, `statement_of()`), `ImportCommit.vala` +15 (the tick's transaction and its end), `ImportPipeline.vala` +14 (the tick-end callback), `BatchImport.vala` +2; `Video.vala` −4, `VideoTable.vala` −2, `EventTable.vala` −2, `PhotoTable.vala` −1 (the error rule and the kept statements).

**Comment density** (`comment-density.py --import`, measured): 0.17 comment lines a code line (657 of 3,850), the same as the events round's 0.17. The highest in one file is 0.32 (`BatchImportJob.vala`, `ImportIndex.vala`); `DatabaseTable.vala` is 0.10.

## The containers

`magictcg_api` and `magictcg_postgres` were paused at 2026-12-06 21:45:25, before the first measurement of the round, and unpaused at 2026-12-07 00:12:26, after the last speed run. `hindsight` was left running. Nothing else was done to them.

## The cost of the checks

Measured from the start times that the scripts print.

| What | Wall time |
|---|---|
| Step 2's checks (matrix, crash checks, camera, observers, crash series, P8 ×3) | 14 min |
| Step 3's checks (matrix, crash checks, camera, P8 ×3) | 10 min |
| Step 4's settings (P8 12,000 and `jpeg24`, 30 runs each; snapshot; start-up 15 runs), and the start-up again with the fixed field | 21 min + 2 min |
| The head: build (cached) and unit tests | 1 min |
| The head: the full set (matrix and extras 14.5 min, events sets and oracle 1 min, observers, camera and hide 3 min, streamed 6.5 min, crash series 3 min, `own-base` 5 min) | 34 min |
| The head: speed (P8 3,000 ×10 4 min, P8 12,000 ×10 6 min, `jpeg24` ×8 5 min, the other cases ×3 5 min), the write split 1.5 min, the profile 1 min | 23 min |
| The other cases to 8 runs, and two of them to 16 | 7.5 min + 5.5 min |

## The definition of done, item by item

| Item | Where it is shown | Status |
|---|---|---|
| 1. Steps 1 to 5 done, or stopped at an owner decision | "The steps" | steps 1 to 5 done; WAL is out by the owner's decision; which setting goes into the product is the owner's; step 2's "faster in a first 3 runs" at P8 12,000 was not met (item 4) |
| 2. `meson test` passes | "The checks" | 29 of 29 |
| 3. Every check passes, or its differences are the ones decided | "The checks" | all pass; `own-base` gives the events round's 15 SAME and 8 DIFFERENT |
| 4. Faster where the rows were the cost, not slower anywhere | "Speed against the base", "What to target next" | met as amended by the owner (2026-12-07; the goal, `ce6f3664`): at P8 12,000 the main thread's time per file is 15% lower (p < 0.0001) and the files/s are not lower (+0.7%, p 0.25). The goal as first written, files/s faster at P8 12,000, was not met, because the import is bound by the workers' CPU there (measured); met at P8 3,000 (+2.2%, p < 0.0001); not slower anywhere (no case lower at its last count); the main thread 15% to 33% less in every case. Accepted by the owner (2026-12-07): the rows' cost is gone, and P8 12,000 is bound by the workers' CPU |
| 5. One commit a tick; under 0.1 prepared a file; the bytes before and after | "Before and after" | about 366 commits; 0.0008 a file; database and journal 1,114 → 436 MB under `strace` |
| 6. A profile of P8 12,000 at the head, with what to target next | "What to target next" | done |
| 7. The report | this file | done |

## Not done, or not checked

- Peak memory rose 30 to 55 MB at P8 12,000 and `jpeg24`; the cause is not found (see "Speed against the base").
- At P8 12,000 the files/s are not shown to be higher (+0.7%, p 0.25); at P8 3,000 they are (+2.2%). Why P8 3,000 gains and P8 12,000 does not is a guess: in the short import, the end, where the main thread commits the last files with the workers idle, is a larger share.
- The main thread's caller of the metadata's free is not in the profile (the stacks stop at `gexiv2_metadata_finalize`); that it is the analysis' metadata is read from the code.
- No setting of step 4 was measured with more than 5 runs; PERSIST's +2.0% (p 0.095) would need more to say.
- WAL's backup and restore were read, not tried.
- The tick's transaction was not tried with a real `SQLITE_FULL` in the middle of a tick (the bug runs' full disk stops at a file write, before the row).
- A user's edit during an import was not tried; that it cannot join the tick's transaction is read (a tick is one callback).
- The kept statements (about 10) stay prepared for the whole program; their memory was not measured.
