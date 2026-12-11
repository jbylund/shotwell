# Goal: the import's bugs, thumbnails by one path, and one index of the library's contents

For the engineer (or agent) who does the next round of work on the v2 import. Read this first. It says what the work is, what "done" means for each part, the order, and the decisions that are not yours. The background:

- `import-v2-commit-report.md`: the round before this one. `BatchImport` is the commit and the reports.
- `import-v2-owners-goal.md`, item 7: thumbnails by one path, which this round does.
- `import-v2-owners-report.md`, "Found, and left as it was": the revived download (bug 2 here).
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import.

## The goal, in one paragraph

Two reviews of the import after the commit round (2026-12-04) found the import in OK shape: every caller goes through `BatchImport`, the camera and the folder import share one flow, and the core is a listing, a pipeline, a pure `decide()` and a thin `apply()`. They also found three bugs, one set of rules that are copied by hand (the thumbnails), a handful of small copies, and one cost that grows with the size of a camera: with "Hide imported" on, the camera page asks the library about every item on every flush. This round fixes the bugs, makes the thumbnails one path, removes the small copies, and gives the library's contents one in-memory index that the import and the camera page both read. **Outside the bugs, what an import gives does not change**: no name, mode, row, thumbnail, report, or signal that an observer sees, beyond what the owner decides below.

**The principle (the owner's, from the owners round):** where two paths do one job, they go through the same code. A copy kept equal by hand is in the wrong place.

## Where it starts

- Branch `joe/import-v2-tidy`, worktree `~/scratch/shotwell-tidy`, made from `joe/import-v2-commit` at its head. Keep each commit to one step of the order below.
- Baseline build: `tidy-base` from that commit, built with `shotwell-bench:p8`. Run `build.sh --test` and write the result in the report before any change.
- Count the measures of "What is there now" on the baseline, and write them in the report. The report gives them again at the end.

## What is there now (read at `9b049ee2`; the measured ones are to be measured on `tidy-base`)

| What | Now | How to count it |
|---|---|---|
| Bugs found by the reviews | 3 (below) | read |
| Paths that make a thumbnail at import | 8 on the workers, and 1 on the main thread (the commit regenerates them when a photo shows something else) | read (`PhotoAnalyzer`, `LibraryImportStages.write_photo`, `BatchImport.import_ready`) |
| Thumbnail rules copied by hand | the two size rules (`PhotoAnalyzer.thumbnail_sizes`, `thumbnail_sizes_of_image`), the storage format (3 copies), the glycin decode (3), the embedded JPEG's sizing (2), the encoder (2) | read |
| Stages that decide a RAW+JPEG pair's thumbnails | 3 (analyse guesses the developer, write replaces them, the commit regenerates them) | read |
| The camera page's library queries per flush, "Hide imported" on | 1 to 3 per camera item (estimate from the code; for 2,000 items, about 800,000 in one import) | measure: a benchmark-only count, and the filter's main-thread time per flush |
| Memory of the import's index (`ImportIndex`, a `Gee.HashSet<string>` of hex XXH3) | to be measured at P8 (100,000 photos) | P8 `peak_rss_mb`, and the index alone |
| Comments that describe history | about 15 (`PhotoAnalyzer`, `BatchImport`, `ImportDecision`, `ThumbnailMaker`, `FileFacts`, `ImportMadeFiles`) | grep for "always", "before", "used to", "old", "replaces" |

## The bugs

All three are there before this round (read from the code; none is reproduced yet). Each fix comes with a test that fails before it.

1. **A listing cancelled before it runs crashes the import.** `Workers` skips `execute()` for a cancelled job but still calls its callback, so `ImportListJob.on_listed` gives a null list, and `BatchImport.on_listed` reads `list.failures` (`ImportList.vala:212-221`, `threads/Workers.vala:105`). It happens when an import that waits behind another one's listing is cancelled, or when the app quits then. Fix: an empty list for a cancelled job, which fails every job with `USER_ABORT` (about 3 lines).
2. **A camera photo that matches a trashed or offline photo is revived onto a camera path, and the page then offers to delete it from the camera.** The index holds contents in any state, so the download is not written (SKIPPED), and `revive()` sets the master to the request's file: the camera path read as a local path (`BatchImport.vala:353-357`, `398-433`). The revive counts as a success, so "Delete these N photos from camera?" can delete the only copy the user can still reach. A folder import that copies does the same, with the original file outside the library as the master. **The fix (the owner's, 2026-12-04): revive in place.** A photo in the trash whose master file is still there is untrashed with its own file, and nothing is written for the download or the copy. A copy is written, and the photo revived with it, only when its old file is gone (offline, or in the trash and missing). The edits are removed on a revive, as now and as upstream. A folder import that links (no copy) is as it is: its master is the user's file.
3. **The camera page deletes the files of a failed import a second time** (`camera/ImportPage.vala:1416`, `1433-1444`). The core has undone them already, so the delete finds nothing, and for a download that was never written it deletes the camera path as a local path. Fix: remove the handler, and the tolerance in `ImportMadeFiles.vala:102-103` that is there only for it (about 15 lines less).

## The steps

"Done" is a check (a grep, a test, a count or a run), not an argument.

### 0. Measure, and the tests of the bugs (benchmark and tests only)

- The camera page's cost with "Hide imported" on: a camera stand-in of 2,000 items (made with the `cam2` tooling), some of them in the library (photos, RAW by name and size, videos, trashed). Count the library queries the filter makes, and its main-thread time per flush and in all. The page's UI hooks of `docs/camera-repro` (`cam2-build.sh`) give the view count and screenshots.
- The memory of `ImportIndex` at P8.
- A test for each bug that fails on `tidy-base`. Bug 1 can be a unit test (a cancelled `ImportListJob`). Bug 2 needs the camera stand-in with a trashed match and an offline match, and a folder import with copy of a trashed match. Bug 3 can be read from the camera check's log (the deletes it tries).

Done when: the numbers are in the report, and the three tests fail on `tidy-base` (or the report says why one cannot be made).

### 1. The three bugs

One commit each, with its test.

Done when: the three tests pass, and the checks pass. For bug 2: a revived photo's master file exists, in the library, in every case of its test (trashed with its file, trashed with its file gone, offline; camera and folder with copy); nothing is written when the old file is there; and the camera check passes.

### 2. The history comments, and the small copies

No change to what an import gives:
- the comments that describe history say what the code does now;
- a job's result made from its identifiers in one function (4 copies: `ImportList.vala:42, 92, 132`, `ImportManifest.vala:73`), and one `ImportList.fail()`;
- the size of a finished file for the progress from one helper, from the outcome's facts (no stat of the file on the main thread for a failed or duplicate file);
- one library query per duplicate, not two (`ImportDecision`, `LibraryImportView`);
- the start-up clean-up's rule (which files a row has) moves from `main.vala` to `src/import`, next to the names it parses (`Photo.thumbnail_name_for`, `Video.thumbnail_name_for`);
- `import_ready()`'s RAW and pair block as one method, and its two tests of the result as one;
- the parts of `BatchImport`'s API that no caller uses go: the constructor's `prefailed`, `cancellable` and `skip_manifest`, and the skip set through `run_system_pictures_import()`, `ImportList.start()`, `ImportList` and `FolderWalk` (the owner's, 2026-12-04).

Done when: the grep for the history words finds none in `src/import` and `BatchImport.vala`, each copy above is one (grep), and the checks pass with no difference.

### 3. Thumbnails by one path

- The size rules and the storage format live in `ThumbnailCache` and `Photo`, and the import calls them (no copy in `PhotoAnalyzer`).
- The glycin decode is `GlycinReader`'s, from bytes in memory (as `RawReader` has), so the whole-JPEG fallback goes through the same path as the other formats.
- The embedded JPEG of a RAW file is sized by `JpegAnalyzer`, and one encoder makes the stored bytes.
- A pair's thumbnails are decided once, in `write_photo()`, from the developer it really uses. The commit's regeneration stays only as the safety net for a photo whose shown picture is not the one the thumbnails were made from.

Done when:
- the paths and the copies of "What is there now" are counted again: one rule of each kind (grep), and the stages that decide a pair's thumbnails are 1 (and the safety net);
- the checks pass at `THUMBNAIL_TOLERANCE=8`. The glycin change may move pixels within the tolerance (the scaling filter differs): the report says which cases and by how much;
- P8 and the speed cases are not slower (see "Definition of done").

### 4. One index of the library's contents

Today the import and the camera page each find out, in their own way, whether the library has a file: the import from a `HashSet<string>` of hex XXH3 that it reads once per import (`LibraryImportView.get_known_hashes()`), and the camera page by 1 to 3 queries per item, again on every flush. Both become one in-memory index of the library's contents, read once, and kept current by the library's own signals.

What the index holds, for photos and videos:
- the content hash (XXH3), in any state: what the import's `ImportIndex` reads;
- the thumbnail hash with the file format, of photos not in the trash: what the camera page compares the camera's previews with;
- the base name and size, of RAW photos and videos: the camera page's fallback (with the exposure time checked on the one match, as now).

How it is kept:
- **Dense, and exact.** XXH3 is 64 bits: keep it as a `uint64`, not as a 16-character string. A sorted array of `uint64` is 8 bytes per photo (8 MB for a million), and an open-addressing set about 16 MB. Rows with only an MD5 (from before XXH3) are few: they go in a small set of their own (the owner's, 2026-12-04).
- **Not a Bloom filter alone.** A false positive would hide a camera item that is not in the library, and the user would not import it. A Bloom filter could only stand in front of the exact set, and at 8 bytes per photo the exact set is small enough for a library of a million photos.
- **Current.** It is updated by the collections' signals (added, removed, trashed, untrashed, online, offline), not read again. The camera page computes each item's state once, after its preview pass, and again only for the items an event can change.

Done when:
- with "Hide imported" on, a flush of a 2,000-item camera import makes no library query per camera item (the count of step 0), and the filter's time per flush does not grow with the camera's size;
- the page hides the same items as `tidy-base` in the step 0 cases: imported, trashed, offline, RAW by name and size, video by name and size, and items imported in this session (the UI hooks' view count and the "ui" text, against `tidy-base`);
- the import reads the same index: P8's `peak_rss_mb` is not higher, the time to read the index at the start of an import is reported, and the checks pass with no difference;
- the index is one type in `src/import` (or `src/library`), with unit tests of its updates.

### 5. What is left

Count the measures of "What is there now" again. List what the reviews found that this round did not do, and why.

## Checks, for each commit

The same as the commit round, against `tidy-base`, at `THUMBNAIL_TOLERANCE=8`:
- the default matrix cases;
- `collide-pairs`, plain and lazy;
- the SHOTWELL developer cases with `OMP_NUM_THREADS=1`;
- `videos`, plain and lazy;
- the 17 invariant cases;
- the crash checks (folders and lazy jobs);
- the observers' record (`build-aux/bench/observers.py`) against the benchmark build of `tidy-base`;
- the camera check (`cam2-import.sh`, 6 runs with the order alternated and 2 self runs) after steps 1, 3 and 4.

Against `own-base` at the end: only the differences decided in the owners round, and those the owner decides in this one.

## Definition of done for the whole round

1. Steps 0 to 5 are done, or stopped at an owner decision and said so.
2. `meson test` passes, with the new tests.
3. Every check above passes at each commit, or its differences are the ones decided.
4. Not slower: P8 after steps 3 and 4 and at the end, 10 runs interleaved, medians, each run started under a load gate (the 1-minute load average under 5), with the load reported. Then `real3k`, `raw600`, `rawjpeg600` and the lazy cases, 3 runs each, and 8 for any case that is lower in 3.
5. A report, `docs/import-v2-tidy-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code, without tests, docs, `build-aux` and the benchmark-only files;
   - a plain list of what is not done or not checked.

## Order

Steps 0 to 5, in that order. The bugs come first because one of them can lose a photo. The small copies come before the thumbnails so that step 3's diff is only the thumbnails. The index comes last because it is the only step that adds a type and changes what the camera page does with the library.

## Decisions that are the owner's, not yours

Decided already:
- The names `LibraryImportView` and `ImportListedFunc` (2026-12-04).
- The flush into the collections, and the pace of the hand-over, stay as they are (2026-12-04).
- The start of an import stays in `BatchImport` (2026-12-04).
- What an import gives does not change, outside the bugs (every round so far).
- Bug 2's fix: revive in place, and write a copy only when the old file is gone; edits removed on a revive, as now (2026-12-04).
- The branch `joe/import-v2-tidy` and the baseline `tidy-base` (2026-12-04).
- The index: an exact set of `uint64` XXH3, and the MD5-only rows in a set of their own (2026-12-04).
- The unused parts of `BatchImport`'s API are removed (2026-12-04).
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable (unit round).

Still the owner's:
- **Any change to what the camera page hides or shows**, beyond the same answer faster.
- **Any other change to the public API of `BatchImport`**: its signals, `ImportReporter`, or what a signal reports.
- **A thumbnail that differs beyond the tolerance**, in any case.
- **A rise of the main thread's time at P8, or a lower files/s**, that the runs show to be real.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- The camera photo's folder date from the preview pass's metadata, not from the downloaded bytes (review finding F4): a change of the camera's folder names, the owner's to decide on its own.
- "Delete from camera" from the import's units instead of the page's pairing (F5): the owners round's open question on the pairing of a selected subset.
- The refusal by name of a file given by itself, in the listing (it changes the report of an unreadable file).
- The user's cancel as a step of `decide()` (it changes the report's file name unless done with care); it can follow step 2 if the owner wants it.
- One error dialog per file on a fatal error, and the camera that stays claimed after an import: both upstream's, in the callers.
- The cost of the flush into the collections.

## How to work

As in the commit round (`import-v2-commit-goal.md`, "How to work"), with what that round learned:
- **Load:** the machine is shared. Start every timed run under a load gate (`sysctl -n vm.loadavg`, the 1-minute value under 5), and report the load of each run. Interleave the builds. A case that is lower in 3 runs gets 8.
- **Long runs:** run chains of runs under `nohup`, so that they survive the end of a session, and leave a file when they end.
- **P8 and the matrix:** P8 takes the bench lock, and the matrix does not. Do not run them at the same time.
- **The observers' record:** compare what does not depend on timing, and check the rules for the rest; flush sizes differ between two runs of one build.
- **Claims:** a claim is measured, read from the code, or a guess, and says which.
