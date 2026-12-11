# Import pipeline: a design from scratch

Status: proposal, 2026-11-30; building has started the same day (section 13, and `import-pipeline-v2-plan.md` for what exists and what is next). This describes the import pipeline that we would write if we started
over, with what we measured in `import-performance-plan.md` (section 13) and in the fork's
pull requests in mind. `import-performance-plan.md` is the way from the code as it is to a better one
in steps; this is where those steps are meant to end up, and what has to be true of it.

How to read it. Each claim is one of: **[measured]** (a number from a run, with the place it is
recorded), **[code]** (read from the source, not measured), **[proposed]** (a design choice), or
**[open]** (not known). "Plan 13.x" is a section of `import-performance-plan.md`; "PR n" and "issue n"
are `jbylund/shotwell` (the fork).

## 1. Why, and what it is not

The import has been made about 14 times faster for a library of 100,000 photos without changing its
structure (82 minutes on `mainline` to about 6, estimated, Plan 13.9). What is left is spread flat over
many small costs (Plan 13.7), and every one of them exists because of the structure: stages that each
find out again what the one before knew. That is the case for a different structure.

**Goals**

1. Every byte of a source file is read from the device once (section 3, P1).
2. The throughput is close to what the machine can do (P9, with the measured floor of Plan 13.10).
3. Less code, and the code is shared by everything that reads files into the library (section 6). This is a goal of its own and not a means to speed: the same job (reading the metadata, hashing a file, reading a picture, scaling it, making thumbnails, writing a file into the library) is done in 7 to 95 places of `src/` today (`import-pipeline-v2-plan.md`, section 1 has the counts), and the objects that carry the facts of one file from stage to stage are seven. It is measured by those counts and by the lines of `BatchImport.vala` when the old stages are deleted.
4. The result of an import does not depend on the timing of the threads (P11).

**Not goals**: a different database schema, different thumbnail sizes or cache layout, a different
meaning of "duplicate", a new user interface, or a change in what is written into the user's files.
Section 8 lists what must stay the same.

## 2. What we learned

The design follows from these. The numbers are for the benchmark container on a 32 thread machine (16
cores with SMT) with an NVMe disk; see `import-measurements/README.md` for how to repeat them.

| # | Finding | Evidence | Where it comes back |
|---|---|---|---|
| F1 | A cost that grows with the size of the library folder hid in the monitor: `FileInfoMap.find_match()` scanned every known file for each file created. With 117,000 files in the folder an import took 125.7 s instead of 31.5 s, 108 s of it in that call. Mainline imports RAW at 11 files/s in such a folder and 24 in an empty one. | Plan 13.1, 13.9; PR 53 | P8, P10 |
| F2 | The harness did not see it: it ran with the monitor off, and "main thread busy" counted only the import callbacks. | Plan 13.1 | P12 |
| F3 | A thumbnail was made by decoding the whole picture (16 MP) and scaling it. Decoding at the smallest DCT scale that has the pixels of the thumbnail is 5x for JPEG; the 720 px image that nothing stored cost another 20%. | Plan 13.1, 13.6; PR 54 | P5 |
| F4 | The embedded preview of a RAW file was decoded at full size, then copied, then scaled: 446 ms per file, 72% of the worker time. Decoding it at a reduced scale, from the bytes in memory: 25 ms, 8.85 s to 3.57 s for 400 files. | Plan 13.5, 13.6; PR 58 | P5 |
| F5 | The main thread opened every imported file again with exiv2, only to ask whether it has hierarchical keywords: 26% of its CPU. The worker already had the metadata. | Plan 13.1; PR 55 | P3 |
| F6 | A file was opened for its metadata 4 times (the feeder, the sniffer, the RAW development check, the developed JPEG) and read 2.3 times (hash 1, copy 1, metadata and previews 0.3). Every gexiv2 open copies each embedded preview. Reading it once per consumer is +11% for RAW in place (177 to 196 files/s). | Plan 13.3, 13.8; branch `joe/xxh3/04-parallel-hash` | P1, P3 |
| F7 | The feeder (one thread: read, hash, metadata) limited the RAW import to 45 files/s. XXH3 itself was 6% of its CPU; the cost was `read()` and the zeroing of page cache pages. Reads scale from 3.4 GB/s on one thread to 6.7 GB/s on 8; a hash thread that does only read and hash is 90% kernel. | Plan 13.2, 13.5 | P8 |
| F8 | A suspected copy of every block in the hash (`data[0:length]`) was wrong: Vala passes a pointer and a length. | Plan 13.8 | |
| F9 | Copying into the library is 43% of the worker time for RAW. An import of files that are in the library folder already does not copy (`copy_to_library && !is_in_library_dir`), and is 174 to 196 files/s against 112 to 123. | Plan 13.7 | P10 |
| F10 | The profile of the import as it is: kernel 28% to 56% (page zeroing, copies, locks), libc 18% to 30% (copies of previews), libjpeg 11% to 22%, all at 80 to 90% CPU use. | Plan 13.5, 13.7 | P1, P9 |
| F11 | The floor, measured: read once, XXH3, scaled decode, nothing else, 32 threads: about 1,400 JPEG files/s (CPU) and about 300 cold RAW files/s (the disk, 6.4 GB/s). The import is at 52% and 64% of it. | Plan 13.10 | P9 |
| F12 | In place, the disk is read 1.00x and `rchar` is 1.21x. In copy mode it is read twice (hash, copy), which is only cheap while the page cache holds the file. | Plan 13.3, 13.7 | P1 |
| F13 | Previews of the same RAW file come in several sizes (NEF 160x120, 570x375, sometimes 1632x1080, and the full size; CR2 160x120, 660x441, 5184x3456), but choosing the small one through exiv2 was slower (a second metadata open) and changed the pixels (95th percentile 8 out of 255). A preview can lie far into the file: one NEF's was read up to byte 17 MB. | Plan 13.3, 13.7 | P1, P5 |
| F14 | An intermittent difference in the results: 3 to 5 titles of 2,878 JPEGs get a `lang="x-default" ` prefix in one run and not in the next, in the old and the new build; 49 of 103,933 photos of one library have it. Probably a race in the metadata parsing under many threads. | issue 59 | P3, P11 |
| F15 | Tests of a new primitive found a real bug before any use: a generic Vala class that makes its Gee list in a field initializer gets it before the type of `G` is set, and the list stores pointers without a reference count. | PR 56 | section 10 |
| F16 | The things that made changes safe to make: a harness that imports the same corpus with two builds and compares the database rows and the thumbnails; corpora with duplicates inside the batch and with injected failures; run-to-run repeats to tell a regression from an existing flake. | Plan 13.5, 13.8; issue 59 | P11, P12 |
| F17 | Microbenchmarks understate the cost under load: the scaling of a thumbnail was about 6 ms alone and about 16 ms in the run (SMT, caches). A change has to be measured in the whole import. | Plan 13.1 | P12 |
| F18 | Every run so far started from an empty library. A cost that grows with the number of photos (the database, the sorted lists, the views) has not been looked for. | Plan 13.10 | P8 |

## 3. Properties

Each property has a reason, the evidence, and a test that says whether it is met. The target numbers
are for the machine above and are to be measured again on others.

### P1. Each byte is read once

- **What.** A source file is read from its device once. Hashing, metadata, the preview, the copy into
  the library and the thumbnails all work from that read. `rchar` divided by the bytes imported is at most
  1.05, and the disk reads (`read_bytes`) at most 1.0x.
- **Why.** On a card or a network share a second read is a second time at the slow speed (the plan's
  hypothesis H2, not tested above the page cache); on a library that is larger than memory it is a read from
  disk that the page cache could not save (F12). Every extra pass is also a copy through the kernel,
  which is the largest single cost in the profile (F10).
- **Design.** The read stage reads a file into one buffer in large blocks (1 MB; F7) and hashes the blocks
  as they arrive. The buffer is held until the file has been analyzed and written, so that the analyzer
  can parse the metadata and find the preview anywhere in the file (F13: it is not always near the front).
  This is the plan's Phase 2 (`import-performance-plan.md` section 5), with the memory held under a
  byte budget (P7). Files larger than the budget (videos, a 7 GB zip) take a streaming lane: hash and
  copy while reading, and the metadata from what has been read so far.
- **Test.** The import records bytes read from the device and through `read()`; the test fails above the
  limits. In place it is 1.21x today (F12).
- **As built (2026-12-05, the safe round).** A file at or under `LARGE_FILE_MB` (512 MB; `SHOTWELL_LARGE_FILE_MB`
  in a benchmark build) is read whole, as above. A larger one is streamed (`ImportStages.stream_member()`): the
  reader claims the names of its unit in the folder of the file's modification time (a download's: its job's
  time), writes each block into the claimed file as it hashes it, and holds nothing in the budget. The claim goes
  with the unit's first `FileFacts` until the write takes it, and is deleted if it does not (a duplicate, a
  refusal, an error, a cancel). A photo is analyzed from a mapping of its copy (`MappedFile`), and a video's
  metadata is read from the copy. The write moves the unit when the date of its metadata gives another folder
  than the guess. A camera file above the size is downloaded straight into its claimed name
  (`BatchImportJob.download_to()`, `gp_file_new_from_fd`) and hashed from there. Measured on two 700 MB videos
  (bench set `large-video`): peak memory 1,502 MB before, 104 to 118 MB streamed (85 to 91 MB before the import
  starts); a folder import reads 1,400 MB (`rchar`) for 1,400 MB of files. A download is read once more from its copy, for
  the hash (2,800 MB `rchar`, 1,400 MB from the disk). A file above the size that is not copied is read once
  for its hash, and a photo of it once more (mapped) for its analysis.

### P2. The hash is made during that read, and is cheap

- **What.** XXH3-128 of the whole file, made on the blocks as they arrive. An MD5 is made only when a
  row of the library that has no XXH3 could be this file (`LegacyHashes.may_match()`,
  `xxhash-migration-plan.md` section 6), which is never in a converted library.
- **Why.** The hash is 6% of a feeder's CPU (F7); the reading is the cost. The full-file hash is the identity
  of a file for duplicates, tombstones and the moved-file detection of the monitor, so it stays.
- **Design.** [proposed] A hash of parts of a file would read less and would change what a duplicate is
  (Plan 13.3); it is not part of this design.

### P3. The metadata is parsed once, and carried with the item

- **What.** One parse of the metadata per file, from the buffer (gexiv2 `open_buf`, libraw
  `open_buffer`; both exist). The parsed object travels with the item through the analyzer and the
  commit; nothing opens the file again to read a tag. The thumbnail hash, the keywords, the orientation, the
  date and the previews are all read from it.
- **Why.** Four opens per RAW file became two for +11% (F6); the main thread's re-read was 26% of its CPU
  (F5); each gexiv2 open copies every embedded preview.
- **Design.** [proposed] A `FileFacts` object (size, mtime, hash, parsed metadata, the list of previews with
  their offsets and sizes) built by the read stage and read by everything after it. The parsing runs on a
  pool, not on the main thread.
- **Test.** A counter of metadata parses per imported file is 1 (2 for a RAW file that gets a developed JPEG
  whose own metadata is read), and the import fails a test above it.
- **Open.** [open] Whether exiv2 parsing of XMP is safe on many threads (issue 59, F14). If it is not, the
  parse is serialized or guarded, and the results must be the same in every run (P11).

### P4. What is derived from the file is a pure function

- **What.** One function, `analyze(facts, buffer) -> Analysis`, makes everything that the import stores for
  a photo from the file: the `PhotoRow`, the orientation, the dimensions, the three thumbnails, the
  bytes of the developed JPEG of a RAW file, the keywords. No database, no files, no threads, no globals.
- **Why.** It is what every reader of files into the library needs (section 6). It can be tested with
  fixtures, compared old against new on a corpus (F16), and run on any thread.
- **Test.** Golden tests: the same input gives the same `Analysis`, bit for bit, in every run.

### P5. One decode per photo, at the smallest scale that is enough

- **What.** A thumbnail never needs the picture at full size. The decoder is asked for the pixels of the
  largest thumbnail (512 px) at the smallest DCT scale that has them (1, 1/2, 1/4, 1/8). One function makes
  the three thumbnails of a decoded picture, and one function gives their sizes. There is no 720 px
  intermediate.
- **Why.** F3 (5x for JPEG, 20% more for the intermediate), F4 (RAW preview, 446 ms to 25 ms).
- **Design.** As built (the thumbnail round, 2026-12-07):
  - **The sizes.** `ThumbnailCache.thumbnail_sizes()`: each of 512, 360 and 128 is a best fit of the picture
    as shown, and a picture smaller than a size is enlarged to it. A second rule (each size fitted to a 720 px
    fit of the picture) gave a size 1 px different on one side for 2,460 of 13,754 photos of the check sets;
    the owner chose the direct fit, which keeps the picture's aspect closer.
  - **The thumbnails.** `ThumbnailMaker.make()`: each size from the smallest picture at hand that has at
    least its pixels (the picture, or a thumbnail made smaller from it); a size larger than the picture from
    the picture. One scaler, `ThumbnailMaker.scale()`: made smaller, an area average
    (`JpegScaled.scale_area()` for 8 bit RGB, `HYPER` for a picture with alpha or more bits); made larger,
    `BILINEAR`. For P8's photo (357x233 to 512 and 360, one thread) `BILINEAR` takes 0.46 to 0.51 ms and
    `HYPER` 2.24 to 2.54 ms, and they differ by 0.93 of 255 on average.
  - **The decodes.** Only how the picture is decoded differs: a JPEG, and the camera JPEG or the developed
    JPEG of a RAW file, by libjpeg at the DCT scale (`ThumbnailMaker.decode_jpeg()`); a RAW file's preview
    or development that is not a JPEG, and any other format, by glycin; a video's frame by the video reader.
    Each gives its picture to `ThumbnailCache.make_thumbnails()`, which is `make()` with the sizes.
  - **Pixels.** Against the paths it replaced, by set (mean of 255 / the worst thumbnail's mean): JPEG,
    RAW previews, the camera JPEG of a pair, `jpeg24` 0 / 0; P8's enlarged photos 1.60 / 2.72; other formats
    0.76 / 3.84; videos 0.80 / 0.95; damaged JPEGs (decoded by glycin) 0.13 / 0.46; a RAW file developed by
    Shotwell with its JPEG 2.27 / 4.21 (its development was decoded whole and shrunk with `BILINEAR`; it is
    a JPEG like any other now). The checks compare thumbnails at `THUMBNAIL_TOLERANCE=5`, the worst
    thumbnail's mean rounded up (`import-v2-thumbs-report.md`).
- **Security.** [open] The libjpeg decode runs outside glycin's sandbox (PRs 54 and 58 say so). It is an
  explicit choice, not an accident: what libjpeg cannot turn into RGB goes to glycin.
- **Test.** `thumbnail-maker-test`: the thumbnails of a picture smaller than a size, and the scaler
  against gdk-pixbuf's area average. The checks: every thumbnail has the size of the base's, and its pixels are
  within the tolerance.

### P6. A duplicate is found before anything is written

- **What.** The decision "this is already in the library" is made from the hash, against an in-memory
  index, before the copy is written or the thumbnails are made. No database call on a hot path.
- **Why.** Today it is made on the main thread, per file, which is why the hash had to be made in the feeder
  before the main thread could see a file. With the index the main-thread step in the middle of the pipeline
  goes away. A duplicate costs one read and one hash, nothing more.
- **Design.** [proposed] An index loaded when the library is opened: hash to photo, video, tombstone, with the
  state (online, offline, trashed). It answers the questions of `process_prepared_files()` (duplicate,
  trashed, offline, tombstone) and of the camera page ("is this preview already imported": a hash of the
  thumbnail), and the monitor's moved-file detection, from the same data. It is updated by the commit stage.
  Duplicates inside the batch use a first-wins rule on the order of the files (P11).
- **Not in this design.** A skip of known files by path, size and mtime before reading (a re-import of
  the same folder reads nothing) is a cheap addition to the same index and is listed as P15.
- **Test.** The results equal those of the `PhotoTable` duplicate queries on a test database (plan C3), and
  the corpus with 50 duplicates in the batch gives the same winners as the old import.
- **As built (2026-12-05).** No index outlives an import. `ImportIndex` is made when an import starts, from the
  XXH3 of every photo and video of the library in any state (`PhotoTable`/`VideoTable.get_all_xxh3()`), and it
  knows the first file of each contents in the import. A worker leaves a file alone (no analysis, no copy, no
  thumbnails) whose contents it has; the read and the hash are still made (P15 is not built). The committer, on
  the main thread and in file order, asks the database once per file what a duplicate means:
  `DatabaseTable.get_duplicate_row_ids()` (the path, or the same XXH3, or the same MD5 for a legacy row; the name
  and the format of the file do not count), then the trash and the offline photos and videos in memory. A later
  file of the import is reported as a duplicate of an earlier one only once that one is imported. The camera
  page asks the thumbnail hashes of all its previews in one query per refresh
  (`PhotoTable.get_thumbnail_duplicates()`), at most 5 refreshes a second. The monitor has its own index
  (`library-monitor-discovery-notes.md`).

### P7. Memory and queues are bounded, and everything can be cancelled

- **What.** The bytes held by files that are read and not yet written are limited by a byte budget; every
  queue is bounded; every wait can be cancelled; a file larger than the budget is let through alone.
- **Why.** The reader runs ahead of the writers, and an unbounded lead is a queue that grows (and, with a
  copy, a file that is evicted from the page cache before its copy). In the old import the queue of
  prepared files grew to 1,300 entries in a run of 3,000 files, which cost nothing only because the entries
  are small (Plan 13.5; the byte budget is the answer for files that are not).
- **Design.** [proposed, mostly built] `ByteBudget` (`acquire()`, with an optional cancellable), `BoundedQueue` and
  `ReorderBuffer` (`take_until` for a consumer that has to hand on what it has when the next result is late):
  PR 56, PR 57, `joe/xxh3/04-parallel-hash`. A hold on the budget is released exactly once, also when the
  file is dropped (`BudgetHold`). As built: a file above `LARGE_FILE_MB` is streamed (P1) and holds nothing in
  the budget, so the one file larger than the budget that the budget lets through is at most 512 MB. The readers
  and the workers are two `GLib.ThreadPool`s, whose queues have no bound: an item takes one of 3N read slots
  before it goes to the N readers and one of 3M work slots before it goes to the M workers (a `ByteBudget`
  counted by one, which wakes on a cancel), so at most 3N items are in the read stage and 3M in the work stage
  (`import-v2-split-report.md`, step 3).
- **Test.** Peak memory in a long import is below the budget plus a margin; cancelling at any stage leaves
  no partial copy, no thread, no held budget.

### P8. The cost of a file does not depend on how many files there are

- **What.** The time per imported file is the same for an import into an empty library, into a library of
  100,000 photos, and next to a folder of 100,000 files, and does not grow during the import.
- **Why.** F1 was exactly this and was not seen for as long as the runs used a small folder. F18 is the
  part that is not checked: the database, the sorted lists and the views.
- **Design.** [proposed] No per-file scan of anything that grows: the index is a hash table; the commit
  stage inserts in batches into the sorted lists and the views; the monitor is told what the import wrote
  (P10) and does not match each created file against all the files it knows.
- **Test.** [open, to be written first] The same 3,000 photos imported into libraries of 0, 10,000 and
  100,000 photos, and the rate per 10,000 photos of the whole library import. A flat curve is the
  evidence; the first number in this table that we do not have.
- **As built (2026-12-06).** A photo finds its event in one step: the flush asks `ImportEvents`, which keeps
  the events of the import's roll by the day of their earliest photo (`EventDay`), for the events whose day
  holds the photo's time, and takes the first one made, as the walk over all of them did (1.28 million day
  tests at P8 before, none now). It is kept current when a user changes the import's events while it runs
  (`metadata:time` alterations, an event removed). Each event's photos join it in one call
  (`MediaSource.set_many_to_event()`), so the event's signals come once for each event of a flush.

### P9. The import runs at close to the floor

- **What.** At least 80% of the floor of `floorbench` (read once, hash, scaled decode, on all threads) for
  JPEG, and at least 85% for a cold RAW import, which is the speed of the disk.
- **Why.** F11: 52% and 64% today. The distance that is left is work that the floor leaves out (three
  thumbnails to encode and write, the developed JPEG, the database), and a design that does that work with
  fewer hand-offs and fewer copies should not lose more than 20%.
- **Design.** The read stage has a pool sized by the device (P14); the analyzer has a pool of the size of
  the CPU (the threads of one core after the first help: 16 threads gave 860 JPEG files/s and 32 gave
  1,349); the encode is in the process (no loader process and no shared-memory copy); the writes are
  batched; the kernel's cost of reading is reduced where it can be (P13).
- **Test.** `floorbench` and the import run on the same corpus, cold and warm; the ratio is in the report.
- **Measured (2026-12-08, the Mac's bench container, 18 CPUs, `real3k` cold).** `floorbench` with every step
  (read, hash, scaled decode, the three thumbnails encoded and written, the copy) uses 77 to 82 CPU seconds and
  takes 4.74 to 5.71 s; the import (`joe/fork-composite` at `e3ea8ac4`, 18 workers) uses 79.4 CPU seconds and
  takes 4.74 s. The import does no CPU work there that the floor does not, as far as this measures, and is at
  about 91% of 77 CPU seconds over 18 CPUs (4.3 s). The decode is 64 of the 77. The RAW sets are not measured
  against their floor yet: the Mac's disk varies too much from run to run.

### P10. The main thread only commits

- **What.** The main thread applies batches: one database transaction, one insert into the collections and
  the views per batch, the progress. It reads no file, hashes nothing and asks the database nothing per file.
  Its busy fraction in an import is below 10% (30% to 40% today in a fast import, Plan 13.6, 13.8).
- **Why.** F5, and 10% of its CPU is the insert of a row per photo (`photo_table_add`, Plan 13.8).
- **Design.** [proposed] The commit stage receives `Analysis` objects in file order (the reorder buffer)
  and applies them in groups.
- **Test.** The counters of the main thread include everything that runs on it, not only the import
  callbacks (F2).
- **As built (2026-12-05).** The main thread reads no file and hashes nothing, but it does ask the database per
  file: `decide()` (in file order, from the reorder buffer) with one duplicate query, then the row of each
  imported file (`LibraryPhoto.import_create()`, `Video.import_create()`). The rows go into the collections in
  batches, every 125 ms (`ImportHandOver.flush()`); the hand-over holds at most 512 photos not yet reported, and
  the committer takes no outcome while it is full (2026-12-06; at P8 the most held is 316, 155 MB of previews,
  measured). The rows that one tick of the delivery commits (`ImportPipeline.deliver()`, a 10 ms budget; about 42
  rows a tick at P8 with 12,000 files) are written in one transaction, which the tick's end commits
  (`ImportCommit.end_tick()`), not one transaction per row. It is one a tick because a tick is one callback of the
  main loop: no other code of the main thread runs while it is open, so a user's edit never joins it, and its size
  is bounded by the tick's budget. The flush keeps its own transaction for the events. A constraint error fails only its file; any other
  database error stops the program. A crash loses the rows of the open tick; their copies and thumbnails are in the
  journal and are deleted at the next start. The statements that run once per file or per event are prepared once
  and kept on the main thread (`DatabaseTable.statement_of()`), so an import prepares about ten statements, not
  three per file. At P8 (3,000 files into a library of 100,000) the
  main thread's callbacks take 1.76 s of an import of about 1.8 s, so it is not below 10%. The developer of a RAW
  file is the one its worker chose and developed (`RawDevelopment.make()`): the committer gives that development
  to the photo as it is (`Photo.set_import_development()`), so no photo is developed on the main thread at
  import.
- **As built (2026-12-07), the flush and the main thread's share.** The flush gives the batch's photos their events
  before it announces them (`Event.generate_many_events()`, then `import_many()`): each photo joins its event
  unannounced (`MediaSource.join_many_unannounced()`), so no photo passes through "No Event" and no per-photo
  `metadata:event` alteration is sent. The event id is still written by one `UPDATE` a photo at the flush, not in the
  row's `INSERT`: the event is decided at the flush, after the user may have edited the events. The tag index is
  made once for the photos with keywords of a batch, and again only if they added tags. At P8 (12,000 files into
  100,000, rhonas) the main thread's callbacks take 0.156 ms a file, 59% of the import (0.202 ms and 76% before,
  measured), and the main thread's samples in the import are:

  | What | Share |
  |---|---|
  | The flush (events 4.3, `import_many` 7.4, the events branch 2.5, the rest) | 24.9% |
  | The delivery tick (`INSERT` 9.7, duplicate query 4.8, the tick's commit 3.6, items freed 2.7) | 24.2% |
  | The main loop with nothing named below (wakes for the delivery, a guess) | 17.1% |
  | GTK's frame clock (the benchmark's software renderer) | 13.9% |
  | The library monitor (start-up walk 5.4, events 4.4, info completions 3.9) | 13.7% |
  | The rest | 6.2% |

  The main thread uses about as much CPU as before (0.78 CPUs): what the callbacks free goes to the monitor's
  deferred work and to the main loop's wakes (`import-v2-main-thread-report.md`).

### P11. The result does not depend on the timing

- **What.** The same files give the same rows, the same thumbnails (bit for bit), the same winners among
  duplicates and the same order, in every run and at every thread count.
- **Why.** A change cannot be checked otherwise (F16), and issue 59 (F14) shows what it looks like when it
  does not hold: 49 titles of 103,933 are different from what the file says, and different in every run.
- **Design.** Sequence numbers from the enumeration; results put back in order before the commit; no
  shared mutable state in the analyzer (P4); a first-wins rule among duplicates by sequence number.
- **Test.** The equivalence run of section 9 on every corpus, twice, and a run at 1, 4 and 32 threads.

### P12. It can be measured, in every build

- **What.** The counters are part of the code, not behind `-Dbenchmark`: per stage busy time, bytes read,
  reads per file, metadata parses per file, decodes per file, queue lengths, held budget, main thread time.
  A run with the library monitor on, a big folder and a library that is not empty is a test, not an option.
- **Why.** F2, F17, F18. Three of the largest findings (F1, the scale of the decode, the feeder) were seen
  only after the harness was changed to see them.
- **Design.** [proposed] The harness of `import-measurements/` (`scenario.sh`, the perf and timeline
  modes, `dbdiff.py`, `cmp.py`, `floorbench.c`) moves into the tree with the code.
- **As built (2026-12-05).** The counters (`BenchCounters`) and the hooks of the tests are compiled only into the
  benchmark build (`-Dbenchmark`, `#if BENCHMARK`), not into every build. The harness is in the tree, in
  `build-aux/bench` (`run.sh`, `equiv-matrix.sh`, `crash-check.sh`, `observers.py`, `invariants.py`) and
  `docs/import-measurements` (P8).

### P13. The cost that the kernel charges for reading is looked at on purpose

- **What.** Reading through the page cache costs a copy and the zeroing of every page that is allocated;
  with 80% of the CPU in use, the kernel was 28% to 56% of it (F10), and the hash threads are 90% kernel.
- **Design.** [open] Whether `O_DIRECT` (reads straight into the buffer of P1, with io_uring or a few
  threads) removes most of it. It fits the design (the file is held in memory anyway, and nothing reads
  it again), and it does not fit everywhere: some sandboxes block io_uring, some file systems refuse
  `O_DIRECT`, and a file that is not in the page cache is not there for a later look at it. An experiment on
  `floorbench` first.

### P14. The degree of parallelism follows the device

- **What.** A read pool per source device: one or two threads for an SD card or a share (the plan's 1 to 2),
  four to eight for an NVMe disk (6.1 GB/s on 4, 6.6 on 8, F7), one for a camera (gPhoto is not thread safe).
  The analysis pool has the size of the CPU. The two do not share a limit, so a slow source does not starve
  the CPUs and a fast one does not need 31 threads that wait.
- **Design.** [proposed] The device of a source is found (or set by the source); `SHOTWELL_HASH_THREADS` of
  today becomes a default per device kind. [open] How to tell a card from a disk reliably.
- **As built (2026-12-08).** Two pools: the readers (`READ_THREADS` = 4, `SHOTWELL_HASH_THREADS` in a benchmark
  build) read each file and hash it, and the workers (`get_work_threads()` = 1.5 x CPUs, `SHOTWELL_IMPORT_WORKERS`)
  analyse it **and write the copy and the thumbnails**. So the workers are not sized by the CPU alone: a worker
  that waits in `write()` does not use its CPU, which is why there are 1.5 for each CPU. A sweep of readers 4, 8,
  16 against workers 9 to 54 on the Mac (18 CPUs, measured): `real3k` is fastest at workers = CPUs (9: 8.3 s,
  18: 4.7 s, 36: 5.0 s) and does not depend on the readers; for `raw600` and `rawjpeg600` 9 workers are too few,
  and 18 to 54 workers and 4 to 16 readers differ by less than the disk's noise (up to 2x from run to run). The
  values of the build the owner runs come from the same sweep on rhonas: the most workers that any set uses
  productively, plus 1 or 2.
- **Idea [proposed, not measured]: a writer pool.** Take the library's writes (the copy, the thumbnails) out of
  the workers into a pool of their own, so that each pool follows one resource: readers the source's read
  throughput, workers the CPUs (exactly, since they would no longer wait on the disk), writers the library
  disk's write throughput. The tuning would then not depend on the mix of files: JPEG wants workers = CPUs,
  while RAW, with large copies, may want more. The cost is one more hand-over, and the bytes of a file held
  until its writer is done. [open] Whether rhonas's sweep shows a knee for RAW above that of JPEG; if both are
  near CPUs + 2, the two pools are enough.

### P15. A known file is not read again

- **What.** A file whose path, size and modification time are those of a photo of the library is skipped
  before it is read.
- **Why.** Today the hash is made before the check by path (the check is on the main thread), so a re-import
  of a library reads all of it. An import of a folder that was imported before is common (a card that was
  imported in part).
- **Design.** [proposed] The same index as P6, keyed by path as well; the rule is the one of the library
  monitor's moved-file detection (`library-monitor-discovery-notes.md`).
- **Risk.** [open] A file that changed and kept its size and mtime. The monitor accepts the same risk.
- **As built (2026-12-05).** Not built. A known file is read and hashed; only the analysis and the write are
  skipped (P6). A file refused by its name (not a photo or a video) is refused by the listing and not read.

### P16. Writes are few, together, and told to the monitor

- **What.** For a photo that is copied: the copy; for every photo: three thumbnails and, for a RAW file, the
  developed JPEG (3.8 MB on average in the sample); the metadata of that JPEG. They are written by one stage,
  in batches, and the monitor is told which files this import wrote, so that it does not take them for new
  files.
- **Why.** F1, and `.goutputstream-*` files in the library folder produced thousands of "attribute changed
  event for unknown file" warnings in the real import.
- **Design.** [proposed] A single suppression mechanism for the monitor (today a blacklist of files, used in
  several places) replaced by "the import's manifest". In place is a writer that does not write the copy;
  nothing else differs.
- **As built (2026-12-05).** A worker writes each unit when it is done with it, not in batches: the copy (or the
  download) and the camera JPEG of a pair in one call (`LibraryFiles.write_unit()`), the development of a RAW
  file, and the thumbnails under the id that the row is to have. The monitor's blacklist stays: the files are on
  it from their names on, until the photo is in the collections. What an import wrote is in its journal
  (`ImportJournal`), so that a failed unit, or a crash, can be undone (`ImportMadeFiles`). Every file is written
  in place, under its claimed name, so no temporary file is left next to it: the copy with
  `FileUtils.set_contents_full()` and `NONE`, a thumbnail with its own `open()` and `write()`
  (`set_contents_full()` made P8 7% slower for the thumbnails, `import-v2-safe-report.md`, step 3).
- **As built (2026-12-07), the monitor.** A file that the import writes as a new file of the library (the copy,
  and a pair's camera JPEG, named by `LibraryFiles.claim_unit()`) is held: `LibraryMonitor.blacklist_new_file()` puts it on
  the blacklist and in a set of held files. The monitor drops a held file's events (all but a move) before it asks
  for the file's info or looks at its map (`DirectoryMonitor.is_held()`). When the file leaves the blacklist (5 s
  after the photo is in the collections), the monitor asks for its info once (`DirectoryMonitor.reread()`) and puts
  it in its map, so that an edit by another program after that is seen as before (measured: three files edited
  after an import into a library of 12,000 give the same result as without the hold). At P8 (3,000 files, the Mac)
  592 of the 618 events in the import's window are dropped (measured). Other blacklisted files (an edit of the
  program's own, a rename) are not held: their events are read as before. A RAW file's development is held too (`5e8aa1b7`): its name is
  blacklisted as a new file and held in the unit's record when the worker names it (`RawDevelopment.make()`).

### P17. One failure does not stop the others

- **What.** The classification of `ImportResult` stays. A file that cannot be read, decoded or written is
  reported with its reason and skipped; the rest goes on; a partial copy is removed; cancelling leaves no
  half-written file and no row.
- **Test.** The corpus with every 7th file failed and every 11th skipped (`SHOTWELL_FAIL_EVERY`,
  `SHOTWELL_SKIP_EVERY`) gives the same imported set and the same failures as the old import (done for the
  current changes: 244 imported, 106 failures).

### P18. It reads from anything that has files

- **What.** The same pipeline reads a folder, a camera, a plugin's source, and the files that the library
  monitor finds, and does the same for each: read once, hash, analyze, commit. A source differs only in how
  it enumerates, how it opens an item and what it allows (a camera: one reader at a time).
- **Why.** Section 6.

## 4. The pipeline

```
 Source ──items──▶ KnownFilter ──▶ Reader pool ──buffer, hash──▶ DuplicateCheck ──▶ Analyzer pool
 (folder, camera,    (P15: path,      (P1, P2, P14:                (P6: in-memory      (P3, P4, P5:
  plugin, monitor)    size, mtime)     1 MB blocks, budget)          hash index)         metadata once,
                                                                                           1 decode, 3 thumbs)
                                                                                                │
                              Committer (main thread, P10) ◀── ReorderBuffer (P11) ◀── Writer ◀┘
                              one transaction, batched views     file order            (P16: copy if asked,
                                                                                        thumbnails, developed JPEG)
```

Three stages that do work (read, analyze, write) and one that commits, against the seven job classes and four
queues of the code today: `WorkSniffer`, `PrepareFilesJob`, `PreparedFileImportJob` and `ThumbnailWriterJob`
with `ready_files`, `ready_thumbnails`, `display_imported_queue` and `ready_sources` [code].

**The life of a file** (a RAW file, copied):

1. The source enumerates it: path, size, mtime, a sequence number.
2. The known filter drops it if the library has the path with that size and mtime (P15).
3. A reader allocates a buffer of its size under the budget, reads it in blocks, and hashes each block as it
   arrives. The duplicate check looks the hash up in the index: a duplicate frees the buffer and is reported.
4. An analyzer parses the metadata from the buffer once, finds the preview (an offset and a size in the
   metadata), decodes it at the smallest scale that has 512 px, makes the three thumbnails and the bytes of the
   developed JPEG, and builds the row.
5. A writer writes the copy from the buffer (not for an import in place), then the thumbnails and the
   developed JPEG, tells the monitor, and releases the buffer and the budget.
6. The reorder buffer hands the results to the committer in file order; it inserts the rows of a batch in
   one transaction and updates the views.

A file is read from the device once in step 3. Nothing after it reads the file: not for the hash, not for
the metadata, not for the preview, not for the copy.

**As built (2026-12-06).** There is no known filter (P15). The listing (`ImportList`) walks the folders, pairs
the RAW files that it finds with their JPEGs, and refuses a file given by itself that is not a photo or a video by
its name; a camera's files are downloaded into memory one at a time, in order, by the thread that hands the units
out. A camera's pairs are found once, by its page, which gives the job of a RAW file its JPEG's job
(`BatchImportJob.get_paired_job()`). The settings that name the files in the library are read once, when the
import starts (`LibraryFiles.Naming`), so a change during an import takes effect at the next one.
The duplicate check is the first thing the analysis does (`LibraryImportStages.analyze()`, against
`ImportIndex`). The committer (`ImportCommit`) decides each file with `ImportDecision.decide()`, asks the
database (P6, P10) and makes the row; `ImportHandOver` gives the rows to the observers and the collections, and
`BatchImport` keeps the listing, the progress and the signals. The comment at the top of
`src/import/ImportPipeline.vala` describes the threads.

**Failure and cancellation** at any step release the buffer and the budget (the hold of P7) and report the
file; the writer removes what it has written for that file.

**Large files and videos**: above `LARGE_FILE_MB` the reader streams (hash and copy as it reads), and the
analysis reads the copy: a photo's bytes through a mapping, a video's metadata and preview frame (GStreamer) from
the file (P1, as built). Below it, a video is read whole and its preview frame read again from its copy, as
before: videos are 0.1% of the files and 4% of the bytes of the library that this was measured on (about 47 GB of
1,087 GB are video, zip and other).

## 5. Interfaces [proposed]

**Out of date.** What was built is `ImportPipeline<S, A, W>`, `ImportItem<S, A, W>` (the one record of a unit in flight: its reads, its analysis, what was written, its error), `ImportStages<S, A, W>` (with `member_count()`, `member_path()` and `wants_member()` for the members of a unit), `FileFacts`, `PhotoAnalyzer`, `ImportIndex` and `ImportDecision.decide()`, not the `ImportSource`, `Decoder` and `HashIndex` sketched below; the folder, the camera and the benchmark's lazy jobs all give `ImportRequest`s through `ImportList`, and no common source interface was needed. The threads of the pipeline, what each may touch, how `write()` is undone and how cancel works are described at the top of `src/import/ImportPipeline.vala`; read that, not this section.

Sketches in Vala; the point is how few they are.

```vala
// A source of items. A folder, a camera, a plugin and the monitor each implement it.
public interface ImportSource : Object {
    public abstract Gee.Iterator<ImportItem> enumerate(Cancellable? c) throws Error;
    public abstract InputStream open(ImportItem item, Cancellable? c) throws Error;
    public abstract int max_readers { get; }          // 1 for a camera, the device default otherwise
    public abstract bool is_in_library { get; }       // no copy
}

public class ImportItem { public int64 sequence; public File? file; public string name;
                          public int64 size; public int64 mtime; }

// What is made of one file (P3, P4). Immutable once made.
public class Analysis {
    public PhotoRow row;  public Thumbnails thumbnails;  public Bytes? developed_jpeg;
    public PhotoMetadata metadata;  public Gee.Set<string>? hierarchical_keywords;
}

public interface Decoder {                            // P5
    public abstract Pixbuf? decode_scaled(Bytes jpeg, int min_width, int min_height);
}

public class HashIndex {                              // P6, P15
    public Match? find(string xxh3);   public Match? find_by_path(string path, int64 size, int64 mtime);
    public void add(Analysis analysis);
}

public Analysis analyze(FileFacts facts, Bytes buffer, Decoder decoder) throws Error;   // P4
```

`BlockReader`, `ByteBudget`, `BoundedQueue` and `ReorderBuffer` are the primitives that exist (PR 56, PR 57).

## 6. Who gets to share it

| Reader of files into the library | Today [code] | In this design |
|---|---|---|
| Import of a folder (`BatchImport`) | its own hash, metadata, decode, queues | Source = folder |
| Import from a camera (`ImportPage`, `DiscoveredCamera`, about 2,800 lines) | its own preview hash, metadata, decode, loop (issue 4934, `camera-import-pipeline-plan.md`) | Source = camera, one reader; the preview of an item is an `Analysis` of a part |
| Plugin imports | through `BatchImport` | Source = plugin |
| The library monitor (change detection, moved files, auto-import) | `md5_file` in two places, its own snapshot | the index of P6; auto-import is a Source |
| The hash backfill (`HashBackfill`) | reads whole files to hash them | the reader stage with the hash only |
| Reimport of a changed file; regenerate thumbnails | their own reads | `analyze()` on a buffer |
| Tests and benchmarks | the harness with `-Dbenchmark` | the same code, counters always on |

A search of `src/` finds 25 calls of `read_metadata()`, 13 places that hash a file, 17 reads of a picture
(`scaled_read`, `unscaled_read`) and 55 uses of the sniffer classes [code]. The hope of this design is
that most of them become calls of the three things above, and that is the simplification; the count of
lines is not predicted here.

## 7. What it does not change

The plan's section 9 stays the rule, and the equivalence test of section 8.3 of the plan is how it is
checked:

- The meaning of a duplicate: the full hash, the thumbnail hash for rows that have no full hash, duplicates
  inside a batch, tombstones, offline and trashed photos (resurrected, not imported twice).
  **As built (2026-12-05):** the full hash (XXH3, or MD5 for a legacy row) or the path; the format by the file's
  name does not count (the owner's, one-way round). The import does not match by the thumbnail hash; the camera
  page does, to hide what is imported. A tombstone of a file that is imported is resurrected.
- The pairing of a RAW file with its JPEG, the three developers (`CAMERA`, `EMBEDDED`, `SHOTWELL`) and
  the choice between them.
- The import roll and the events, the tags (hierarchical keywords included, PR 55), the ratings and titles
  that are read from the file (and issue 59 fixed, not copied).
- The sizes of the thumbnails and where they are stored, and the DB schema (version 25 with the XXH3
  columns).
- The user's files: nothing is written into them but what is today (the developed JPEG next to a RAW file,
  the metadata that the user asks for).
- The plugins' interface, and the serialized access to a camera.

## 8. How it is tested

| Check | Method | Target |
|---|---|---|
| Reads (P1) | bytes through `read()` and from the device, divided by the bytes imported | at most 1.05 and 1.0 |
| Equivalence (P11, P17) | the same corpus into two libraries, the old import and the new one; compare the database rows (all columns that are not ids or times), the thumbnails (pixel for pixel), the tags, the events; a corpus with duplicates in the batch; one with failures injected; one with RAW+JPEG pairs; a second import of the same corpus | identical |
| Determinism (P11) | the same corpus twice, and at 1, 4 and 32 threads | identical |
| Speed (P9) | `floorbench` and the import on the same corpus, cold and warm | 80% (JPEG), 85% (cold RAW) of the floor |
| Constant cost (P8) | 3,000 photos into libraries of 0, 10,000 and 100,000 photos; the rate per 10,000 photos in a whole-library import | within 5% |
| Folder size (P8) | the same with 117,000 files in the library folder and the monitor on | within 5% |
| Main thread (P10) | busy fraction including everything that runs on it | below 10% |
| Memory (P7) | peak RSS in a long import | budget plus a margin |
| Cancellation (P7, P17) | cancel at each stage | no partial copy, no row, no thread, no held budget |
| Pieces (all) | unit tests for the primitives, the decoder, the index and `analyze()` (golden), with the tests run under `MALLOC_PERTURB_` | pass |

The harness of F16 is the way the old code is kept as the reference while the new one is built.

## 9. How to get there

Not a rewrite in one piece: the same components as the plan's track C (`import-performance-plan.md`
section 8.2), in the order that gives something at each step, each behind a switch until the last
two, each checked with the equivalence run.

| Step | What | Status |
|---|---|---|
| M0 | The measurements and the harness: the counters, `scenario.sh`, `dbdiff.py`, `floorbench` | done (`import-measurements/`) |
| M1 | The primitives: `BlockReader` (C2), `BoundedQueue` and `ReorderBuffer` (C4), `ByteBudget` | done (PR 56, PR 57); `ByteBudget` from the camera pipeline |
| M2 | The decode at a reduced scale, for JPEG and for the preview of a RAW file (P5) | done in the fork (PR 54, PR 58); behind the `Decoder` interface later |
| M3 | Hash and read in parallel under a budget; metadata read once (P1 partly, P2, P3 partly) | done in the fork (`joe/xxh3/04-parallel-hash`, two commits) |
| M4 | `FileFacts`: one object per file (hash, size, mtime, metadata, previews) that the stages share | next; it is also the way to start P3 for the whole path |
| M5 | The in-memory index, the known filter (P6, P15), the same for the monitor | |
| M6 | The reader that holds the file in memory and the pure `analyze()` (P1 fully, P4), with the new commit stage (P10) and the monitor manifest (P16), behind `SHOTWELL_IMPORT_PIPELINE=v2`, the folder import first | |
| M7 | The camera as a source, the monitor's auto-import and the backfill on the same stages | |
| M8 | v2 the default; the old code removed | |

A prototype before M6 [proposed]: a stand-alone program of the design (tee read, one scaled decode, three
in-process encodes and writes, batched SQLite inserts, no GUI) on the same corpora, to find the real ceiling
before the stages are built into the application. If it is at 80% to 90% of the floor, the numbers of P9 are
reasonable; if it is at 70%, the case for the rewrite is the simplification and the slow sources (a card, a
share) and not the speed, which is also a reason, and the steps above are the same.

## 10. Risks and open questions

- **Memory.** The design holds whole files. A RAW file is 15 to 60 MB, a budget of 1 to 2 GB holds enough
  for 32 workers, and a small machine needs a smaller budget and fewer readers. [open] What the right default
  is on a laptop with 8 GB.
- **`O_DIRECT` and io_uring** (P13): [open] worth an experiment; may not work in a Flatpak sandbox or on every
  file system.
- **exiv2 on many threads** (P3, F14): [open] issue 59 has to be understood first, or the metadata parse
  serialized.
- **Videos and very large files:** [open] a lane that streams, and metadata that needs a path.
- **The glycin sandbox** (P5): [open] decoding in the process is faster and a risk for files that are not
  one's own; a build option and a policy (our own libraries only, or a sandboxed child) are for the people who
  own the decision. Both PRs say it is fork-only.
- **gPhoto** (P14): [open] one reader at a time and a reader that streams; the buffer is the file as the camera
  gives it.
- **Plugin compatibility:** [open] not studied; the interface of the import plugins is not changed here.
- **The size of the change:** the import code that this touches is about 9,200 lines [code] and years of
  edge cases; the equivalence test is what makes that safe, and it covers only the corpora that it is run on.
- **Implementation pitfalls that we met:** generic Vala classes must make their Gee collections in the
  constructor (F15); closures cannot use local constants; `ReorderBuffer` needs a window of at least the
  number of threads that put, and numbers handed out in order, or it can deadlock; a path that a flag names
  (`LegacyHashes.has_photos_without_full_hash()`) has to be conservative before the library is open.
- **What is not known about speed:** how the cost changes with the size of the library (P8, F18); how the
  numbers change on a machine with fewer cores, a spinning disk or a network share; whether a whole-library
  import reaches the estimates (Plan 13.9: about 6 minutes against 82 on mainline).

## 11. Where each piece is

| Piece | Where |
|---|---|
| The measurements | `import-performance-plan.md` section 13; scripts in `import-measurements/` |
| The monitor fix | `jbylund/shotwell` PR 53 |
| JPEG decode at a reduced scale; thumbnails from the 512 px one | PR 54 (two commits) |
| Hierarchical keywords from the worker | PR 55 |
| `BoundedQueue`, `ReorderBuffer` (C4) | PR 56 |
| `BlockReader` (C2) | PR 57 |
| The preview of a RAW file at a reduced scale | PR 58 |
| Parallel hashing under a byte budget; the metadata read once | branch `joe/xxh3/04-parallel-hash` (two commits) |
| The title problem | issue 59 |
| XXH3 and the rules for legacy rows | `xxhash-migration-plan.md` |
| The camera import | `camera-import-pipeline-plan.md`, `camera-import-4934-notes.md` |

## 12. Picking this up on another machine

Everything is on the fork (`git@github.com:jbylund/shotwell.git`, remote `fork`). Nothing needed lives
only in a local worktree, with one exception noted below.

**Branches**

| Branch | What it is |
|---|---|
| `joe/composite-tooling` | this doc, `import-performance-plan.md`, `docs/import-measurements/` (the harness), `docs/composite/rebuild.sh` (builds the composite of all branches) |
| `joe/gitlab/find-match-index` | PR 53, the monitor fix |
| `joe/jpeg-turbo-thumbnails` | PR 54, scaled JPEG decode and the thumbnail chain |
| `joe/gitlab/import-hierarchical-keywords` | PR 55 (keywords from the worker) |
| `joe/import-pipeline/c4-queue-reorder`, `.../c2-block-reader` | PR 56, PR 57 |
| `joe/jpeg-turbo-raw-preview` | PR 58, RAW preview at a reduced scale |
| `joe/xxh3/04-parallel-hash` | parallel hash under a byte budget, and metadata read once (two commits) |
| `wip/full` | everything above combined, the state that was benchmarked last (`d2532abf`) |
| `wip/hash-stage`, `joe/kw-from-worker-pr51base`, `measure/pr51-find-match` | earlier experiments; pushed so nothing is lost. `measure/pr51-find-match` had an uncommitted `DirectoryMonitor.vala` edit that is NOT pushed; it was an experiment and is not needed |

**Start**

```bash
git clone git@github.com:jbylund/shotwell.git && cd shotwell
git remote add origin https://gitlab.gnome.org/GNOME/shotwell.git   # optional, for upstream
git fetch --all
git worktree add ../shotwell-tooling joe/composite-tooling
git worktree add ../shotwell-full wip/full
```

1. Read `docs/import-performance-plan.md` section 13 (measurements) and this file.
2. `docs/import-measurements/README.md` says how to build the benchmark image (`shotwell-bench`) and run
   `scenario.sh`; the Docker setup is needed because the benchmark runs on a clean library with a cold cache.
   The corpora are not in git: they are the user's photos (about 3,000 JPEG, a few hundred RAW, a corpus
   with duplicates); build equivalents with `pick.py`.
3. To get the combined build for real use: `docs/composite/rebuild.sh --push` (expect conflicts in
   `Photo.vala` and `meson.build`; `wip/full` is the already-resolved reference).

**Next steps, in order**

1. Write the P8 test first: the same 3,000 photos into libraries of 0, 10,000 and 100,000 photos, monitor
   on. It is the one number we do not have, and the case for the design depends on it.
2. The ceiling prototype (section 9): extend `import-measurements/floorbench.c` into a stand-alone program
   (tee read, one scaled decode, three in-process encodes and writes, batched SQLite inserts) and compare
   with the floor of Plan 13.10 (about 1,400 JPEG files/s) and with the import (52% and 64% of it).
3. Look at issue 59 (`lang="x-default"` titles); P3 and P11 depend on it.
4. M4 (`FileFacts`) as the first step of section 9, using the equivalence harness as the check.

**Standing rules from the owner**: fork-only decisions are fine (libjpeg outside the glycin sandbox);
confirm before outward actions; normal pushes only, no force-push; keep local paths and user names out of
issue and PR text.

## 13. What building it has shown so far (2026-11-30)

Written after the design, from the measurements and the code; the sections above are not changed by it, but some of their numbers are better known now.

- **P8 (the cost of a file does not depend on the size of the library) was not met, and most of the reason was one function.** A 3,000 photo import into a library of 100,000 photos took 2.9 times as long per file as into an empty one (985 to 338 files/s on the corpus of that time). The main thread's time per file grew from 0.68 to 2.40 ms, mostly in `SortedList` merge sorting the whole list for every batch that was added. A batch insert for `SortedList` (fork PR 60, about 150 lines) makes the slowdown 30% to 8% on the composite, with the other containers of the machine paused (`import-measurements/p8-results.md`). The rewrite is not needed for that part. A first corpus of one file size and one 357 x 233 image also made the monitor look like a second cause; it was an artifact (`jpeg-thumbnail-findings.md`, section 1).
- **The ceiling of P9 is per kind of file, and only the JPEG one is known.** 767 files/s for JPEG on this machine (`floorbench`, read once, XXH3, scaled decode); the prototype of the whole design (`import-pipeline-prototype/`: one read, one decode, three thumbnails in process, the rows in batches, no events or tags) reaches 650 to 664, 85% to 87% of it. For RAW and RAW+JPEG the corpora and the old numbers exist (94 files/s and 38 pairs/s) but not a ceiling. The decode of a JPEG is 73% of the CPU of the old worker (21.6 of 29.5 ms) and is the floor.
- **P5 (one decode, the smallest scale, the thumbnails from the one before) has a number for its test.** Against a reference made from the full size image, the thumbnails of the old import and of the prototype are as far off, and both are about 1 of 255 (mean, over every colour channel) from what a quality 90 JPEG of the perfect thumbnail is; they differ from each other by 1.7 to 2.3 of 255. The tolerance of the test of P5 is that, not the 1 to 2 of 255 of section 2 (F3), which the encoding alone is more than. The sizes of the application's thumbnails are not plain rounding and have to be copied from its code.
- **The cost around the decode can be taken away on the old structure too, and was:** the encode of the thumbnails in the worker and an area scaler for the two scalings took the old import from 420 to 579 files/s (`jpeg-thumbnail-findings.md`). What is left of the gap to the prototype is what this design is about: the single read, the main thread's work per file, the hand offs.
- **A reference count test belongs with every piece of code that holds objects through generics.** A first version of the batch insert leaked a reference per comparison; the order test did not see it, the fork's reference test did.
- **Tests alone, with nothing of the application, make the parts cheap to build and to trust**: `FileFacts`, `BufferedFileReader` and `ThumbnailMaker` are in `src/import/` with their tests (14 tests pass in the composite); `BlockReader` has one loop for both ways of reading and `BudgetHold` is shared with the old import.
