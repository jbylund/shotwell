# Goal: the other readers of a photo use the bytes path

For the engineer (or agent) who takes item 3 of `import-v2-simplify-goal.md` as a round of its own. Read this first. It says which readers are meant, what "done" means for each, the order, the harnesses that have to exist before any code changes, and the decisions that are not yours. The background is `import-v2-simplify-report.md` (item 3: why it was stopped, and its size) and the comment at the top of `src/import/ImportPipeline.vala` (how the import reads a file once).

## The goal, in one paragraph

The import reads a photo once, into memory, and every later step works on those bytes: `BufferedFileReader` hashes it, `FileFacts` carries it, and `PhotoAnalyzer` gives the metadata, the format, the dimensions and the thumbnails from it. Everything else in Shotwell that reads a photo's file still goes through the sniffers and readers on the file, so the sniffers have a file mode and a bytes mode, and some of those paths read one file several times. This round moves those readers onto the bytes path, or writes down why one cannot move, **without changing what any of them gives** (the rows, the thumbnails, and the bytes written into the user's files) and without making any of them slower. If the file mode of the sniffers has no caller left at the end, it is deleted.

## Where it starts

- Branch `joe/import-v2-readers`, made from `joe/import-v2-simplify` at the commit that adds this doc. Use a worktree of its own, for example `~/scratch/shotwell-readers`.
- Baseline build: `readers-base` from that commit, built with `shotwell-bench:p8`. Run `build.sh --test` and write the result here before any change.

## The readers (read from the code, 2026-12-02)

| # | Reader | Where it reads the file | Writes into the user's files? |
|---|---|---|---|
| R1 | The development of a RAW file, inside the import | `Photo.prepare_raw_development_for_import()` calls `read_developed_backing_photo()`: the interrogator on the developed JPEG that the import has just written. `PhotoAnalyzer.make_development_thumbnails()`, called from `LibraryImportStages.write()`, reads the same file back to make the thumbnails of a pair (the 1.09 bytes read per corpus byte of RAW sets) | No (the development is the import's own file) |
| R2 | Re-import of a changed file by the library monitor | `PhotoMonitor`'s `ReimportMasterJob` calls `Photo.prepare_for_reimport_master()`, which calls `query_backing_photo_row(file, GET_ALL)` (the interrogator on the file); the same for an editable (`prepare_for_reimport_editable()` through `verify_file_for_reimport()`) and a RAW development (`ReimportRawDevelopmentJob`) | No |
| R3 | Other backing rows | `update_editable()` and `duplicate_backing_photo()` (the Duplicate command) call `query_backing_photo_row()` | No |
| R4 | Regeneration of thumbnails | `ThumbnailCache._import_from_source()` and the fetch job decode through `Photo.get_pixbuf()`, which reads the backing file through a `PhotoFileReader` and applies the photo's transformations | No |
| R5 | The metadata writer | `MetadataWriter`'s `CommitJob` calls `Photo.persist_master_metadata()`, which writes with exiv2 into the file (`create_metadata_writer().write_metadata()`) and then re-imports the file it wrote (R2). `set_title_persistent()`, `set_comment_persistent()` and `set_exposure_time_persistent()` write the same way and then call `file_exif_updated()`, which runs the interrogator on the file again | **Yes** |
| R6 | The direct viewer (one file opened from outside the library) | `DirectPhoto` calls `Photo.create_pre_import()`: the interrogator on the file, through `PhotoImportParams` | No |

Export (four calls of `create_metadata_writer()` in `Photo.vala`) writes into a new file, not the user's photo, and is not in this round.

## Definition of done

For each of R1 to R6, either it is done or the reason it is not is written down. Done means:

1. **It reads through the bytes path.** The reader reads the file once with `BufferedFileReader`, into a `FileFacts`, and gets what it needs from those bytes: the interrogator with `facts.contents`, `PhotoAnalyzer`, or a function both use. No second read of the same file in that path. Show it with `rchar` (`proc_self_io`) or `strace -c` on the harness of that reader, before and after.
2. **It gives the same results.** The harness of that reader (below) says SAME against `readers-base`: the rows (`equiv.py`), the thumbnails (byte for byte, or within `THUMBNAIL_TOLERANCE=8` where the import's own thumbnails already use it; any case that needs more goes to the owner), and for R5 the bytes of the written file. Byte for byte means byte for byte.
3. **It is not slower**, measured on its harness, interleaved with `readers-base`, 3 runs or more, with the machine's load reported.
4. **The unit tests pass**, and the import's `equiv-matrix.sh --baseline readers-base` and `--invariants` still pass. The import must not change in this round, except for R1.

For the whole round:

5. **The callers of the file mode of the sniffers are listed** (`PhotoFileInterrogator` built without contents, `create_sniffer()` on a file). If the list is empty, the file mode is deleted. If it is not, each caller left has a line with its reason.
6. **A report**, `docs/import-v2-readers-report.md`: for each reader, what changed, the check that shows it, and the numbers, and a plain list of what is not done or not checked.

## Harnesses first

None of R2 to R6 is covered by the equivalence matrix. Build each harness, and take its baseline with `readers-base`, **before** changing the code it checks. Each harness keeps its runs and compares them with `build-aux/bench/equiv.py`, as `equiv-matrix.sh` and `docs/camera-repro/cam2-import.sh` do.

- **H1, development** (R1): the import's own matrix already covers it (`raw600` and `rawjpeg600` with the developers `SHOTWELL`, `EMBEDDED` and `CAMERA`, `run.sh --developer`). Add the developer cases to the matrix if they are not all there.
- **H2, re-import** (R2, R3): import a set, change some of its files while the application is closed (other bytes of the same format, changed metadata, a changed editable, a changed development), open it with runtime monitoring on, wait for the monitor to finish, and compare the libraries. `docs/composite/scenarios-monitor.sh` and `scenarios-extra.sh` (run through `docs/composite/itest.sh`) already open a changed library with the real monitor: start from them.
- **H3, regeneration** (R4): a `-Dbenchmark` hook that regenerates the thumbnails of every photo of a library and exits, run on libraries with untransformed photos, rotated and cropped photos, RAW files with each developer, and editables. Compare the thumbnails.
- **H4, the metadata writer** (R5): a library with `commit-metadata-to-masters` on, a `-Dbenchmark` hook that sets a title, a comment, tags and an exposure time on some photos of each writable format and waits for `MetadataWriter` to commit, and a comparison of the bytes of every file in the library (not only the rows). Take two runs of `readers-base` first: if exiv2 does not write the same bytes twice, write down what differs, and compare only what is stable.
- **H5, the direct viewer** (R6): open a file of each format with `shotwell FILE`, with a hook that prints what `DirectPhoto` registered (dimensions, orientation, metadata) and exits.

## Order

1. **R1** (H1). It is inside the import, the import's matrix already checks it, and it writes nothing into the user's files. The development is made from bytes that are in memory: give its JPEG to the interrogator and to the thumbnails as bytes, not by reading the file back. Expected: RAW sets go from 1.09 bytes read per corpus byte towards 1.00.
2. **H2**, then **R2 and R3**. Re-import is the reader the library monitor uses most.
3. **H3**, then **R4**. Regeneration applies the photo's transformations, which `ThumbnailMaker` does not, so the decode from bytes has to give exactly what `Photo.get_pixbuf()` gives. If that is not possible without changing pixels, stop and ask.
4. **H4**, then **R5**, **reading only**: the re-read after a write goes through the bytes path. The write itself (exiv2 writing into the user's file) does not change in this round without the owner's approval.
5. **H5**, then **R6**.
6. The list of rule 5 of the definition of done, and the deletion of the file mode if nothing uses it. Then the report.

One reader per commit (or a short series per reader), each with its harness passing.

## Decisions that are the owner's, not yours

- **Anything that changes the bytes written into a user's file** (R5): how the metadata is written, the order of the write and the re-read, or exiv2's options. Ask with the harness result in hand.
- A regenerated thumbnail whose pixels differ beyond the tolerance (R4).
- Whether the direct viewer (R6) moves: until it does, the file mode of the sniffers stays.
- Anything outward except a normal push of `joe/import-v2-readers` to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## How to work

- Build and test: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from the worktree.
- The import's gates: `build-aux/bench/equiv-matrix.sh --baseline readers-base NAME` and `--invariants NAME`, as in `import-v2-simplify-goal.md`.
- Every benchmark build runs the type registration check (`src/util/type-registration-check.c`). A reader that moves work onto a thread can meet a class that is not in `TypeRegistration` yet: the check names it, and the class goes into the list.
- Benchmarks share the lock `/tmp/shotwell-bench.lock`; do not stop containers that are not yours. When builds are compared in one container, the one that runs first can be quicker: alternate the order (`docs/camera-repro/cam2-import.sh` showed it).
- A claim is measured, read from the code, or a guess, and says which. Comments describe the code as it is; the history goes in the commit message. Commits use the identity set in the repository; GitHub is `jbylund`; never `gh auth switch`.
