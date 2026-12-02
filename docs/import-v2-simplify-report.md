# The v2 import made simpler to reason about: report (2026-12-02)

The report of the round of `import-v2-simplify-goal.md`, on `joe/import-v2-simplify` (made from `joe/composite-v2` at `a2caf844`). Every claim says where it comes from: a command, a count, or a reading of the code. The baseline build is `simp-base` (the branch before any change); `simp-base-p` is the same with one line more, the benchmark probe around `BatchImport.process_outcome()` (see item 1), so that the main-thread counters of the two builds count the same work.

## The items

| # | Item | State | Commit |
|---|---|---|---|
| 2 | The type registration rule is enforced | **Done** | `400096b6`, and `e67e5478` for what the check found |
| 1 | The pipeline gives its outcomes to the main loop | **Done** | `b441bbd6`, after the deadlock fix `9fb011fe` |
| 7 | Only items that need the ordered step get it | **Done** | `2bfc45b8` |
| 8 | A camera file is downloaded into memory | **Done**, checked on the gPhoto `disk:` camera | `593585bc`, after the association fix `08d00a15`; tooling `cdf422a6` |
| 4 | No exceptions to "bytes in, analysis out" | **Done** for the pair's JPEG and the copy of a video; GStreamer still reads the copy of a video | `db2f403e` |
| 5 | Only the knobs that measurements support | **Done** | `fff09887` |
| 3 | The other readers use the bytes path | **Not done: stopped at the owner's decision** (below) | none |
| 6 | The concurrency model is written down | **Done** | `9c17654f` |

### 2. The type registration rule is enforced (`400096b6`, `e67e5478`)

A `-Dbenchmark` build is linked with `-Wl,--wrap=g_type_register_fundamental`; `src/util/type-registration-check.c` stops the process with the name of the class when a class with no base class is registered on a thread that is not the main thread, after `TypeRegistration.register_types_used_by_threads()`. A normal build is not changed (it builds without the C file and the link option; checked with `build.sh --no-benchmark`).

- **Shown to catch a missing entry** (measured): with `typeof(FileFacts)` taken out of the list, an import of `s1-n99` stops after 0.09 s with `The class FileFacts is registered on a thread that is not the main thread: add it to TypeRegistration.register_types_used_by_threads()`.
- **It found a real gap** (measured): an import of `real3k` stopped in one run of six with `PhotoReimportMasterState`. `PhotoMonitor`'s `ReimportMasterJob` runs `Photo.prepare_for_reimport_master()` on a worker thread. The three re-import states and `DevToReimport` are registered now (`Photo.get_reimport_types()`, `e67e5478`). Why the monitor re-imports a photo during a fresh import of `real3k` was not looked into.
- The equivalence matrix, the invariants and every benchmark run of this round ran with the check on. The start-up of the 1,000,000 photo snapshot: it ran with the check on and was not stopped (`run-startup.sh run simp-final up-1000000 1`: `import_start_s` 11.47 s, load about 6; the threaded fill of the maps at start-up registered nothing on a thread).

### 1. The pipeline gives its outcomes to the main loop (`b441bbd6`, `9fb011fe`)

`ImportPipeline.deliver()` gives the outcomes in file order on a main context: the reorder buffer calls an arrival function when the next outcome can be taken, the pipeline adds one idle source, and the source takes what is there without waiting, for a tick budget at a time. `BatchImport.vala` has no `Thread`, `Mutex`, `Cond` or `AtomicInt` (grep: 0); `collect_outcomes()`, `drain_outcomes()`, `pending_outcomes` and `MAX_PENDING_OUTCOMES` are deleted.

- **Tests** (`test/testImportPipeline.vala`): the outcomes come on the thread of the main context and in order; with a consumer that sleeps 300 µs per outcome, the outcomes analyzed and not yet given are at most the window plus one (the one being given), and at least half the window (so the window did fill).
- **A deadlock found on the way, and fixed first** (`9fb011fe`). The reorder buffer had the window: a worker's `put()` waited while its file was the window or more ahead of the next outcome. The readers finish files out of order, so when the next file was slow to read, the workers filled the window and waited, the work queue filled, and the reader of the next file could not hand it on. A test with a 96 MB first file and 400 small ones (3 readers, 1 worker) hung in 3 of 3 runs before the fix; a plain run of the unit tests hung once in 7 on the loaded machine. The window is now kept by the dispatcher (`ReorderBuffer.wait_for_room()`), and nothing after it waits for the window. After the fix the pipeline's tests passed 30 runs of 30.
- **The main thread** (measured, `simp-base-p` against HEAD of items 1 and 7, interleaved, 3 runs, medians, load about 11): `real3k` 0.313 against 0.305 ms of main thread per file. The P8 case at 100,000 photos: 3,000 photos into a seeded library of 100,000 (`p8.sh` with `SEED=1 PAD=1 MONITOR=1`), 3 runs interleaved: 0.646 against 0.650 ms of main thread per file (the same within 1%), 1,632 against 1,612 files/s (runs 1,618 to 1,676 and 1,422 to 1,701).
- The probe `MAIN_PROCESS_PREPARED_FILE` had been defined and used by nothing since the v2 import, so the main-thread counters of v2 left out the commit of each file. It is around `process_outcome()` now (and in `simp-base-p`).

### 7. Only items that need the ordered step get it (`2bfc45b8`)

A request whose file is there is a plain `ImportItem`; only a request whose job has still to make its file (`ImportRequest.needs_prepare()`: the camera, the benchmark's `LazyCopyJob`) is a lazy item. The listing gives a `FileImportJob` of one file with its file. The pipeline did not change: it already prepared only lazy items in order. The benchmark reports `ordered_prepare_items`: 0 for `real3k` and `rawjpeg600` from a folder, 3,000 for `real3k` and 600 for `rawjpeg600` with `SHOTWELL_BENCHMARK_LAZY_JOBS=1` (one job for each pair). Speed was not the reason and did not change (the numbers of the whole round are below). The comment at the top of `ImportPipeline.vala` says how a source whose files could be made at the same time would fit.

### 8. A camera file is downloaded into memory (`593585bc`, `08d00a15`, `cdf422a6`)

`BatchImportJob.download()`: the camera job claims the files in the library (and the one of the JPEG of a RAW file), blacklists them from the `LibraryMonitor`, and downloads into memory with `GPhoto.load_file_into_buffer()` and the same cancel function as before. `ImportRequest.prepare()` holds the bytes in the budget before the download (`get_download_size()`, from the camera's listing); the reader hashes them and reads nothing (`BufferedFileReader.from_memory()`); the stages write them into the claimed files (`LibraryFiles.write_claimed()`, which also takes them off the blacklist). A download is a file the import made (`is_copied()`), so it is deleted when it is refused after it was written, as a copy is; the claimed files of one that was never written are deleted when its outcome is taken (`ImportRequest.discard_unwritten()`). `LazyCopyJob` downloads the same way.

- **A bug found on the way, fixed first** (`08d00a15`). The import page gives the import the job of a RAW file with the job of its JPEG as its associated job; `CameraImportJob.prepare()` downloads both, and the old import took the JPEG with `job.get_associated_file()`. The v2 import never asked: a RAW+JPEG pair from a camera was imported as a RAW file alone, with the embedded developer, and the downloaded JPEG stayed in the library with no row. The matrix could not see it, because its stand-in did not pair the way the camera does; `LazyCopyJob` is now paired as the import page pairs (`pair_lazy_jobs()`). Measured on the stand-in (`s1-n99-pairs:SHOTWELL_BENCHMARK_LAZY_JOBS=1`): without the fix `associated_files=0`, 99 photos with the embedded developer and 297 files in the library; with it the same library as `simp-base` (99 photos, 99 backing rows, 198 files).
- **On the gPhoto `disk:` camera** (measured, card `shotwell-bench-camera-pairs`, 99 RAW+JPEG pairs, 2.6 GB): `docs/camera-repro/cam2-import.sh` imports a card with two builds made by `cam2-build.sh` with the hooks and `cam2-import.patch` (Import All after the preview pass) and compares the libraries with `equiv.py`. `a2caf844` imports the pairs as RAW files with the embedded developer, 297 files (99 of them JPEGs with no row); `08d00a15` (association fix) 198 files with the camera developer; `593585bc` (download into memory) against `08d00a15`: **0 differences**. Time of the whole run (the preview pass, the import and the exit), 3 runs interleaved: the build that runs first in the container is the quicker one, whichever it is, so the builds were alternated. First in the container: **2.32, 2.33 and 2.32 s** for the download into memory against 2.42, 2.42 and 2.41 s for `08d00a15` (about 4% quicker); second, both 2.4 to 3.2 s. **Not slower.** (An earlier comparison that put the download into memory always second looked 34% slower: that was the order. An in-place write without `fsync` was tried for it and taken out: it gained nothing, and made the race below more frequent, 4 of 11 runs.).
- **A race that the download into memory makes visible, not fixed**: in 1 of 14 comparisons on the camera, the thumbnails of two photos differ from `08d00a15`'s, by at most 6.41 of 255 (within the matrix's tolerance of 8, but not the same bytes); two runs of `08d00a15` gave the same library 9 times of 9. Both builds log about 30 `PhotoMonitor` warnings "Unknown file ... could be matched with 13 photos; giving to ..." in every run: the LibraryMonitor's discovery takes the downloads for unknown files before the import has registered them, and gives them to photos, which in some runs makes their thumbnails again. The download into memory changes when the files appear, and so how often that lands. It is the same family as the race of RAW developments that the monitor auto-imports (the downloads are taken off the blacklist before the photos are in the collections); it was there before this round and wants its own change.
- **Bytes read** (`rchar` per corpus byte, the stand-in): `real3k` 2.00 to **1.00**, `rawjpeg600` 2.085 to **1.085** (`simp-base-p` against `simp-final`, 2 runs each); the stand-in is faster too, 390 to 534 and 128 to 233 files/s, because its files are no longer copied and read back.
- **Intended differences**: in the matrix, `corrupt-jpeg:SHOTWELL_BENCHMARK_LAZY_JOBS=1` and `s1-n99:SHOTWELL_BENCHMARK_LAZY_JOBS=1,SHOTWELL_FAIL_EVERY=7` differ from `simp-base` only by files that exist in `simp-base`'s library and not in this one ("only in A": 2 and 18 files): the downloads of files that were not imported, which `simp-base` leaves in the library with no row. A folder import of v2 already deletes them. The invariants of cancelled lazy imports (`rawjpeg600` at 1.5 s, `real3k` at 0.3 s and 1 s) hold; `simp-base` has 14 and 8 files without a row in the first two. The import page and the commit do not warn about a file that the other one deleted first.

### 4. No exceptions to "bytes in, analysis out" (`db2f403e`)

- **The JPEG of a pair**: an `ImportItem` has an `associated_path`; the reader holds both files in the budget at once (a reader never holds one and waits for room for the other), reads the file, and reads the associated file into `FileFacts.associated` if the stages want it (`ImportStages.wants_associated()`). The library's stages do not want it when the library has the RAW file's contents (`ImportIndex.in_library()`), so a second import of a card reads the RAW files and not their JPEGs, as before (read from the code; not measured). `analyze()` and the analyzer open no file (grep: the interrogator in `PhotoAnalyzer.analyze()` is given `facts.contents`; `File.new_for_path(facts.path)` there names the file for its extension). Bytes read for `rawjpeg600`: 1.085 per corpus byte before and after (the JPEG was read once before too, by the stages).
- **The copy of a video** was `LibraryFiles.duplicate()`, which reads the whole file again; it is written from the bytes the reader has, in the folder the video's metadata gives. Bytes read for the `videos` set: **2.39 to 1.13** per corpus byte (measured, `simp-base-p` against the build of `db2f403e`, 8 runs each, the same in every run). GStreamer still reads what it needs of the copy (the preview frame, the duration) and the metadata: it needs a file or a URI, and a decoder that works from memory is not in this round.
- **A race found on the way**: a video that cannot be read gets the badge of `Resources.get_noninterpretable_badge_pixbuf()`, which two workers could make at the same moment, one returning a pixbuf the other had freed. With the copy no longer reading the file the workers met there more often: an import of `videos` crashed in 2 of 6 runs, and `simp-base` in 1 of 8. The badge is made in `Resources.init()` on the main thread now: 0 crashes in 8 runs.
- **What still reads a file in `PhotoAnalyzer.vala`**: `make_development_thumbnails()`, called from `write()`, reads the developed JPEG that `write()` has just made (the "developed JPEGs read back" of `import-v2-report.md`, 1.09 bytes per corpus byte for RAW). Not changed.

### 5. Only the knobs that measurements support (`fff09887`)

| Knob | Value | Why | Override |
|---|---|---|---|
| Read threads | 4 | a cold NVMe disk gives 6 GB/s to 4 threads, 3.5 to one (`059fd057`) | `SHOTWELL_HASH_THREADS`, benchmark builds only |
| Workers | 1.5 per processor | they wait for the disk when they copy; 36 against 17 gave 575 to 615 JPEG files/s and 5% more for RAW (`e4ad3e9c`) | `SHOTWELL_IMPORT_WORKERS`, benchmark builds only |
| Budget of bytes in memory | 2 GB | about 80 RAW files of 25 MB ahead of the workers; **not measured against other values** | `SHOTWELL_HASH_AHEAD_MB`, benchmark builds only |
| Tick budget of the main loop | 10 ms | one constant for the outcomes and for handing photos to the observers (were two of the same value) | none |
| Window of files out | 4 × (readers + workers) + 16 | derived inside the pipeline | none |
| Queues to the readers and the workers | 2 × their threads | derived inside the pipeline | none |
| `MAX_PENDING_OUTCOMES` | deleted | went with the collector thread | |

The thread cases of the matrix (1/1 and 8/32) pass. The knobs that are older than v2 (`DISPLAY_QUEUE_TIMER_MSEC`, `READY_SOURCES_COUNT_OVERFLOW`, the thumbnail writer's `max_outstanding_import_jobs`, the test variables `SHOTWELL_FAIL_EVERY` and `SHOTWELL_SKIP_EVERY`) were not touched.

### 3. The other readers use the bytes path: stopped at the owner's decision

The size, read from the code: four calls of the interrogator on a file in `Photo.vala` (`read_developed_backing_photo()`, `create_pre_import()` for the direct viewer's `PhotoImportParams`, `query_backing_photo_row()` for re-import and the developments, `file_exif_updated()` after a write of the metadata); the metadata writer, which writes into the user's files through exiv2 in five places of `Photo.vala` and four of export; the readers of `ThumbnailCache` (six calls) that regeneration and the editor use. None of re-import, regeneration or the metadata writer is covered by the equivalence matrix, so each needs a harness of its own first (a library that both builds re-import or regenerate, compared with `equiv.py`; the bytes the metadata writer writes, compared). The file mode of the sniffers cannot be deleted while the direct viewer uses it. That is more than a few days of work, and the metadata writer is a change to what is written into the user's files. It is now a round of its own: `import-v2-readers-goal.md` (the readers R1 to R6, including one inside the import that this count missed: `prepare_raw_development_for_import()` reads back the development it has just written; the harnesses each needs; the order; and the decisions that stay the owner's).

### 6. The concurrency model is written down (`9c17654f`)

A comment block at the top of `src/import/ImportPipeline.vala`: which thread does what, what a worker may touch, how what `write()` made is undone when the committer refuses a file, cancel, the two bounds of the memory, how a source whose files could be made at the same time would fit, and the type registration rule. It answers "may `write()` call into the library?" (no: no collection, database or anything of the main thread) and "what happens to a file that is written and then refused?" (`BatchImport.discard_written()` deletes it; a claimed download that was never written, `ImportRequest.discard_unwritten()`). Section 5 of `import-pipeline-design.md` now says it is out of date and points to the comment.

## The gates of the round

- **Unit tests**: 21 of 21 at every commit (`build.sh --test`), with the new tests of items 1 and 4 (outcomes on the main context, the window with a slow consumer, a slow first file, associated files).
- **Equivalence** (`equiv-matrix.sh --baseline simp-base simp-final`, the final HEAD): 15 of 17 SAME; the other two are the intended differences of item 8 (`corrupt-jpeg` and `s1-n99:SHOTWELL_FAIL_EVERY=7` with `SHOTWELL_BENCHMARK_LAZY_JOBS=1`: 2 and 18 files only in `simp-base`, none only in `simp-final`). Thumbnail tolerance 8, as before.
- **Invariants** (`equiv-matrix.sh --invariants simp-final`): 13 of 13 HOLD (the cancels of `real3k`, `rawjpeg600`, `raw600`, `formats-good` and `videos`, and the whole imports of those and of `formats-bad`); and the lazy cancels of item 8 hold.
- **Speed**, `simp-base-p` against `simp-final`, interleaved, 3 runs, medians, files/s (`ab.py`, `build-aux/bench/run.sh --mode unthrottled`); the machine had other people's containers running (load 4 to 7), so these are ranges, not exact:

| Case | `simp-base-p` | `simp-final` | Bytes read per corpus byte | Main thread, ms per file |
|---|---:|---:|---|---|
| `real3k` (3,000 JPEG) | 580 (561 to 609) | 577 (567 to 583) | 1.000, 1.000 | 0.268, 0.270 |
| `raw600` | 121 (113 to 123) | 118 (116 to 123) | 1.094, 1.094 | 1.345, 0.925 |
| `rawjpeg600` | 272 (236 to 291) | 293 (246 to 338) | 1.085, 1.085 | 1.562, 1.377 |
| `videos` (14) | 110 | 110 | **2.395, 1.129** | 0.171, 0.182 |
| `real3k`, lazy jobs | 390 | **534** | **2.000, 1.000** | 0.262, 0.250 |
| `rawjpeg600`, lazy jobs | 128 | **233** | **2.085, 1.085** | 1.122, 1.306 |

The imports from folders are the same within the spread of the runs; the imports through the camera's stand-in read each byte once and are faster.

- **Structure rules of `import-v2-report.md`**: rule 1 (pure files have no `Gdk`, `Photo`, `Config` or video): grep 0 in each of the eight. Rule 4 (`BatchImport.vala` is the commit and the reports): the collector thread is gone, so it starts no thread; it still asks `PhotoFileFormat.get_by_file_extension()` in `check_file()`, as before. 946 lines (was 986).
- **Lines, for the record** (not a gate): `git diff --shortstat a2caf844..HEAD -- src vapi`, without `BenchmarkImport.vala`: +691 / −155 = **+536**. By commit: the check +49, the deadlock +25, item 1 +46, item 7 +24, the registrations +10, the association fix +4, item 4 +81, item 8 +257, item 5 +8, item 6 +32 (comments). `BenchmarkImport.vala` +102 (the stand-in's pairing and download, the `ordered_prepare_items` field); tests +124.

## What is not done, or not checked

- Item 3 (above): a round of its own, `import-v2-readers-goal.md`.
- Videos are still read by GStreamer after their copy is written (partly, from the page cache in these runs); the developed JPEG of a RAW file is still read back to make the thumbnails of a pair.
- `BatchImport.check_file()` still knows a format by the file's extension (rule 4).
- After the commit, thumbnails are still written by a `ThumbnailWriterJob` on `Workers`, and the listing is an `ImportListJob` on `feeder_workers`: the import uses both concurrency models. Writing the thumbnails in `write()` needs the photo's id before the commit (the file name of a thumbnail comes from it) or a name that does not depend on it. Not done, as the goal said.
- Why `PhotoMonitor` re-imports a photo during a fresh import of `real3k` (what made the type check stop once) was not looked into.
- The LibraryMonitor's discovery takes camera downloads for unknown files before the import has registered them (item 8): in 1 of 14 camera runs two photos' thumbnails are made again. Older than this round; not fixed.
- The camera: checked on the gPhoto `disk:` camera of the bench container (a folder seen through gPhoto), not on a real device over USB; the cancel of a camera download was checked only through the stand-in. The camera builds were made with `--no-benchmark`, so the type check was not on in them.
- A second import of a card (the JPEGs of known RAW files not read) was read from the code, not measured.
- The P8 case was run at 100,000 photos only (not 0 and 10,000).
