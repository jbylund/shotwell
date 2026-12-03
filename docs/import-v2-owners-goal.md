# Goal: one owner for each job of the import

For the engineer (or agent) who does the next round of work on the v2 import. Read this first. It says what the work is, what "done" means for each part, the order, and the decisions that are not yours. The background:

- `import-v2-structure-audit.md`: the findings this round comes from. Each item below names its finding.
- `import-v2-ids-report.md`: the round before this one.
- `import-v2-goal.md`, section "The structure it must end up with": the rules that the import is measured against.
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import.

## The goal, in one paragraph

The pure layer of the import is clean. What rides on top of it is not. The facts of one file live in a request that the listing, the dispatcher, the camera job, the workers and the main thread all write. The kind of a file is decided in about 13 places. A RAW+JPEG pair is spread across 5 files, with its developer chosen 3 times. The old camera path is still wired in, and a camera's RAW+JPEG pairs are made twice, by two rules (B1 of the audit, probably a bug). This round gives each of those jobs one owner, so that the life of one file reads in one direction: a source that does not change, an analysis that does not change, a record of what was written, and a decision. **What an import gives does not change, and nothing gets slower**, at P8 above all, except where the owner decided a change below. Structure is the measure. Fewer lines are expected as a side effect, and they are reported, not gated.

**The principle (the owner's, 2026-12-03):** where two paths do one job, they go through the same code, not two pieces of code that give the same result. Where code has to be copied or mirrored to be used from a worker, the code is in the wrong place: move it to where both can call it.

## Where it starts

- Branch `joe/import-v2-owners`, worktree `~/scratch/shotwell-owners`, made from `joe/import-v2-ids` at `af74e689` (fork PR #75). Keep each commit to one item, or to a short series.
- Baseline build: `own-base` from that commit, built with `shotwell-bench:p8`. Run `build.sh --test` and write the result in the report before any change (#75 had 24 of 24).
- Count the measures of "What is there now" on the baseline, by grep, and write them in the report. The report gives them again at the end.

## What is there now (from the audit, at `af74e689`)

| What | Measure at the start |
|---|---|
| Fields of `ImportRequest` | 15, written on 5 threads or callers |
| Writes into a request after the listing | `request.file =` and `request.associated =` in `write()` (LIS:289, LIS:310), plus the fields `download()` sets |
| Casts of `source_data` back to the request | 5 |
| Records of the files written | 2 (`made`, `written`), with 10 identical `made.add` lambdas |
| Places that decide the kind of a file | about 13, 6 of them in `BatchImport` |
| Choices of the RAW developer for one file | 3 |
| Files read on the main thread for a pair | the camera JPEG (developer `SHOTWELL`), and the RAW file's metadata (no prepared development) |
| Pairing rules | 2 (`RawJpegPairing`; the camera page's `pair_up()` and the stand-in's `pair_lazy_jobs()`) |
| Library writers | 4 (`write_bytes`, `write_download`, `write_download_next_to`, `duplicate`), with different modes and error handling |
| Types that carry the facts of one file | 11 (the goal of `import-v2-goal.md` is 4) |
| Main thread at P8 | about 0.70 ms per file on `ids-i7`, and `main_thread_busy_fraction` above 1: saturated |

## Harness first

Everything from the last round stays, and runs on every item:

- the equivalence matrix with the per-file results (H1);
- the `collide` set, with the pairing of colliding names by their bytes;
- the invariants;
- `crash-check.sh`, for folders and for the lazy jobs;
- `cam2-import.sh`, with the order of the builds alternated;
- P8.

Add these before item 1.

**H0. Reproduce B1.** Make a corpus set with names that are ambiguous for pairing: one name with a RAW file and two JPEGs (`.JPG` and `.JPEG`), and one name with two RAW files and one JPEG, next to a plain pair. Run it with the lazy jobs (`SHOTWELL_BENCHMARK_LAZY_JOBS=1`) on `own-base`, keep the run, and record:

- the files in the library;
- the rows;
- the invariants;
- what the monitor does at the next start (`crash-check.sh`'s second start, without a kill, or `REUSE_RUN_DIR` with `RUNTIME_MONITORING=1`).

Also run it as a folder import, for comparison. Write in the report what B1 does, or that it does not happen and why. Add the set to the matrix's cases. If B1 is real, the fix is item 3. Do not fix it before then, unless the fix is outside items 2 and 3.

**H0b. File modes.** `equiv.py` compares bytes but not modes. Add the mode of each file in the library to what it compares, and check that the matrix still says SAME on `own-base` against itself. Item 6 needs this.

## The items

Each item has what to change and what "done" means. "Done" is a check (a grep, a test, a count or a run), not an argument.

### 1. Delete what nothing uses (audit finding 11)

Delete:

- `LibraryPhoto.import_failed()`, `Video.import_failed()` and `discard_developments_of_failed_import()`;
- `BatchImport.get_untrash_duplicates()` and `get_mark_duplicates_online()`;
- `ThumbnailCache.import_thumbnails()` and `import_encoded()`, and the helpers that only they use;
- `ImportOutcome.is_success`, or the tests' use of it;
- anything else that grep shows has no caller once these are gone.

Fix the comment in `ImportJournal.vala` that cites `RawDeveloper.development_basename()`.

Done when: grep shows no caller of any of them; the build and `meson test` pass; the matrix says SAME.

### 2. The source of a file does not change (findings 1, 5 and 9)

Change:

- **The source.** It is fixed when the listing has made it: the job, the file and the associated file, all read-only. The stages get it typed, not as an `Object` to cast.
- **A download.** `download()` returns the bytes, what the names are made from, and the attributes, as one value. That removes `download_item`, `in_memory`, the `download_*` and `associated_*` fields, `attributes_of` and the cycle item → request → job → item.
- **The analysis.** It does not change after `analyze()`. `write()` returns a record of what it wrote: the files, the ids and the thumbnails. The decision and `import_ready()` read that record, not fields written into the analysis or the request.
- **The record of written files.** There is one, and it does the undo, the journal and the release from the blacklist. `written` goes, and so do the per-request journal listener (BI:719-720) and the 10 lambdas.
- **"The first file with these contents in this import".** It is kept once, in `ImportIndex`, which also gives the earlier file's name for the report. `BatchImport.Library.seen` goes.
- **`ImportIndex` honours `NO_DUPE_DETECTION`** (B2). Add a unit test that runs the index with detection off, if the build allows one; otherwise say how it was checked.

Done when:

- grep: no assignment to the source's fields after the listing; no `download_item`, `in_memory`, `written` or `seen`; no cast of `source_data`.
- The count of the types that carry the facts of one file is in the report, before and after.
- The matrix (H1 included), `collide`, the invariants, `crash-check.sh` (folders and lazy) and `cam2-import.sh` pass as in the last round.
- P8: the main thread is not higher. Measure before keeping.

### 3. One way for a camera to give its files, and one pairing flow (finding 2, B1)

A RAW file and the JPEG its camera made are not two files that happen to be related: they are one photo with several files, and so is a RAW file with its development. This item makes that a unit; item 6 names and writes the unit.

Change:

- **Delete the v1 path of the lazy jobs:** `BatchImportJob.get_associated_file()`, `associated_job`, the `job.prepare()` fallback of the request, `CameraImportJob.prepare()` and `save_image()`, and `LazyCopyJob.prepare()`. If anything else still calls `prepare()` on a lazy job, list it.
- **Pair once, in one flow.** One function pairs, and it runs once, in the import's listing, for every source: folders, the files given to an import, the camera, and the lazy stand-in. Its result is the unit: a master and its associated files. The camera page does not pair for the import. If it needs to show pairs before the import, it calls the same function on the same names, and the import does not take the page's result. `pair_up()` and `pair_lazy_jobs()` go.
- **One rule for an ambiguous name, for every source: refuse (the owner's decision, 2026-12-03).** A name is ambiguous when one folder has more than one RAW file or more than one JPEG of it (`IMG_1.CR2`, `IMG_1.JPG` and `IMG_1.JPEG`): nothing in the names says which JPEG the camera made. Then none of the files of that name is paired, and each is imported as a photo of its own, as a camera does today. A folder pairs by name order today (the JPEG next to the RAW file in the sorted list), so this changes what a folder import gives for an ambiguous name, and only then. H0 shows the before and after for both sources; list the change in the report. The pairing function's comment says why it refuses.

**A failed file is classified in one place (B3; the owner's decision, 2026-12-03).** `ImportDecision.decide()` classifies a file that could not be read or made by itself (`ImportDecision.vala:173-181`). Have it use `ImportResult.convert_error()`, the function every other path uses, so that a failed camera download is reported as `CAMERA_ERROR`, in the manifest's `camera_failed` list. Add the row to `import-decision-test`. The matrix cannot show it, because the lazy stand-in's errors are not `GPhotoError`. Say in the report what the old import gave for a failed camera download, read from the code.

Done when:

- grep: none of the v1 names above. `pair_up()` and `pair_lazy_jobs()` call the one function, or are gone.
- The H0 set says SAME against `own-base` for folders, and for the lazy jobs everywhere except B1. For B1, the report says what changed: the orphan copy is gone, and the files and rows are as the owner decided.
- `cam2-import.sh`: 0 differences with the order alternated, and each build against itself, in 6 runs or more.
- The lazy cases of the matrix, and the crash check with the lazy jobs, pass.

### 4. The kind of a file is decided once (finding 3)

Change:

- One function gives the kind of a file once: JPEG, RAW, another photo format, video, or refused by name. The source carries the result.
- The analyzer for the kind is chosen by one dispatch (a registry or one `switch`). Where the sniffed format disagrees with the name, the analyzer refuses the file, with the result the import gives now.
- A video goes to a video analyzer, which reads its metadata once. If GStreamer can only work from a file and not from bytes, the analyzer may run on the written copy. Then say so in its comment, and read the metadata once, not twice.
- `BatchImport` decides nothing from a format: no `PhotoFileFormat`, no `get_by_file_extension` and no `VideoReader` in it.

Done when:

- grep: `BatchImport.vala` has none of the three. The places that decide the kind are listed in the report, before and after; the target is one.
- Rule 5 of `import-v2-goal.md` holds, by the same grep.
- The matrix (H1 included) says SAME, `synth-video` and the failure cases included.

### 5. The development of a RAW file has its own owner (finding 4)

The choice of a RAW file's developer and the making of its development live in `Photo.vala`: in `LibraryPhoto`'s instance methods (`set_raw_developer()`, `add_backing_photo_for_development()`, `read_developed_backing_photo()`), and in a static mirror of them for the import's worker (`prepare_raw_development_for_import()`, `Photo.vala:1140-1181`). The import has to mirror them because they are tied to a photo object. That is why the developer is chosen 3 times, and why the main thread reads files for a pair. By the principle above, the code is in the wrong place.

This reopens item 6 of the structure round in another form. That item was stopped because the thumbnail fallback (`regenerate_thumbnails`) covers what only the main thread finds out. This item does not remove the fallback.

Change:

- **A unit of its own.** The choice and the making move into one unit outside `LibraryPhoto` (in `src/photos/`, next to `RawDeveloper`). The choice is a pure function: from the default developer, what the file has (a camera JPEG, an embedded preview) and what is available, it gives the developer. It has a table test like `import-decision-test`. The making takes the bytes or the file, and gives the development and its backing row, with the journal told of the name before the file is made (a `ClaimFunc` for `develop()`; that also removes the journal's copied naming rule, finding 12).
- **Both callers use it.** The import's worker calls it once per RAW file, with the default read once at the start of the import (`Config`, passed in). `LibraryPhoto.set_raw_developer()` calls the same unit when the user changes the developer, and applies what the import prepared when there is a prepared development. `prepare_raw_development_for_import()` and the main thread's own choice in `import_ready()` (BI:625-631) go.
- **The camera JPEG.** The worker always makes the backing row of the camera JPEG of a pair from the bytes it read, whatever the developer. `import_ready()` never makes a bare row to fill from the file.
- **`regenerate_thumbnails` stays** for what only the main thread finds out (the orientation after the backing is attached, and a camera JPEG that the worker could not read). Count how often it runs, by the benchmark counter, in `raw600`, `rawjpeg600` and `s1-n99-pairs` with each of the developers `CAMERA`, `EMBEDDED` and `SHOTWELL`, before and after. It must not run more often.
- **Why the `SHOTWELL` development differs between runs.** Two runs of one build give developments of different sizes (3,643,240 against 3,643,253 bytes, `import-v2-structure-report.md`, item 6). Find out what differs. If it is a time or another value written into the file, say so, and have `equiv.py` compare the developments without it, so that those cases can be compared byte for byte. If the pixels differ, say so, and keep comparing against a second baseline run.

Done when:

- The developer is chosen in one function (grep, listed in the report), and its table test passes.
- No caller outside the unit chooses a developer or makes a development. `prepare_raw_development_for_import()` is gone.
- A benchmark counter of the files read on the main thread by the import (or an `strace` of the main thread on `rawjpeg600`) gives 0 for each developer.
- `raw600`, `rawjpeg600` and `s1-n99-pairs` say SAME with each of the three developers: byte for byte if the cause of the `SHOTWELL` difference is found and masked, otherwise against a second baseline run.
- Changing a photo's developer by hand still works: a unit test, or a scripted run that changes the developer of an imported pair and checks the backing rows and the thumbnails.
- `rawjpeg600` and P8 are not slower.

If the choice needs something that only the main thread knows, write down what it is, and keep that part on the main thread.

### 6. One library writer, which names a unit once (finding 7)

Change: one function writes a unit (item 3) into the library, in one flow:

1. **It names the unit.** The master gets the date folder (from its metadata, or else its time) and its base name. Every other file of the unit takes the master's stem, next to it: the camera JPEG with its own extension (`IMG_0001.CR2` and `IMG_0001.JPG`), a development as `create_backing_row_for_development()` names it now (`IMG_0001_CR2_shotwell.jpg`).
2. **It claims the names together, with the journal told first.** A stem is free only if every name of the unit is free in that folder. A collision numbers the stem of the whole unit (`IMG_0001_1.CR2` and `IMG_0001_1.JPG`), not each file on its own.
3. It writes the bytes.
4. It sets the attributes and the mode.
5. It records the files.

A folder copy and a download go through the same flow, and a single file is a unit of one. The only input that differs between sources is where the attributes come from: the source file, or none for a camera's file. `write_bytes()`, `write_download()` and `write_download_next_to()` become calls of it, or are gone. On the import's path, `duplicate()` is replaced: the camera JPEG of a pair is written from the bytes that were read. A copy that fails fails the file; it is not only logged. A development that is made later (when the user changes the developer) is named by the same rule, from the master's name.

**What this changes in the names (the owner's decision: it is proposed here, and kept only once the owner has seen the names that change).** In the normal case nothing changes: both rules give `2012/01/02/IMG_0001.CR2` and `2012/01/02/IMG_0001.JPG`. Two cases change:

- **A collision.** Today the camera JPEG is numbered on its own, so a RAW file `IMG_0001_1.CR2` can have `IMG_0001.JPG` or `IMG_0001_2.JPG`. With the unit, it has `IMG_0001_1.JPG`.
- **A folder copy whose JPEG has another date than its RAW file.** Today the JPEG goes into the date folder of its own metadata. With the unit, it goes next to the RAW file, as a download's JPEG already does.

Before keeping it, run the H0 set, `collide` and a pair set with colliding names (add one to `collide` if it has none), and list every name in the library that changes, against `own-base`.

**The modes (the owner's decision, 2026-12-03):** every file the import writes gets `0600` added to its mode, by the same step of the one flow. Today only `write_bytes()` does it, and a download does not. H0b shows the change for downloads: it is expected, and it is the only change of mode.

Done when:

- grep: one writer in `LibraryFiles.vala`, one place that sets the mode, and no `duplicate(` on the import's path.
- The matrix with modes (H0b) says SAME, except the modes of downloads, which now have `0600`. `collide`, the invariants, `crash-check.sh` and `cam2-import.sh` pass.

### 7. Stretch: thumbnails by one path (finding 6)

Only once items 1 to 6 are done. One size rule serves both `ThumbnailCache` and the analyzers. `ThumbnailMaker` takes pixels as well as JPEG bytes, so `scale_simple`, `scaled_read` and `unscaled_read` go from the import (rule 2 of `import-v2-goal.md`). The format a photo's thumbnails are stored in is decided in one place. The thumbnails must stay within `THUMBNAIL_TOLERANCE=8` in every case. If a case needs more, stop and ask: do not widen the tolerance. The two ways a video's thumbnails are made are reported, not changed.

### 8. Stretch: `BatchImport` is the commit and the reports (finding 8)

Only once items 1 to 6 are done. Move out of `BatchImport`:

- the listing's thread;
- the tuning of the pipeline from environment variables, and the making of the pipeline;
- the `ImportLibraryView` adapter.

Then look at the three queues and two timers between an outcome and the collections. P8's extra main-thread time is in their callbacks. Measure any change there at P8 before keeping it, and ask before keeping anything that adds main-thread time.

## Definition of done for the whole round

1. H0 and H0b are done, and B1 is either reproduced and fixed by item 3, or shown not to happen.
2. Items 1 to 6 are done, or stopped at an owner decision and said so. Items 7 and 8 are done, or said to be left.
3. `meson test` passes, with any new tests.
4. The matrix (`--baseline own-base`) says SAME for every default case, H1 included, at `THUMBNAIL_TOLERANCE=8`. The only differences allowed are the decided ones: the modes of downloads (item 6), the names that the unit's naming changes once the owner has accepted them (item 6), and B1 as the owner decides. The H0 set and `collide` are SAME otherwise.
5. The invariants hold, `crash-check.sh` passes (folders and lazy jobs), and `cam2-import.sh` gives 0 differences with the order alternated (6 runs or more each).
6. Not slower: P8 first, then `real3k`, `raw600`, `rawjpeg600` and the lazy cases. Interleaved, 3 runs or more (10 for P8), medians, on a machine whose load you report.
7. If anything in `src/db/` changes, a start-up of the 1,000,000-photo snapshot with `ROWS=1` gives the same rows.
8. A report, `docs/import-v2-owners-report.md`. For each item: what changed, the check that shows it, and the numbers. The measures of "What is there now", before and after. The lines of product code, without tests, docs, `build-aux` and the benchmark-only files. A plain list of what is not done or not checked.

## Order

H0, H0b, then 1, 2, 3, 4, 5, 6, then 7 and 8 if there is time. Item 2 comes before item 3 because the v1 path hangs on the request's fields. Item 4 comes before item 5 because the pair's special cases depend on the kind. One item per commit (or a short series), each building and passing the tests, the matrix and the invariants.

## Decisions that are the owner's, not yours

Decided already (2026-12-03):

- Two paths that do one job go through the same code (the principle above).
- Every file the import writes gets `0600` added, by the one writer (item 6).
- A failed file is classified by `convert_error()`; a failed camera download is `CAMERA_ERROR` (item 3).
- An ambiguous name is not paired, for every source (item 3).

Still the owner's:

- **The names that the unit's naming changes** (item 6): proposed, and kept only once the owner has seen the list.
- **Any other change to the modes or the names of files in the library.**
- **Any other change to what the import reports for a file**, beyond the order of successes.
- **Removing `regenerate_thumbnails`**, or anything that makes thumbnails come out wrong in a case it covers.
- **Anything that adds time to the main thread at P8.** Measure first, and ask before you keep it.
- **Anything outward** except a normal push of `joe/import-v2-owners` to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- The findings outside the import (the audit's section "Outside the import"): the four rules for an MD5, the two jobs that find moved files, `FolderWalk` against `DirectoryMonitor`, and the reimport's copy of `describe()`.
- Reporting the files that are not imported by their source path (decided for later, as a change of its own).
- The listing in the pipeline (the last `BackgroundJob` of the import).
- The readers round (`import-v2-readers-goal.md`).
- Numbering colliding names in the order of the files (the owner accepted the order of the workers on 2026-12-03).
- **Pairing by contents** (an idea of the owner's, for later): pair a RAW file and a JPEG by their metadata rather than their names. That could use the camera's serial number, the shutter count where the maker notes have one, and the capture time with its sub-seconds. It would tell which of two JPEGs of one name the camera made. It needs the pairing after the read, not before it.
- **A command to pair two photos after the import**: today only the import attaches a camera JPEG to a RAW photo. A user whose ambiguous files were not paired has to remove the photos, move the wrong JPEG, and import again.

## How to work

- **Build and test:** `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from the worktree.
- **Equivalence:** `build-aux/bench/equiv-matrix.sh --baseline own-base NAME [CASE...]` and `--invariants NAME`, with `THUMBNAIL_TOLERANCE=8` and `TMPDIR` set to a folder of yours. The matrix's A side runs the baseline on the v1 pipeline, and its B side runs the build on v2. To see every difference of a case, keep both runs with `run.sh --keep`, and run `equiv.py` on them yourself.
- **The camera:** `BUILD_SH=build-aux/bench/build.sh docs/camera-repro/cam2-build.sh NAME REF cam2-import.patch`, then `docs/camera-repro/cam2-import.sh A B shotwell-bench-camera-pairs`. Alternate which build runs first.
- **Speed:** the interleaved A/B pattern of `docs/import-measurements/README.md`, and `p8.sh` with `SEED=1 PAD=1 MONITOR=1`. Use 10 runs for P8: with 5, a difference of 40 µs per file was inside the spread. For a profile, use `PERF_TEST=1` with `shotwell-bench:p8dbg`. On arm64, mask the pointer-authentication bits to name the frames (`import-v2-ids-report.md`, "Profile").
- **The type registration check** stops a benchmark build when a class with no base class is first used on a thread. A new class that the workers use first goes into `TypeRegistration`.
- **Shared resources:** benchmarks share the lock `/tmp/shotwell-bench.lock`. The Docker VM's disk is shared: keep what a run writes small, and delete what you keep, by its literal path. Do not stop containers that are not yours.
- **Claims and comments:** a claim is measured, read from the code, or a guess, and says which. Comments describe the code as it is; the history goes in the commit message.
- **Identity:** commits use the identity set in the repository. GitHub is `jbylund`; never `gh auth switch`.
