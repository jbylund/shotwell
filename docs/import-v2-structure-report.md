# The v2 import made simple to reason about and to test: report (2026-12-03)

The report of the round of `import-v2-structure-goal.md`, on `joe/import-v2-structure` (made from `joe/import-v2-simplify` at `f88ba7ee`, fork PR #73). Every claim says where it comes from: a command, a count, or a reading of the code. The baseline build is `struct-base`: `f88ba7ee` with the harness H1 (`63824b8d`, which changes only the benchmark and the bench scripts), built with `shotwell-bench:p8`. `meson test` gave 21 of 21 for it.

## How the round ended

The owner closed the round on 2026-12-03 as it stands: items 1 to 5 and 8 done, item 6 stopped (nothing to change), item 7 reverted at the owner's decision (`import-v2-staging-attempt.md`). Item 7's invariants (no staging left after a cancel; a start after a crash deletes the staging) cannot hold for code that was not kept; the journal check of `invariants.py` and `crash-check.sh` stand in for them, and pass. The next round: a counter that gives a worker the id of the row (the thumbnails written in `write()`, no `ThumbnailWriterJob`), then camera downloads named and written like copies (no claimed state).

## The items

| # | Item | State | Commit |
|---|---|---|---|
| H1 | Per-file results compared | **Done** | `63824b8d` |
| 1 | Delete what nothing uses | **Done** | `33afd4c5` |
| 2 | Test hooks only in benchmark builds | **Done** | `5e0208ca` |
| 3 | An analysis is one of a few cases | **Done** | `0fac77bc` |
| 4 | The committer's decision is a function, with unit tests | **Done** | `15672150` |
| 5 | One record of what the import made for a file, and one undo | **Done** | `b09265b7` |
| 6 | The worker decides which development a RAW file shows | **Stopped**: nothing to change (below) | none |
| 7 | Stage, then name and register | **Built, measured, and reverted at the owner's decision**: over the main-thread limit (below) | kept on `joe/import-v2-staging-attempt` |
| 8 | The comment and the report | **Done** | `7450fdb3`, this file |
| | Written files stay blacklisted until the photo is in the collections (found by item 7) | **Done** | `5c5254a4` |
| | A journal of what an import writes, cleaned up after a killed process | **Done** | `47c63e04` |
| | A start-up after a killed import (harness) | **Done** | `4c77d329` |

### H1. Per-file results (`63824b8d`)

The benchmark's JSON has a `per_file` list: for each result of the manifest, its identifiers, its file, its result, what it duplicates and its message, with the paths of the run written as `SRC` and `LIB`. `equiv-matrix.sh` compares the two lists, sorted (the successes are reported in the order their thumbnails were written, which is not the order of the files), as well as the counts it compared before.

The goal said the matrix compared none of the report; that was not quite right (read from the code): it compared the count of each result, and the reason of each failure by file name, printed only when the benchmark exits with an error. It did not compare which file got which result, its identifiers, or what it duplicates.

Stable (measured): `struct-base` against itself, the 17 default cases: the per-file results are the same in 17 of 17. The library differed in one case: `real3k` with lazy jobs, 7 photos whose thumbnails were made again (the counters `library_photo_generate_thumbnails` and `thumbnail_import_from_source` say 7 in that run, 2 in another). That is the LibraryMonitor race of #73, which this round did not fix (see item 7).

### 1. Delete what nothing uses (`33afd4c5`)

Greps first (the commit message has them): nothing in the import calls `abort()` on `ReorderBuffer` or `BoundedQueue`, so their failure state and every `catch` in the pipeline's loops that only an abort could reach were unreachable; the window of `ReorderBuffer.put()` and `skip()` had no user since the dispatcher keeps the window; `get_next()` and `ImportPipeline.take_outcome_until()` had none at all. All deleted; `put()`, `take()` and `wait_for_room()` no longer throw; `take()` is `take_until()` with no deadline. A sequence number that arrives twice or late, and a put on a closed queue, are mistakes of the caller and assert; their tests run in a subprocess and expect the process to fail (`Test.trap_subprocess()`).

`report_failure()` tested a local that was always true where it was tested. Its comment said `fatal_error` is signalled only once; read from the code, it is signalled each time a failure that stops the import is reported, and still is (not changed).

Net: −212 lines of product code.

### 2. Test hooks only in benchmark builds (`5e0208ca`)

`SHOTWELL_FAIL_EVERY` and `SHOTWELL_SKIP_EVERY` are under `#if BENCHMARK` in `LibraryImportStages.analyze()`. A wrapping stage in `BenchmarkImport.vala` was not used: the hooks sit after the checks of the name and before the duplicate check, which records the hash of the file, so a wrapper around the whole `analyze()` would change which file is the duplicate of which. Checked: a `--no-benchmark` build has no reference to either variable in its generated C; a benchmark build has them in `LibraryImportStages.c`.

### 3. An analysis is one of five kinds (`0fac77bc`)

`ImportAnalysis` has a kind (refused by its name, refused, skipped, photo, video) and a constructor for each. `process_outcome()` no longer tests two flags at once. A video that was written and could not be made ready becomes `REFUSED`, with its copy as the file the report names, as `write_result` did. It is not thrown, as the goal proposed: the pipeline drops the analysis of a `write()` that throws, and the report names the copy, which only the analysis has.

### 4. The committer's decision is a function (`15672150`)

`ImportDecision.decide()` makes the decision from what the workers made of the file (`ImportCase`) and from what the library has (`ImportLibraryView`); `BatchImport.apply()` does what it says. The order of the rules is the one of `process_outcome()`, and is written at `decide()`. `ImportDecision.vala` uses no type of the rest of Shotwell but `ImportResult` and `ContentHashes`, so `import-decision-test` gives it a library of its own: a table of 30 rows, one for each rule and for their order. Two rows keep behaviour that looks odd but is what the code did (read from the code): a photo in the trash whose master is the file is brought back as it is when duplicates are not taken out of the trash, and the first file with given contents is noted for the import even if it is then refused. A wrong row makes the test fail (checked once with a row changed on purpose).

`BatchImport.vala` builds a `BatchImportResult` in 3 places (was 12) and counts a file as done in 2 (`file_failed()`, `file_imported()`; was 9).

Main thread (measured, `real3k` and P8, 3 runs interleaved with `struct-base`, load 6 to 15): the probe of `process_outcome()`, which holds `decide()` and `apply()`, has the same median, 177 µs per file in both builds (runs 177, 196, 152 against 177, 186, 175). The total per file was 0.287 against 0.260 ms on `real3k`: the difference is in `display_imported_timer` and `flush_ready_sources`, which this item does not touch, and the runs overlap. P8: 0.632 against 0.649 ms per file.

### 5. One record, one undo (`b09265b7`)

Each request has an `ImportMadeFiles`: the download adds the names it claims, `write()` adds the copies it writes and the development, and `apply()` undoes the record for every file that is not imported, before it reports it; the thumbnail writer's failure and cancel undo it too. What the import did not make is never in the record. `import-made-files-test` checks in a temporary folder that a record undoes what it has, in the reverse order, and nothing else.

This also undoes what three of the old ways left (read from the code; no matrix case reaches them): copies made before a `write()` that then threw; the download of a video that could not be made ready; and, when the thumbnails of a photo could not be written, the user's own file if it was in the library directory and `copy_to_library` was set (`delete_copies()` tested `copy_to_library`, not whether a copy was made).

The type registration check of #73 stopped the first build of this item: `ImportMadeFiles` was registered on the listing thread. It is in `TypeRegistration` now (with its private class, through `register_types()`).

Main thread (measured, as in item 4): `real3k` 0.269 against 0.266 ms per file, 621 against 573 files/s; P8 0.650 against 0.643 ms per file, 1,681 against 1,612 files/s.

### 6. The worker decides the development: stopped

Read from the code: the worker already uses the main thread's rule. `Photo.prepare_raw_development_for_import()` makes the choice that `import_ready()` makes and then the one `set_raw_developer()` makes (`EMBEDDED` becomes `CAMERA` when the photo has a camera JPEG). `regenerate_thumbnails` is a fallback for what only the main thread finds out: whether it can read a camera JPEG that the worker could not (`add_backing_photo_for_development()` reads it from its file), whether `set_raw_developer()` uses the development the worker made, and the orientation of the photo after it. Measured: `struct-base` made thumbnails again 0 times in `raw600`, `rawjpeg600` and `s1-n99-pairs` with each of the developers `CAMERA`, `EMBEDDED` and `SHOTWELL`. Deleting the fallback would leave wrong thumbnails in those cases, so, by the goal, the item stops here.

Seen on the way: with `SHOTWELL`, two runs of the same build give developments of different sizes (3,643,240 against 3,643,253 bytes for one photo; the thumbnails agree to 0.08 of 255). Those cases cannot be SAME byte for byte; the matrix reports them as different whatever the build.

### 7. Stage, then name and register: reverted

What was built (`joe/import-v2-staging-attempt`, 4 commits on top of item 5): the workers wrote the copy, the camera JPEG, the development and the thumbnails into hidden staging folders; the main thread gave each its final name in file order with `link()` (falling back to `renameat2(RENAME_NOREPLACE)`, then to the old claim), made the row, and renamed the thumbnails to the row's id. The thumbnail writer and the claim state of a download were gone, and staging left by a killed process was deleted at start-up.

What it showed (measured):

- **Equivalence**: the default matrix differed only in the expected ways: `_embedded.jpg` leftovers that only the baseline had (below), staging paths in the reports of files that failed after they were written, and in `collide` the numbering in file order. 5 runs of `collide` gave one list of names. The crash check: 30 and 43 staged files after a kill, all deleted at the next start and none imported, invariants without problems. The camera (`cam2-import.sh`, 14 runs): 11 with 0 differences, not slower.
- **The LibraryMonitor race was not fixed by it**: the monitor warned "Unknown file … could be matched" 24 times a run in both builds. The row existed when the file appeared, but the monitor looks in the collections, which have the photo only at `flush_ready_sources()`. Keeping the names blacklisted until then (`2be2ec4d` on that branch) took the lazy `real3k` case to 0 regenerations in 3 runs (the baseline had 4 in one), and the camera's warnings to 16 against 29, with 2 of 14 runs still different.
- **The main thread, over the limit**: `real3k` +225 µs per file (0.519 against 0.264 ms; 565 against 592 files/s), `raw600` +114 µs, `rawjpeg600` +87 µs, P8 +184 µs (0.827 against 0.643 ms; 1,355 against 1,612 files/s, −16%). Probes: placing the staged files 65 to 85 µs per file, renaming the three thumbnails 86 to 113 µs, and about 50 µs not traced. The microbenchmark had measured about 30 µs for the same calls on an idle disk (`docs/import-measurements/rename-2026-12-02/`); during an import the workers write about 3 GB/s to the same file system, and each metadata call waits on the ext4 journal (a guess from the probes, not measured apart).

The owner chose to revert it (2026-12-03). The branch keeps it; `import-v2-staging-attempt.md` describes it, what it found, and what a second try would need.

What it found that stays true of the code as it is (read from the code and measured on the baseline):

- `RawDeveloper.develop()` with `EMBEDDED` can claim the name of the development (creating the file empty) and then fail before it writes the image; it returns no row and the empty file stays next to the RAW file: the "known unreferenced developments" that `invariants.py` accepts (109 in `raw600`). The DNG files of `s1-n99` do it.
- The LibraryMonitor race of #73 is about the collections, not the files: names written into the library must stay blacklisted until `flush_ready_sources()` hands the photos over.
- Collisions of names are numbered in the order the workers finish, not in the order of the files (`collide`, below).

### 8. The comment and this report (`7450fdb3`)

The comment at the top of `ImportPipeline.vala` follows one file of a folder import from its item to its row (the reader, the worker's analysis and writes, `decide()` and `apply()`), or to the undo of its record, and names the two Workers jobs that are left (the listing, and the thumbnails after the row).

### Written files stay blacklisted until the photo is in the collections (`5c5254a4`)

Found by item 7's attempt, and true of this code too: the LibraryMonitor looks for a file in the collections of the library, and the import adds a photo to them only when `flush_ready_sources()` hands it over, after its thumbnails. The copies and the downloads were taken off the blacklist as soon as they were written, so the monitor could take one for an unknown file and give it to a photo, which then made its thumbnails again. Now `write_bytes()`, `write_claimed()` and the import's `duplicate()` leave the name blacklisted, the request keeps the files it wrote, and they are taken off when the photos are in the collections, or when the file is not imported after all.

Measured: `real3k` with lazy jobs, 5 runs against `struct-base`: this build made thumbnails again 0 times in all 5 (and 1 photo in 1 later run of the final build, so the race is narrowed, not closed); `struct-base` made them again in 2 of its 5 runs (6 and 3 photos), and those two are the runs the matrix called DIFFERENT. The camera: the monitor still logs its "Unknown file … could be matched" warnings (27 and 24 in one run of each build); each build against itself gave 0 differences in 6 of 6 runs; against each other, 4 of 10 runs differed by 3 to 6 thumbnails, and in the one run examined (`camwho`, run 3) it was `struct-base` whose thumbnail of the photo was written after all the import's thumbnails (made again), and this build's was written with the others. Where the camera's warnings come from now was not traced.

### A journal of what an import writes (`47c63e04`)

`crash-check.sh` showed that a killed import leaves the copies it had written in the library without rows (75 files in `rawjpeg600` killed after 1.5 s, 62 in `real3k` after 0.7 s); the start after it imported none of them, but they stayed. Each import now appends the name of every file it writes into the library to a journal in the data directory (`ImportJournal`), from the workers, as soon as the name is claimed and before the bytes are written (the record of the request tells it; `write_bytes()` and `duplicate()` report the claimed name). The journal is deleted when the import ends. At start-up, once the photos and the videos are loaded and before the LibraryMonitor starts, a journal that is left is read: a file it names that no photo or video has is deleted, with the temporary file of `FileUtils.set_data()` next to it and the developments named after it.

Measured (`crash-check.sh`, build `struct-final4`): killed after 1.5 s and 3 s (`rawjpeg600`) and after 0.7 s and 1.5 s (`real3k`), 4 of 4: the start after the kill deleted what was not registered (for example 446 files and 392 rows before the start in `real3k` at 0.7 s, 392 files after), added no row, and `invariants.py` found no problem. A first version missed the temporary files of `set_data()` (one was left in 3 of 4 kills).

It is +194 lines of product code, most of it `ImportJournal.vala`; it does not write the thumbnails into the journal (they are written after the row, as before).

### Harnesses added

- **H1** (above).
- **`collide`**, a corpus set: five photos of one date under two names in three folders, made from hard links to `real3k` photos.
- **`empty`**, a corpus set with no files, for a start that imports nothing.
- **`crash-check.sh`** (`4c77d329`): `SHOTWELL_BENCHMARK_KILL_AFTER_MS` kills the process during an import; `run-in-container.sh` can open a kept run again (`REUSE_RUN_DIR`) with the library monitor on (`RUNTIME_MONITORING=1`); the script checks that the start after the kill adds no row and that the library has no file without a row.

## The gates of the round (final HEAD, build `struct-final4`)

- **Unit tests**: 23 of 23 (`build.sh --test`), with the new `import-decision-test` and `import-made-files-test`; `reorder-buffer-test` and `bounded-queue-test` changed with item 1.
- **Equivalence** (`equiv-matrix.sh --baseline struct-base struct-final4`, `THUMBNAIL_TOLERANCE=8`, with H1): **17 of 17** default cases SAME. The lazy `real3k` case still differs when the baseline's run hits its race (2 of 5 runs of `struct-final2`, and once for `struct-final3`, with 6, 3 and 9 photos made again by `struct-base`). This code made thumbnails again for 1 photo in 1 of its 7 lazy runs counted: the blacklist fix narrows the race, and does not close it. Before the blacklist fix (build `struct-final`) the extra cases were all SAME: `collide`, `s1-n99-pairs`, `raw600` and `rawjpeg600` with `RAW_DEVELOPER=EMBEDDED`, `formats-good`, `videos`.
- **Invariants** (`equiv-matrix.sh --invariants struct-final4`): 13 of 13 hold, 7 of them cancelled imports. `invariants.py` also checks now that no journal of an import is left (`1e48c52d`): an import that ends, finished or cancelled, deletes its journal. Checked both ways: a killed import leaves its journal, and `invariants.py` reports it (with the 18 copies without rows that the next start deletes). This takes the place of item 7's cancel invariant (no staging left after a cancel); the crash check below takes the place of its start-up invariant.
- **A killed import** (`crash-check.sh`, `struct-final4`): 4 of 4 kills pass (above).
- **The camera** (`cam2-import.sh`, gPhoto's `disk:` camera, 99 RAW+JPEG pairs, built by `cam2-build.sh` with `cam2-import.patch` from `f88ba7ee` and from the final HEAD, the order alternated): 4 of 4 runs with 0 differences. With the blacklist fix and without the journal (`cam-final2`): each build against itself 6 of 6 with 0 differences; against each other 4 of 10 runs differed by 3 to 6 thumbnails, and in the run examined it was `struct-base` whose thumbnail was made again. The monitor's "Unknown file … could be matched" warnings are still logged, in both builds; where they come from now was not traced.
- **Collisions**: 5 runs of `collide` (`struct-final`) gave one list of names. That does not show that the numbering follows the file order: the baseline numbered them in another order once (during item 7's checks), as the workers finished.
- **Speed and the main thread** (`struct-base` against `struct-final4`, interleaved, 3 runs, medians, load 7 to 11):

| Case | Files/s (runs) | Main thread, ms per file (runs at P8) | Bytes read per corpus byte |
|---|---|---|---|
| `real3k` | 570 (551 to 617) against 572 (551 to 574) | 0.283 against 0.268 | 1.000, 1.000 |
| `raw600` | 107.4 (78 to 112) against 116.3 (114 to 116) | 1.082 against 1.030 | 1.094, 1.094 |
| `rawjpeg600` | 232.5 (219 to 240) against 235.5 (191 to 238) | 1.494 against 1.639 | 1.085, 1.085 |
| P8 (3,000 into 100,000) | 1,568 (1,480 to 1,606) against 1,595 (1,556 to 1,602) | 0.621 (0.608 to 0.687) against 0.659 (0.593 to 0.667) | |

The runs of the two builds overlap in every case: not slower beyond the spread of the runs. The load was higher than in the earlier runs (7 to 11), and so is the spread.

## What is there now

| What | At `f88ba7ee` | Now |
|---|---|---|
| Concurrency models a file goes through | 2 (the pipeline, then `ThumbnailWriterJob` on `import_workers`) | 2, unchanged (item 7 reverted) |
| Ways to undo what the import made | 5, from 20 call sites, chosen by 4 flags | 1 record (`ImportMadeFiles.undo()`), undone from 4 places: `apply()`, `not_imported()`, the thumbnail writer's failure and cancel; plus `import_failed()` for a row that exists, and `delete_if_unused()` of a development the photo did not use, both as before |
| Flags for how a file is written | 4 (`copy_to_library`, `in_memory`, `written`, `is_copied()`) | 3 (`copy_to_library`, `in_memory`, `copies_file()`): `written` is gone, and none of them decides what is undone |
| Flags of an analysis | 6 | 1 kind |
| `new BatchImportResult` in `BatchImport.vala` | 12 | 3 |
| Calls of `file_import_complete()` | 9 | 2 |
| Download bytes carried twice | in the request and in the item | unchanged |
| Unused pipeline features | `put()`'s window, `skip()`, `abort()`, `get_next()`, `take_outcome_until()` | none |
| Test hooks in normal builds | 2 | 0 |
| Unit tests of the committer | 0 | `import-decision-test` (30 rows), `import-made-files-test` (2) |
| Where a name in the library is chosen | folder copies on the workers, camera on the dispatcher | unchanged |

**Lines** (`git diff --shortstat f88ba7ee..HEAD`, product code: without tests, docs, `build-aux` and the benchmark-only `BenchmarkImport.vala` and `BenchCounters.vala`): 14 files, +1094 −742, **+352** net: +230 of code, +90 of comments, +32 blank. By commit: item 1 −212, item 2 +8, item 3 +38, item 4 +284 (the decision and its view of the library: `ImportDecision.vala` is 294 lines, 63 of them comments), item 5 0, item 8 +11, the blacklist fix +29, the journal +194. Tests: +551 −300.

## Not done, or not checked

- **Item 7**, reverted (above): the import still uses two concurrency models for a file, a camera download still claims its names before it is written, and collisions are numbered in the order the workers finish. The LibraryMonitor race is narrowed (above: 1 photo made again in 7 lazy runs, against 18 photos in 3 of the baseline's 7) and not closed; the camera's warnings are still logged, and not traced.
- **Item 6**: nothing to change without the owner accepting wrong thumbnails in the cases above.
- **Reports of files that are not imported**: the owner would expect a file that is not imported to be reported by its source, not by a name in the library that the import gave it and then deleted (a video that could not be made ready, a photo whose thumbnails could not be written, a failed camera download). The owner decided (2026-12-03): a change of its own, later; not in this round.
- **Cancel**: unchanged, by the owner's decision (2026-12-03). Photos whose rows exist when the user cancels are removed if their thumbnail jobs had not run yet; which those are depends on timing (it would not, once the workers write the thumbnails). A rollback of the whole import was discussed and not chosen.
- The download's bytes are still carried in the request and then in the item.
- The `_embedded.jpg` leftovers of `RawDeveloper.develop()` (item 7, above): not fixed.
- **The ids of the rows before the row** (`import-v2-staging-attempt.md`, "If you try again"): a counter that gives a worker the id of the row, so that the thumbnails are written under their final names in `write()` and the `ThumbnailWriterJob` stage goes. Not done; the next step for one concurrency model, with nothing on the main thread.
- Not checked in this state: a real camera over USB (only the gPhoto `disk:` camera, and only on the reverted item 7 builds), a library on a network file system.
