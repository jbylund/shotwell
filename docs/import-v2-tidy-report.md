# Report: the import's bugs, thumbnails by one path, and one index of the library's contents

The goal is `import-v2-tidy-goal.md`. The branch is `joe/import-v2-tidy`, from `joe/import-v2-commit` at `9b049ee2`; the goal is `ce55bb16`. Every claim says whether it was measured, read from the code, or is a guess.

## In short

- The three bugs are fixed, with tests for bugs 1 and 2; bug 2 is option C, revive in place. A leak that the fix added was found by the new re-import invariants and fixed (`3e22a53c`).
- Thumbnails are made by one path: 2 makers on the workers and the commit's safety net, one rule for sizes, format, encoder and glycin loader; no thumbnail moved (0.00 of 255).
- The library's contents are one in-memory index (`LibraryIndex`, kept by `LibraryContents`). The camera page with Hide imported makes no library query: 608,000 queries and 5.4 s of main thread in one 2,000-item import before, 3,429 index lookups and 0.02 to 0.04 s after.
- The checks at the head (`01cca2a1`) are as at every step: 28 SAME, 20 invariants HOLD, 5 of 5 crash checks, the observers' record as `tidy-base`'s, the camera check 0 differences in 8 runs, `own-base` only the owners round's differences.
- **For the owner to decide:** P8 is slower than `tidy-base`: 4.8% fewer files a second and 91 ms more main thread. About 40 ms of it is the first build of the index, at the start of the first import; the rest moves between sets of runs, and step 3 against the head directly differs by 45 ms (p 0.13) and 1.1% files/s (p 0.51). The choices are under "P8". `real3k`'s main thread is also higher from step 3 on (its files/s is not), cause not looked for.
- One premise of the goal was wrong: XXH3 here is 128 bits, so the index keeps two `uint64` a hash, and is larger than the goal expected.

## Where it started

- The baseline build `tidy-base` (`ce55bb16`, image `shotwell-bench:p8`) passed `build.sh --test` with 24 of 24 (measured), before any change.
- The measures of "What is there now" are in "The measures, before and after".

## One premise of the goal was wrong: XXH3 here is 128 bits

The goal says "XXH3 is 64 bits: keep it as a `uint64`". Shotwell's XXH3 is XXH3-128: it is stored as 32 hex digits (read from the code: `ContentHash`, and every `xxh3` column at P8). Half of it in a `uint64` would not be exact, and the owner asked for an exact set. So the index keeps two `uint64` for each hash:

- `Hash128Table`, an open-addressing multiset, 24 bytes a slot (two halves and a tag), at most 70% full;
- `LibraryContentsSnapshot`, for the workers: a copy of the contents table's hashes in the table's places, 16 bytes a place, with a bit for each place that is used (`01cca2a1`; before it, a sorted array of 16 bytes a hash).

For a million photos the contents table is about 50 MB (read from the code: 2^21 slots at 24 bytes), the thumbnail table as much, and the snapshot about 34 MB (2^21 places at 16 bytes), not the 8 to 16 MB the goal had in mind. The base kept the same million as a `Gee.HashSet<string>` of hex, for each import. The measures at 100,000 photos are under step 4.

## The checks of each step

As in the commit round, against `tidy-base`, at `THUMBNAIL_TOLERANCE=8` (the scratchpad's `checks.sh`):
- the default matrix (23 cases), `collide-pairs` plain and lazy, and the SHOTWELL developer cases with `OMP_NUM_THREADS=1` (`raw600`, `rawjpeg600`, `s1-n99-pairs`);
- the invariant cases: 17, and from step 2b on 20 (the three re-import cases were added during the round, see step 1);
- the crash checks (5);
- the observers' record, 2 runs of each of 4 cases, against `tidy-base`'s;
- the camera check (`cam2-import.sh`, 6 runs with the order turned and 2 self runs) after steps 1, 3 and 4.

`videos` plain and lazy is in the invariant cases only (as in the commit round); the matrix does not compare it.

The results, all measured:

| Commit | Matrix and extra cases | Invariants | Crash | Observers' record |
|---|---|---|---|---|
| bug 1 `6f81d5db` | 28 SAME | 17 HOLD | 5 of 5 | as tidy-base (see below) |
| bug 3 `9a69574d` | 28 SAME | 17 HOLD | 5 of 5 | as tidy-base |
| bug 2 `0508f8e9` | 28 SAME | 17 HOLD | 5 of 5 | as tidy-base |
| 2a `0cbb58f5` | 28 SAME | 17 HOLD | 5 of 5 | as tidy-base |
| 2b `a5eccc66` | 28 SAME | 18 HOLD, 2 BROKEN | 5 of 5 | as tidy-base |
| 2c `bdc797a9` | 28 SAME | 18 HOLD, 2 BROKEN | 5 of 5 | as tidy-base |
| 3a `5ba2e030` | 28 SAME | 18 HOLD, 2 BROKEN | 5 of 5 | as tidy-base |
| 3b `32b48117` | 28 SAME | 18 HOLD, 2 BROKEN | 5 of 5 | as tidy-base |
| 3c `07a4086c` | 28 SAME | 18 HOLD, 2 BROKEN | 5 of 5 | as tidy-base |
| 4a `0b8bc49c` | 28 SAME | 18 HOLD, 2 BROKEN | 5 of 5 | as tidy-base |
| 4b `eea6b023` | 28 SAME | 18 HOLD, 2 BROKEN | 5 of 5 | as tidy-base |
| fix `3e22a53c`, with `f8e729c9` and `01cca2a1` (checked at `01cca2a1`) | 28 SAME | 20 HOLD | 5 of 5 | as tidy-base |

The fix `3e22a53c` was not checked by itself: its checks were stopped for the change of the snapshot (`01cca2a1`), and the round's head was checked in its place. In every case of the matrix at `01cca2a1`, the thumbnails are within 0.00 of `tidy-base`'s (the matrix's "thumbnails within ... of 255").

The 2 BROKEN are the plain and lazy re-import cases, from 2b on (when they were added) to 4b: the development files that the bug 2 fix left, which `3e22a53c` takes away (step 1). They would be BROKEN at `0508f8e9` too; they were not run there.

The observers' record: `n99` and `n99fail` are SAME in every run; there are 0 rule problems in every run. Two things differ that depend on timing, at every commit including runs of the bug commits:
- `cancel` (the import is cancelled after a time): how many files were imported before the cancel.
- `pairsfail`: "progress totals: A 1, B 0". `BatchImport.report_progress()` signals progress at most once in 250 ms; this import is fast enough that some runs send no progress signal at all (tidy-base sent one in both of its runs, the builds in 0 to 2 of 2). When it is sent, its total is the same (2,828,275,945 bytes).

The camera check: 0 differences in all 8 runs, after step 1 (`cam-tidy-c2`, at `0508f8e9` with the three bugs fixed), after step 3 (`cam-tidy-c3`, `07a4086c`) and after step 4 (`cam-tidy-c4`, `eea6b023`); at the head (`cam-tidy-c4d`, `01cca2a1`): 0 differences in all 8 runs too.

## Step 0: measures and the tests of the bugs (`7a8d0c45`, benchmark-only)

**What changed** (benchmark-only: `BenchCounters.vala`, `BenchmarkImport.vala`, `#if BENCHMARK` lines in `LibraryImportView.vala`, `docs/camera-repro`):
- `SHOTWELL_BENCHMARK_CANCEL_BEFORE_LISTING=1` cancels an import before its listing runs (bug 1).
- `SHOTWELL_BENCHMARK_REIMPORT=1` imports the files, puts the photos in four states (in the trash; in the trash with the file deleted; the file deleted and offline; as they are), and imports the same files again. The result has the library's state: how many masters exist, and how many are in the library's folder (bug 2).
- `SHOTWELL_BENCHMARK_DEADLINE_MS` ends an import that does not complete.
- The result has the index's entries, its read time and the RSS it added.
- `cam2-hide-measure.patch` counts "Hide imported"'s tests and times the page's refreshes.

**The tests of the bugs, on `tidy-base`** (measured; scratchpad `bugtests.sh`, at the build `tidy-0`, `7a8d0c45`):
- Bug 1: the cancelled import does not complete: no result, Shotwell ends by the deadline (exit 3, 90 s).
- Bug 2: after the re-import, 24 of 99 photos have their master in the library's folder, in each of the three cases (plain, lazy, RAW+JPEG pairs): the 75 others point at the source folder (the files that were imported again), and none was written.
- Bug 3: no run can show it. The handler that deleted the files a second time logged nothing when the file was not there, which it never was (the core had undone it). The check is read from the code: the handler and `ImportMadeFiles`' tolerance for it are gone (grep), and the camera check passes.

**The cost of "Hide imported"** (measured, scratchpad `hide.sh`, the camera stand-in of 2,000 JPEGs, an empty library, 3 runs with it on and 3 off): 18,000 tests, 0.6 to 2.3 ms in all, 7 refreshes. This was not a measure of the cost: the stand-in's JPEGs have no EXIF thumbnail, so no item has a preview hash, the filter makes no query by thumbnail, and the library was empty. The measure of the cost was made again at step 4, on a card with thumbnails and a library that has half of them (step 4). The goal's estimate (1 to 3 queries a camera item, about 800,000 in one import) is about what that measure gives on `tidy-base`: 608,000.

**The index at P8** (measured, 1 run, scratchpad `p8-index2`): 100,000 entries, read in 12 ms, 4 MB of RSS added, peak RSS 981 MB. A first measure gave 300 entries: the seed (`seed-library.py`) gave every seeded photo the sample row's XXH3, so the library had 300 different contents. The seed gives each photo its own XXH3 and thumbnail XXH3 since `f2537dc6`, before any P8 run of steps 3 and 4.

## Step 1: the three bugs

### Bug 1: a listing cancelled before it ran (`6f81d5db`)

A job that `Workers` cancels before it runs has its callback called with no list. `ImportListJob.on_listed` now gives an empty list for it, so every job fails with `USER_ABORT` and the import completes. 3 lines (read from the code).

Test (measured): the cancelled import completes, with 0 imported and no failure reported in the result's counts (tidy-base gave no result). Checks: as above.

### Bug 3: the camera page deleted a failed import's files a second time (`9a69574d`)

The page's `import_job_failed` handler and `on_import_job_failed()` are gone, and with them the tolerance in `ImportMadeFiles.undo()` that was there only for it. 15 lines less (measured).

Test: read from the code (see step 0). The camera check: 0 differences in 8 runs.

### Bug 2: revive in place (`0508f8e9`, with `3e22a53c`)

The owner's option C. `ImportIndex` knows the master file of each photo and video that can be brought back; its contents are a duplicate for the workers only while that file is on the disk, so a copy is written when it is gone. `decide()` revives in place (`ImportDecision.in_place`) when the file is copied and the old master is there; `apply()` then undoes everything written and the photo keeps its own file. When the old master is gone, the copy is the master. A folder import that links is as it was. Edits are removed on a revive, as before.

Test (measured): after the re-import, 99 of 99 masters exist and are in the library's folder, in each of the three cases; nothing is in the trash or offline. New rows in `testImportDecision`, `testImportIndex` and `testImportMadeFiles`.

**A leak that this fix added, found and fixed in the round (`3e22a53c`).** The invariants of the re-import case (added to the invariant cases in `3708d0ec`) found 18 files in the library that no row names (10 lazy): empty `..._DNG_embedded_1.jpg` files next to the iPhone 12 Pro and Pixel 7 Pro DNG files. `RawDeveloper.develop()` claims a development's name (an empty file) before it writes the image, and returns no row when the image cannot be written, which it cannot for these DNG files' embedded previews. The undo step of a development deleted it only by its row, so the empty file stayed.
- An imported photo keeps that empty file at `tidy-base`, as upstream does (the invariants' "known unreferenced developments", 18 in these cases; read from the code and measured). That is not changed.
- What `0508f8e9` added is a RAW file written again (a copy, its old file gone) and then undone, whose development took the name `..._1.jpg` because the first import's empty file was there.
- The fix: the record has the development's file from its name on (`ImportMadeFiles.add()` as the claim's callback), so `undo()` deletes it with the other files. Its undo step, `add_undo()` and `note()` had no other use, and went: `ImportMadeFiles` is a list of files (112 to 82 lines).
- Measured: the three re-import cases HOLD at `3e22a53c`, with 198 files in the library, as many as after the first import; `tidy-base` HOLDs them too (its masters are outside the library, which the invariants do not test). `/import-made-files/claimed` is a new test.

## Step 2: the history comments, and the small copies

`0cbb58f5` (comments only), `a5eccc66` (the unused API), `bdc797a9` (the small copies). No change to what an import gives: the checks are SAME (above).

- **History comments** (grep for "used to", "the old ", "as before", "always did", "no longer", "it replaces", "what ... reported", "previously" in `src/import` and `BatchImport.vala`): 11 lines at `tidy-base`, of which 7 describe history; 4 at the end, none of which does ("can be used to report", "a duplicate is reported as one", "that the library no longer has", "is reported if it is refused"). The goal's count (about 15) was by a looser grep; the words "always" and "before" are now only about order.
- **A job's result made from its identifiers**: one constructor, `BatchImportResult.of_job()` (3 calls in `ImportList`, 1 in `ImportManifest`), in place of 4 copies; one `ImportList.fail()`.
- **The size of a file for the progress**: one helper, `BatchImport.progress_size()`, from the size the reader read. No stat of the file on the main thread; for a file that was undone the stat found nothing and warned.
- **One library query for a duplicate**: `duplicate_photo_id()` and `duplicate_video_id()` give -1 for none. `Photo.is_duplicate()`, `Video.is_duplicate()` and the tables' `has_duplicate()` had no other caller, and went (grep: 0 left).
- **The start-up clean-up's rule**: `ImportJournal.library_has()`, and the thumbnails' names parsed next to where they are made (`Photo.id_of_thumbnail_name()`, `Video.id_of_thumbnail_name()`); `main.vala` has 32 lines less.
- **`import_ready()`**: the row's result is tested once, and the developments are `add_developments()`.
- **The unused API**: the constructor's `prefailed`, `cancellable` and `skip_manifest`, and the skip set through `run_system_pictures_import()`, `ImportList.start()`, `ImportList` and `FolderWalk` (grep: 17 lines at `tidy-base`, 0 at the end).

## Step 3: thumbnails by one path

`5ba2e030`, `32b48117`, `07a4086c`.

- **3a, one rule for the sizes, one encoder, one format rule.** The sizes are `ThumbnailCache.photo_thumbnail_sizes()` and `untransformed_thumbnail_sizes()`, which the cache and the import's size rules use. A JPEG thumbnail of RGB pixels is encoded by `ThumbnailMaker.encode_rgb()` at quality 90 (the cache's), in the cache, the DCT path and the import (three calls of `JpegScaled.encode()` before); a pixbuf with alpha still goes by the format's writer. The storage format is `Photo.thumbnail_format_for()`. A RAW file's embedded JPEG is sized by `JpegAnalyzer.thumbnails_as()`, the code that sizes a JPEG's.
- **3b, the whole-JPEG fallback by the JPEG reader.** A JPEG that the DCT scale cannot do is read by `JfifReader` from the bytes the import has (`GlycinReader.use_contents()`), and its thumbnails are made by `ThumbnailCache.generate_for_photo()`, as for the other formats. The glycin loader of a photo and its whole frame are `GlycinReader.loader_for()` and `full_frame()`, for the reader and the sniffer.
- **3c, a pair's thumbnails once, by the writer.** The analysis of a RAW+JPEG pair makes none (`PhotoAnalysis.pair`); the writer makes them once it has developed the RAW file, from the image of the developer it used (`PhotoAnalyzer.make_pair_thumbnails()`). The commit's regeneration stays as the safety net for a photo that chooses another image than the writer's.

**Thumbnails** (measured; each commit against the one before it, at `THUMBNAIL_TOLERANCE=8`, scratchpad `thumbmoves.sh`): no case moved a thumbnail. The largest difference is 0.00 of 255 in `formats-good`, `formats-bad`, `s1-n99`, `raw600` and `corrupt-jpeg` (3a, 3b), and `s1-n99-pairs` and `rawjpeg600` (3c). Not counted: how many files of these cases take the whole-JPEG path that 3b moved (its log line is a debug message).

**The counts** (read from the code at the end):
- The makers of a thumbnail at import: 2 on the workers (`JpegAnalyzer`, from a JPEG's bytes: a JPEG, a RAW file's embedded JPEG, a pair's camera JPEG; `ThumbnailCache`, from a reader: the other formats, the JPEG fallback, the RAW reader, a development), and the commit's safety net on the main thread. The entry points in `PhotoAnalyzer` are `make_jpeg_thumbnails()`, `make_raw_thumbnails()`, `make_thumbnails()` and `make_pair_thumbnails()`.
- The rules: one of each (the sizes in `ThumbnailCache`, the format in `Photo`, one JPEG encoder, one glycin loader).
- The stages that decide a pair's thumbnails: 1, the writer, and the safety net.

**Speed:** P8 and the speed cases, below. P8 is not slower; tidy-c3c has more files/s (p = 0.02). The main thread of `real3k` is higher from this step on ("Not done").

## Step 4: one index of the library's contents

`0b8bc49c` (the index), `eea6b023` (the camera page), and `01cca2a1` (the snapshot as a copy of the table, after the P8 of step 4; with the probe `f8e729c9`, benchmark-only). `build.sh --test` at `01cca2a1`: 25 of 25 (measured).

- **`LibraryIndex`** (`src/import/LibraryIndex.vala`, no Shotwell types, unit tests `/library-index/*`): the contents of every photo and video in any state, and the thumbnail hash and format of the photos in the collection (not in the trash, not offline). Rows from before XXH3, with only the MD5 of their thumbnail, are in a table of their own.
- **`LibraryContents`** (`src/import/LibraryContents.vala`): the index, read from the collections the first time it is asked for, and kept current by their signals: `contents_altered` of the photo and video collections, of their trash and of their offline bins, `LibraryPhotoSourceCollection.hashes_changed` (from the three places that change a photo's hashes: `finish_reimport_master()`, `file_exif_updated()` and the backfill's `set_xxh3()`) and `VideoSourceCollection.xxh3_set`. It says which thumbnail hashes and base names came or went (`changed`).
- **The import** takes a snapshot of it at its start (`ImportIndex`); `PhotoTable.get_all_xxh3()` and `VideoTable.get_all_xxh3()` went. The workers see what they saw: the contents the library had when the import started.
- **The camera page**: an `ImportPreview` works out once, when it is made (after its preview pass), whether the library has its file, and keeps the answer. The page keeps the previews by their preview hashes and by the base names of RAW files and videos; when `LibraryContents` says what came or went, it works out again only those previews, and filters again only those whose answer changed. The match is the page's: the preview's thumbnail XXH3 (or its MD5 for a row without one) and the format, the smallest id; then a RAW file or a video by name and size, with the exposure time of a RAW file. The name and size lookups stay in the collections' maps, which are in memory (read from the code); the goal put them in the index, which was not needed for "no library query".
- **What went**, with no other caller: `LibraryPhoto.has_nontrash_duplicate()` and `get_nontrash_duplicate()`, `Photo.get_duplicate_ids()`, the two `has_basename_filesize_duplicate()`, and the thumbnail branch of `PhotoTable.get_duplicate_ids()`.

**What "Hide imported" hides** (measured, `cam2-hide-check.sh`): a library is made by one import of a card and arranged (photos in the trash, offline, removed; RAW files matched by name and size only, with the same exposure time and another; videos in the trash and of another size), and two builds show the card on copies of it with Hide imported on and import what they show. Each item's answer, at the end of the preview pass and after the import:
- step 3 against step 4, on three cards (`thumbs`: 40 JPEGs with EXIF thumbnails; `mixed`; `pairs`): the answers and the duplicates named are the SAME, before and after the import. On `thumbs`, 22 are hidden before the import and 40 after; on `pairs`, 42 before and 57 after, of which 14 RAW files matched by name and size.
- `tidy-base` against step 4: the answers are the SAME on `thumbs`. On `mixed`, one item's answer differs after the import, a NEF that was offline: the photo brought back by its copy is named `..._1.NEF` (bug 2's fix: its old file was gone), so the camera's `c00002...NEF` does not match it by name. That comes from bug 2, and step 3 gives the same. The duplicates named differ for the photos brought back, which point at the library's copy (bug 2) and not at the camera path.

**The cost of "Hide imported"** (measured, `cam2-hide-measure.sh`: a library from 1,000 items of `shotwell-bench-camera2k-thumbs`, arranged; then 3 imports of the 2,000-item card by each build, Hide imported on, interleaved, gated, under the bench lock):

| | `tidy-base` | `3e22a53c` |
|---|---|---|
| tests of the hide filter | 608,000 | 5,429 |
| library queries (base) / index lookups (end) | 608,000 | 3,429 |
| main-thread time on the library's changes | 5.37 to 5.41 s, 302 refreshes | 0.021 to 0.036 s, 291 changes |
| the longest of them | 27 to 34 ms | 4 to 12 ms |
| the whole camera import | 8.8 to 9.0 s | 3.1 to 3.5 s |
| imported, hidden at the end | 1,429; 2,000 of 2,000 | 1,429; 2,000 of 2,000 |

`tidy-base` tests every camera item at every refresh (2,013 a refresh on average); the end tests about 19 a change, the items the change can touch. The 3,429 lookups are each item once after its preview pass and each imported item once more when its photo comes into the library. The filter's time a flush does not grow with the camera's size: this is read from the code and from these counts; it was not measured at a second camera size.

**The index at P8** (measured, 1 run each, on the seed with distinct hashes; `3e22a53c` has the sorted snapshot, before `01cca2a1`):

| | `tidy-0` (base, `HashSet<string>` read from the database) | `3e22a53c` |
|---|---|---|
| entries | 100,000 | 100,000 |
| read at the start of the import | 12 ms | 46 ms |
| RSS added | 4 MB | 12 MB |
| peak RSS | 981 MB | 915 MB |

The end's 46 ms is the first time `LibraryContents` is asked for: it reads the collections (100,000 photos) into the two tables; the next import only takes the snapshot. The 12 MB is the two tables (2^18 slots of 24 bytes each at 100,000 photos, 6.3 MB each) and the sorted snapshot (1.6 MB). The base's 4 MB is a change of RSS and likely less than its strings take (a guess: freed memory is reused).

At `01cca2a1` (10 runs, medians): 42 ms and 16 MB added. The snapshot is now a copy of the table's hashes in the table's places: 2^18 places of 16 bytes, 4.2 MB, and a bit for each place. It is larger than the sorted one by 2.6 MB. It belongs to the import's `ImportIndex`; that it is freed with the import was not checked.

## Speed

### P8

Each run started under the load gate (the 1-minute load under 5), 10 runs of each build, interleaved, medians, with a two-sided Mann-Whitney p (scratchpad `p8-stats.py`). Measured.

After step 3 (`tidy-base` against `07a4086c`), on the seed with distinct hashes, the load at the start of the runs 3.6 to 4.96:

| | `tidy-base` | `07a4086c` | p |
|---|---|---|---|
| files/s | 1,725 | 1,749 | 0.02 |
| main loop busy | 1.659 s | 1.644 s | 0.35 |
| the longest tick | 86.6 ms | 87.9 ms | 0.35 |
| peak RSS | 923 MB | 929 MB | 0.68 |

After step 4 (`tidy-base` against `eea6b023`):

| | `tidy-base` | `eea6b023` | p |
|---|---|---|---|
| files/s | 1,732 | 1,656 | < 0.01 |
| main loop busy | 1.652 s | 1.747 s | < 0.01 |
| the longest tick | 88.2 ms | 90.9 ms | 0.85 |
| peak RSS | 932 MB | 937 MB | |

Step 4 is slower at P8: 4.4% fewer files a second and 95 ms more on the main thread. Where it goes (measured, the probes' medians, and two runs of a build with a probe of `LibraryContents`, `f8e729c9`):
- `main_listed`, the start of the import, is 35 ms longer (13 to 48 ms). In it, the first build of `LibraryContents` takes 37 to 44 ms: reading 100,000 photos from the collections and putting their hashes into the two tables. Before step 4, the import read a `HashSet<string>` of the XXH3s from the database at this point (12 ms). The rest of `main_listed` was the snapshot (a sort, 10 ms).
- The updates of `LibraryContents` while the photos come in take about 9 ms (in `main_flush_import_many`).
- `main_process_prepared_file` (`BatchImport.process_outcome()`: `decide()` and `apply()` for each file) is 22 ms longer than `tidy-base`'s, in the 10 runs of `eea6b023` and in the 10 runs of `01cca2a1`; after step 3 it was 14 ms shorter. It does not come from step 4: in a direct comparison of step 3 and the head (below), it is the same.
- `main_gtk_frame` (+5 to +13 ms) and the self time of `main_pipeline_delivery` (+10 to +15 ms) are small and move between sets of runs.

The start of the import is on the critical path: the workers wait for the listing, and the import itself is about 1.8 s. So the first build costs files/s directly: 40 ms of 1.8 s is about 2%.

`01cca2a1` makes the snapshot a copy of the table (0.7 ms in place of 10 ms at 100,000) and a lookup a probe (9 ms in place of 18 ms for 100,000 lookups, measured in a microbenchmark). It does not change the first build. That build is mostly reading 100,000 strings that are spread over the heap: parsing a hash costs about 90 ns, most of it waiting on memory, and a parse with no branches was no faster (9.6 ms against 9.0 ms for 100,000).

P8 at `01cca2a1` (`tidy-base` against `01cca2a1`, the load at the start of the runs 3.98 to 4.78):

| | `tidy-base` | `01cca2a1` | p |
|---|---|---|---|
| files/s | 1,737 | 1,654 | < 0.01 |
| main loop busy | 1.642 s | 1.733 s | < 0.01 |
| the longest tick | 92.8 ms | 90.9 ms | 0.91 |
| peak RSS | 929 MB | 945 MB | 0.05 |
| the index at the start of the import | (not measured by this probe) | 42 ms, 16 MB RSS added | |

`main_listed`'s own time fell from 13.6 to 2.1 ms (the snapshot); with the first build of `LibraryContents` in it, 42.9 ms. `LibraryContents` takes 50.2 ms in all (the first build and the updates). `main_process_prepared_file` is 22 ms longer, as before (not from step 4, below). So the round is still slower at P8 than `tidy-base`: 4.8% fewer files a second and 91 ms more on the main thread. **This is the owner's decision** (the goal: "a real rise of the main thread at P8, or lower files/s"). What I see as the choices:
1. Accept it. The first build is paid once a session, at the first import or when the camera page opens; a second import takes only the snapshot (2 ms). At P8 the first build is about 40 ms, which is most of what step 4 adds (see the direct comparison below).
2. Build `LibraryContents` when the main loop is idle after the library is loaded, so that the first import does not wait for it. The main thread pays the same 40 ms, at start-up and off the import's critical path; a P8 run then would not show it, so start-up should be measured with it (`run-startup.sh`).
3. Fill the thumbnail table only when the camera page first asks for it. The import does not use it; this saves about half of the first build at the import, at the cost of a state in `LibraryContents` (the thumbnails read or not).

**Step 3 against the head, directly** (measured: two builds of `07a4086c` and `01cca2a1` with the same added probes in `process_outcome()`, scratchpad `diag/add-probes.py`, 8 P8 runs each, interleaved, gated):

| | `07a4086c` + probes | `01cca2a1` + probes | p |
|---|---|---|---|
| files/s | 1,724 | 1,704 | 0.51 |
| main loop busy | 1.658 s | 1.703 s | 0.13 |
| `main_listed`, its own time | 13.5 ms (the `HashSet` read from the database) | 2.3 ms (the snapshot) | |
| `main_library_contents` | | 49.2 ms (the first build and the updates) | |
| `process_outcome()`: `case_of`, `decide()`, `apply()` | 16.7, 73.7, 277.7 ms | 13.8, 80.4, 275.0 ms | |

So what step 4 costs the main thread at P8 is the first build of `LibraryContents`, less the database read it replaced: about 38 ms by the probes, 45 ms of main loop busy. The differences against `tidy-base` (91 ms, 4.8% files/s) are larger than that, and part of them changes from one set of runs to another: after step 3, `07a4086c` was 1.4% *faster* than `tidy-base` (above). Neither files/s nor main busy differs to a p under 0.1 in this direct comparison.

The end of the round is `01cca2a1`: its P8 is the table above.

### The other speed cases

The raw sets (`raw600`, `rawjpeg600`, `rawjpeg600-lazy`) end with exit status 1 on every build, `tidy-base` too: 55 of the 600 files are CR3s that the image's libraw does not read ("Unsupported file format"), and the harness counts a failed file as a failed run. 545 are imported on each build. This does not come from the round.

Each case ran 3 times on each build, interleaved, each run under the load gate and the bench lock (scratchpad `speed-gated.sh`, `speed8.py`). The cells are the median files/s, then the median of the build's change in each pair of runs. Measured.

| Case | after step 3 (`07a4086c`) | after step 4 (`eea6b023`) | at the end (`01cca2a1`) |
|---|---|---|---|
| `raw600` | 123.0 → 125.4, +4.3% | 122.8 → 126.6, +3.4% | 125.1 → 126.1, +0.8% |
| `rawjpeg600` | 293.4 → 314.7, +2.7% | 246.9 → 292.6, +18.5% | 287.7 → 277.9, −8.4% |
| `rawjpeg600` lazy | 247.3 → 240.5, +0.1% | 211.1 → 228.0, +8.1% | 234.1 → 240.4, −4.3% |
| `real3k` | 622.4 → 601.5, −3.4% | 590.5 → 603.3, +1.7% | 637.2 → 636.7, +0.4% |
| `real3k` lazy | 553.9 → 567.0, +2.4% | 580.3 → 553.2, −3.2% | 554.5 → 542.1, −2.3% |

The pairs of one case differ by up to 30% from one another (`rawjpeg600`: +27%, −8%, −13% at the end), so 3 runs do not show a change of a few percent either way. A case lower in 3 runs had 8 (runs 4 to 8 added, the same way; the geometric mean of the pairs' ratios, and a paired sign-flip p):

| Case, 8 runs | `tidy-base` | build | geo-mean of the pairs | lower, higher | p |
|---|---|---|---|---|---|
| `raw600`, after step 3 | 123.8 | 125.6 | +2.1% | 3, 5 | 0.18 |
| `rawjpeg600` lazy, after step 3 | 213.6 | 243.9 | +7.5% | 2, 6 | 0.19 |
| `real3k`, after step 3 | 607.3 | 605.8 | −0.7% | 6, 2 | 0.62 |
| `real3k` lazy, after step 4 | 566.4 | 572.7 | +0.0% | 4, 4 | 0.99 |
| `rawjpeg600`, at the end | 287.9 | 282.8 | −4.6% | 4, 4 | 0.51 |
| `rawjpeg600` lazy, at the end | 237.5 | 240.5 | −2.3% | 5, 3 | 0.68 |
| `real3k`, at the end | 630.7 | 620.6 | −3.2% | 5, 3 | 0.16 |
| `real3k` lazy, at the end | 547.8 | 548.1 | +1.8% | 4, 4 | 0.62 |

No case is lower to a p under 0.15 in 8 runs. The nearest is `real3k` at the end, −3.2% (p 0.16). That is in the direction of P8's lower files/s, and it is part of the owner's question about P8 (under P8, and in "Not done").

The main thread of `raw600` (asked after step 3, where it was 1.31 against 1.72 ms a file): after step 4 it is 1.76 against 1.45, and at the end 1.77 against 1.34, the base higher each time. The measure moves that much between sets of runs, and it does not show a cost of the round.

## The measures, before and after

| What | At `tidy-base` | At the end | How |
|---|---|---|---|
| Bugs found by the reviews | 3 | 0 (and the leak of the fix, found and fixed) | tests |
| Paths that make a thumbnail at import | 8 on the workers, 1 on the main thread (the goal's count) | 2 makers on the workers, 4 entry points, and the safety net | read |
| Thumbnail rules copied by hand | sizes 2, format 3, glycin decode 3, embedded JPEG sizing 2, encoder 2 | 1 of each | read |
| Stages that decide a pair's thumbnails | 3 | 1, and the safety net | read |
| The camera page's library queries, Hide imported on, 2,000 items | 608,000 in one import | 0 (3,429 index lookups) | measured |
| Memory of the import's index at P8 (100,000 photos) | 4 MB of RSS added, a `HashSet<string>` read for each import (`tidy-0`, 1 run) | 16 MB of RSS added: the two tables (12.6 MB, kept for the session) and the snapshot (4.2 MB, for the import) (`01cca2a1`, median of 10) | measured |
| Comments that describe history | 7 (grep above) | 0 | grep |

### Own base

`own-base` against `01cca2a1` (measured, the default matrix at `THUMBNAIL_TOLERANCE=8`): 20 cases SAME, 3 DIFFERENT: `rawjpeg600` (3,815 differences), `ambiguous` (30) and `ambiguous` lazy (16). These are the commit round's three, with the same counts: the differences the owners round decided. The thumbnails are within 0.00 in every case.

## Lines

Product code, without tests, docs, `build-aux` and the benchmark-only files (`BenchCounters.vala`, `BenchmarkImport.vala`), `ce55bb16` to `01cca2a1` (measured, `git diff --numstat`): 1,286 added, 721 deleted, 565 more. The `#if BENCHMARK` lines in `LibraryImportView.vala` and `LibraryContents.vala` are counted. A line added by one commit and deleted by a later one is in the commits' rows but not in the total, so the rows add up to the same net but to more lines added and deleted.

| Commit | Added | Deleted | Net |
|---|---|---|---|
| step 0 `7a8d0c45` (its `#if BENCHMARK` lines) | 10 | 0 | +10 |
| bug 1 `6f81d5db` | 4 | 1 | +3 |
| bug 3 `9a69574d` | 1 | 15 | -14 |
| bug 2 `0508f8e9` | 112 | 35 | +77 |
| 2a `0cbb58f5` | 15 | 18 | -3 |
| 2b `a5eccc66` | 28 | 64 | -36 |
| 2c `bdc797a9` | 160 | 205 | -45 |
| 3a `5ba2e030` | 91 | 65 | +26 |
| 3b `32b48117` | 50 | 64 | -14 |
| 3c `07a4086c` | 98 | 69 | +29 |
| 4a `0b8bc49c` | 638 | 46 | +592 |
| 4b `eea6b023` | 114 | 108 | +6 |
| fix `3e22a53c` | 17 | 51 | -34 |
| probe `f8e729c9` (`#if BENCHMARK`) | 15 | 0 | +15 |
| snapshot `01cca2a1` | 72 | 119 | -47 |

The index is most of it: `LibraryIndex.vala` is 329 lines and `LibraryContents.vala` 213 (15 of them `#if BENCHMARK`). `BatchImport.vala` is 733 lines at `tidy-base` and 721 at the end; `PhotoAnalyzer.vala` 436 and 417; `ImportMadeFiles.vala` 112 and 82; `camera/ImportPage.vala` 1,607 and 1,656.

## Not done, or not checked

- **The owner's:** the round is slower at P8 than `tidy-base` (4.8% files/s, 91 ms of main thread at `01cca2a1`; `real3k` −3.2% in 8 runs, p 0.16); of that, about 40 ms is the first build of `LibraryContents`, and the rest moves between sets of runs (step 4, "Step 3 against the head, directly"). The choices are under P8. Nothing was changed for it beyond `01cca2a1`.
- **The main thread of `real3k`** is higher from step 3 on: 0.414 against 0.467 ms a file in 8 runs after step 3 (7 of 8 higher), and higher in the 3 runs after step 4 and at the end. After step 3 it is mostly in `main_process_prepared_file` (+67 ms over 3,000 files), `main_pipeline_delivery` (+28) and `main_imported_signal` (+24); at the end in `main_gtk_frame` (+34), `main_imported_signal` (+31) and `LibraryContents` (+21). Its files/s does not change (the main thread is not what holds `real3k` back), and P8's main thread after step 3 did not rise. Measured; its cause was not looked for.
- The fix `3e22a53c` was checked only with the commits after it, at `01cca2a1`.
- That the snapshot is freed when its import ends was not checked.
- The first build of `LibraryContents` when the camera page opens it (before any import) was not timed there; it is the same code as at P8.
- The goal's "XXH3 is 64 bits" was wrong; the index is of 128-bit hashes, and larger than the goal's estimate (above).
- The base name and size of RAW files and videos are not in the index: the camera page still asks the collections' maps, in memory.
- The camera page's cost was measured at one camera size (2,000 items); that it does not grow with the camera's size is read from the code.
- A row from before XXH3 (only an MD5 of its thumbnail) on the camera page is covered by the unit tests only (`/library-index/thumbnails`, `/library-index/backfill`); no card has such a row.
- Whether any file of the check cases takes 3b's whole-JPEG path was not counted.
- Bug 3 has no failing test (step 0).
- The by-hand app import was not done (waived in the commit round).
- Out of the round, as the goal says: F4, F5, the refusal by name in the listing, the user's cancel in `decide()`, the error dialogs and the claimed camera, the cost of the flush.
