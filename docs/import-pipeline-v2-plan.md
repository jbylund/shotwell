# Building the v2 import pipeline (2026-11-30; status 2026-12-02: see `import-v2-report.md` for the end of the session, which is newer than the tables below)

`import-pipeline-design.md` says what the import should be; this is how it is being built, what exists, and what is still to do. The plan is a **new pipeline with its own stages** that keeps what section 7 of the design says must not change (the meaning of a duplicate, the rows, the events, the tags, the RAW developers, pairing, cancellation, the classification of failures). It is not a set of patches to the old stages. Branch `joe/import-v2` of the composite worktree.

## 1. The goals, and what is measured for each

1. **Less and simpler code, and no copy of the same work in many places.** Counted in the composite (`wip/full`), by `grep` and not by analysis, so they are sizes of the problem and not exact:

   | the same job | places in `src/` |
   |---|---:|
   | read the metadata of a photo (`read_metadata()`) | 25 |
   | hash a whole file (`hash_file`, `ContentHashesBuilder`, `md5_file`, `content_hashes_file`, `BlockReader.read_file`) | 22 |
   | read the picture of a file (`scaled_read`, `unscaled_read`) | 18 |
   | scale a pixbuf (`scale_simple`) | 16 |
   | make thumbnails (generators of `ThumbnailCache`, `generate_thumbnails`) | 27 |
   | copy or write a file into the library (`LibraryFiles.duplicate`/`generate`) | 7 |
   | use a `*Sniffer` class | 95 |

   The per file data is carried by `FileToPrepare`, `PrepareWork`, `PreparedFile`, `ReadyForImport`, `PhotoImportParams`, `BatchImportResult` and `CompletedImportObject`, each with a part of the same facts; the stages by `WorkSniffer`, `PrepareFilesJob`, `PreparedFileImportJob` and `ThumbnailWriterJob` and by four queues (`ready_files`, `ready_thumbnails`, `display_imported_queue`, `ready_sources`) with the code to move a file from one to the next in `BatchImport` (2,457 lines). Success for this goal is a count: how many of those places and classes are left when v2 is the default, and how many lines `BatchImport.vala` and the files around it have lost.

   **Retaken after the old stages were deleted (the commit before `src/import/` against now, `grep -E` over `src/`):**

   | the same job | before | now |
   |---|---:|---:|
   | read the metadata of a photo (`read_metadata()`) | 25 | 24 |
   | hash a whole file | 24 | 21 |
   | read the picture of a file (`scaled_read`, `unscaled_read`) | 18 | 18 |
   | scale a pixbuf (`scale_simple`) | 16 | 16 |
   | make thumbnails | 20 | 21 |
   | copy or write a file into the library | 17 | 19 |
   | `Sniffer` | 95 | 96 |

   These greps count the whole application (the editor, the exporter, the monitor, publishing), which is where most of them are, so a change of the import moves them by little. The goal is **not met**: `BatchImport.vala` has 620 fewer lines (2,457 to 1,837) and one queue fewer (`ready_files`), and loses the feeder with its hash threads and reorder buffer, the per-file trip through the main loop and the import job; but `src/import/` has 1,196 lines that are new, so the import is bigger in total (3,033 lines against 2,457), and the classes that carry the facts of a file went from seven to ten (`FileFacts`, `PhotoAnalysis`, `ImportAnalysis` and `ImportRequest` came, and `PreparedFile`, `PhotoImportParams` and `ReadyForImport` stayed as adapters to the code that registers a photo). After the six steps that followed (`ca1af715` to `51b0511b`) `BatchImport.vala` has 1,852 lines and `src/import/` has 1,496, 3,348 in all: the import is still bigger than the 2,457 lines it began with, because the old per-file code for videos and the other formats is all still there and the analyzers, the pipeline and the tests are added. What makes it smaller is in the last row of the status table: the adapters go when `LibraryPhoto.import_create()` takes the analysis, and the old per-file code (videos, other formats, the developed JPEG of a RAW file) goes when those formats have an analyzer.
2. **Speed**: a file is read from its device once, and the throughput is as near to the floor of its kind as the machine allows (section 5).
3. **The result does not depend on the timing of the threads**, and a failure of one file does not stop the others (the design's P11 and P17).

## 2. The structure

Three layers; the first has no knowledge of the library or of GTK, which is why each part has a test of its own and can be used by everything that reads files into the library (the camera, plugins, the library monitor, the hash backfill, re-import, regenerating thumbnails):

| Layer | Parts | Replaces |
|---|---|---|
| **Pure** (`src/import/`; bytes in, bytes out, testable alone) | `FileFacts`: the facts about a file, with its bytes. `BufferedFileReader`: one read, hashed as it arrives, counted in a `ByteBudget`. `ThumbnailMaker`: the thumbnails of a JPEG from its bytes. Later: `PhotoAnalyzer.analyze(facts) -> Analysis` (dimensions, orientation, metadata, exposure time, previews, thumbnails), a RAW analyzer on libraw's `open_buffer`, `ImportIndex` (hash to photo, video, tombstone, with the state: the duplicate, trash, offline checks), `ImportWriter` (the copy from the bytes, the thumbnails, the developed JPEG). | the 22 hashing places, the metadata reads, the picture reads and thumbnail generators of an import, `PreparedFile`/`PrepareWork`/`PhotoImportParams` as carriers of per file facts, the feeder, the import job and the thumbnail writer |
| **Pipeline** (`src/import/`; threads and queues) | `ImportSource` (a folder, a camera, a plugin, the monitor), the stages and their pools, the byte budget, the reorder buffer, cancellation, the classification of failures. | the sniffer, the four queues of `BatchImport` and the code that moves a file between them |
| **Commit** (the main thread; the semantics of the library, unchanged) | one transaction for a batch; `LibraryPhoto.import_create`, `import_many`, tombstones, event generation, tags, `BatchImportJob.complete`, the RAW developers and the association of RAW+JPEG, the manifest and the signals the user interface listens to (`imported`, `progress`, `import_complete`). | the per file trip through the main loop of `process_prepared_files()`; the rest stays |

What is shared with the old code and not copied: `BlockReader` (it has `read_file_into()` now, one loop for both ways of reading), `ByteBudget` and `BudgetHold` (the hold moved out of `BatchImport.vala`), `BoundedQueue`, `ReorderBuffer`, `ContentHash`, the shims of `vapi/jpeg-scaled-shim.h` (decode, encode, area scaler). The old pipeline gets the benefit of the same code where it is the same job: its thumbnails already use the encoder and the scaler (section 4).

## 3. Status

| Part | State |
|---|---|
| `BudgetHold` next to `ByteBudget`; `BlockReader.read_file_into()` | done, tested (the existing `block-reader` test passes unchanged) |
| `FileFacts`, `BufferedFileReader` (`test/testBufferedFileReader.vala`: sizes around a block, md5 on request, errors, cancellation, waiting for room in the budget, giving the budget back exactly once) | done |
| `ThumbnailMaker` (`test/testThumbnailMaker.vala`: sizes, 4:4:4, close to a reference, refusals, all eight orientations) | done |
| thumbnail encode and area scaler in the shim, used by the old pipeline | done, in `joe/import-v2` and measured (section 4) |
| `ImportPipeline<A>` + `ImportStages<A>`: dispatcher, readers, workers, byte budget, reorder buffer, failures as outcomes in place, cancellation, files that are made when their turn comes (`test/testImportPipeline.vala`) | done |
| `JpegAnalyzer` and `test/ImportV2Driver.vala`, a headless import of the real parts | done: **677 to 695 files/s** on `real3k` against 645 to 664 for the prototype, alternating |
| the application's `PhotoAnalyzer` (row, metadata, orientation, the thumbnails of the application's sizes, from the bytes of a JPEG) | done (commit `5dee61a2`) |
| `ImportIndex` (what the library has and what an earlier file of the import has: no analysis, no copy for a duplicate) | done, tested (`f695ef19`) |
| the writer: the copy into the library from the bytes (`LibraryFiles.write_bytes`), thumbnail files from the encoded JPEGs (`ThumbnailCache.import_encoded`) | done (`f695ef19`) |
| the commit stage on the existing semantics: `check_prepared_file()` and `import_ready()` are the old checks and registration, moved out of the per-file main-loop trip | done (`f695ef19`) |
| RAW read once: the sniffer, `RawReader`, the thumbnails and the development work on the bytes the reader has; the copy is written from them | done (`a30c68d1`). Not done: the thumbnails of a RAW file by `ThumbnailMaker`, and the JPEG of a pair read once (it is copied and read from the disk) |
| RAW+JPEG pairing as one function of the names (`RawJpegPairing`, tested) | done (`061bde00`). The walk of a folder is still in `WorkSniffer` |
| the equivalence matrix (`build-aux/bench/equiv-matrix.sh`) | done, 17 cases the same as the old import (`docs/import-v2-equivalence.md`) |
| the old stages deleted, v2 the only import: the feeder, its hash threads and reorder buffer, the import jobs, the per-file trip through the main loop, `ready_files` | done. Every kind of job goes through the pipeline, the camera's too (its files are made on the dispatcher thread, one at a time, as before) |
| `LibraryPhoto.import_create()` takes the row and the keywords; `ReadyForImport` carries what the main thread needs; a JPEG, a RAW file and a pair no longer make a `PhotoImportParams` for the registration | done (`ca1af715`) |
| a photo that is not imported after all takes its copies and developments with it (cancel, a thumbnail that cannot be written) | done (`2f54434c`) |
| `RawAnalyzer`: a RAW file alone from its bytes, thumbnails from the embedded JPEG by `ThumbnailMaker` | done (`7ec8fdfa`): RAW 108 to 113 files/s |
| `FolderWalk`: the rules of which files of a folder are taken, tested alone | done (`7637768e`) |
| RAW+JPEG pair from bytes: the JPEG read once, its thumbnails and its development row from the bytes | done (`51b0511b`): 91 to 113 files/s, CPU 40 to 29 ms |
| not done | videos and every format that is not JPEG or RAW (PNG, TIFF, WebP, HEIF, ...): `Photo.prepare_for_import()`, the interrogator and `PhotoImportParams` are still what imports them, and a JPEG that `ThumbnailMaker` cannot make thumbnails of (smaller than 512 px, say) and a pair with the Shotwell developer go that way as well. There is no corpus of those formats in the benchmark, and no way here to check videos beyond five synthetic ones, so they were not touched. `FileToPrepare` and the sniffer job are still there |

## 4. What the old pipeline gave while the new one was not there (to be kept as numbers to beat, not as the goal)

Three changes of the old import (the encode of the thumbnails in the worker, the area scaler for the two scalings, `docs/jpeg-thumbnail-findings.md`) took 3,000 real photos from **420 to 579 files/s (+38%)**, with thumbnails that are as near to a perfect reference as before (and nearer at 360 and 128 px). That is 75% of the floor and about 12% under what the prototype of the whole design did (650 to 664). What the new structure has to give on top of it is what is left in that gap: the read that is made once and not three times, the work that is not done on the main thread for each file, and the stages that do not wait for each other.

## 5. Targets

On this machine (an arm64 Docker VM with 18 CPUs; the corpora are in the page cache, so a cold read is not cold: a real disk or card will be slower and bound by reading, not CPU). Corpora: `real3k` (3,000 real JPEGs), `raw600` (600 RAW files, 11 cameras, 14 GB), `rawjpeg600` (600 RAW+JPEG pairs). `p8.sh` with `TEST_SET`, `TEST_N`.

| Case | Old import (`wip/full`) | with the changes of section 4 | v2, all of it (interleaved, 3 runs, other containers running) | Ceiling |
|---|---:|---:|---:|---|
| 1. JPEG | 420 to 435 files/s | 509 (this run) to 579 | **598** (581 to 607) | 767 floor (`floorbench`); 645 to 664 for the prototype; 677 to 695 for the headless driver of the v2 parts (no events, no tags, no main thread) |
| 2. RAW+JPEG | 38 pairs/s | 88 | **91** | not measured: the JPEG decode alone is 367 files/s, the RAW read and the copy come on top |
| 3. RAW | 94 files/s | 106 | **110** | not measured: read and hash is 790 to 1,000 files/s; 14 GB of copy come on top |

(The "with the changes of section 4" column is the build just before the pipeline, measured in the same runs as v2.) JPEG is 17% faster than the build before it and 40% faster than the old import. RAW and RAW+JPEG are 3 to 4% faster: their cost is in libraw's development of the DNG files and in the glycin encoder that writes the developed JPEG, and neither was touched. The disk was not what limited them here (a write of 7 GB takes 0.9 s in this VM; the page cache is warm).

55 of the 600 RAW files (one camera model) are skipped by the old import and have no embedded preview that libraw's `floorbench` can decode; which model, and whether v2 has to import them, is open. The prototype needs a RAW path and a pair path before the targets of 2 and 3 are anything but the old numbers.

## 6. Order of the work

1. The pure layer for JPEG (done up to `ThumbnailMaker`), with the `PhotoAnalyzer`.
2. The pipeline and a **headless driver** (like `docs/import-pipeline-prototype/proto.c` but made of the real parts): the reader pool, the analyzer pool, the writer, the reorder buffer and a committer that writes rows in batches, measured on `real3k` against the prototype's 650 to 664. This is what shows whether the structure costs anything.
3. The commit stage on the semantics of the application, behind the switch, folder import first. Equivalence with the old import on every corpus (`dbdiff.py`, the thumbnail comparison of `quality-tools/` with a stated tolerance, the sizes of the application's rule), duplicates inside a batch, failure injection (`SHOTWELL_FAIL_EVERY`, `SHOTWELL_SKIP_EVERY`), cancellation at every stage, a second import of the same corpus, 1, 4 and 32 threads.
4. RAW. 5. RAW+JPEG. Each measured against its own ceiling.
6. The other sources (camera, plugins, the monitor's auto import, the hash backfill), then v2 as the default and **the old stages deleted**, and the counts of section 1 taken again.

Each step is only kept if it is equivalent and not slower on its case; what each of them cost or gave is written here with the commit.
