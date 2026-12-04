# Report: one owner for each job of the import

The goal is `import-v2-owners-goal.md`. The branch is `joe/import-v2-owners`, from `joe/import-v2-ids` at `af74e689` (fork PR #75). Items 1 to 6 are done. Items 7 and 8 (stretch) are left. Every claim says whether it was measured, read from the code, or is a guess.

## Summary

- The life of one file now reads in one direction. The listing makes an `ImportRequest` that nothing changes after (7 read-only properties; before: 16 public fields, written by 5 threads or callers). The analysis does not change. `write()` returns a record of what it wrote (`ImportWritten`). `ImportDecision` decides.
- A camera gives its files in one way, and RAW+JPEG pairs are made by one rule, for every source. An ambiguous name is not paired (the owner's decision). This removes B1: the lazy path left orphan JPEGs in the library.
- The kind of a file is decided in one function, `ImportFileKind.of()` (before: about 13 places, 6 of them in `BatchImport`).
- The development of a RAW file has its own unit, `RawDevelopment`. It has one choice of the developer (before: 3) and a table test. The main thread reads no file of a pair (before: 545 reads in `rawjpeg600`).
- One library writer, `LibraryFiles.write_unit()`, names a unit once and claims its names together (before: 4 writers, with different modes and error handling). The owner accepted the names that change.
- What an import gives is the same, except the decided changes: the ambiguous names (item 3); and in item 6, the names of colliding pairs and the folder of a camera JPEG whose date differs from its RAW file's (in `rawjpeg600`, all 545 pairs). The matrix, the invariants, the crash check and the camera check pass.
- Speed: P8 shows no difference that the runs can see (main thread 0.702 against 0.690 ms per file, the same files/s). In `rawjpeg600`, the main thread takes 0.605 ms per file instead of 1.457.
- Product code: 181 lines fewer (+1,204, -1,385).

## Where it started

- The baseline build `own-base` (`af74e689`, image `shotwell-bench:p8`) passed `build.sh --test` with 24 of 24 (measured). The end build `own-i6` passes 24 of 24. The table test of item 5 is in the `raw-developer` test, so the count of tests does not change.
- The measures of "What is there now" are in the table "Measures, before and after" below.

## Harness

- **H0, B1 reproduced (measured).** The set `ambiguous` (`make-ambiguous-set.sh`, `38075e45`) has `IMG_1.CR2` with `IMG_1.JPG` and `IMG_1.JPEG`, `IMG_2.CR2` and `IMG_2.NEF` with `IMG_2.JPG`, a plain pair `IMG_3`, and a lone NEF.
  - On `own-base`, a folder import pairs by sort order: `IMG_1.CR2` with `IMG_1.JPEG`, while `IMG_1.JPG` becomes a photo of its own. The result is 5 photos and 4 backing rows, and the invariants hold.
  - With the lazy jobs (the camera stand-in), the invariants fail. `IMG_1.JPEG` and `IMG_2.JPG` are "a file without a row": the lazy job wrote them into the library and never attached them. The monitor does not adopt them at the next start.
  - B1 is real, and item 3 fixes it.
- **H0b, file modes (measured).** `equiv.py` compares the mode of each library file (`38075e45`). `own-base` against itself: 21 of 21 SAME.
- **New sets and hooks**, benchmark-only:
  - the `dupes` set (`c52ec0f7`): contents that come twice in one import, in the default matrix;
  - the probe `MAIN_RAW_DEVELOPMENT_READ` (`edb0bfcf`): counts the RAW development reads on the main thread;
  - `SHOTWELL_BENCHMARK_SET_DEVELOPER` (`9219bac1`): changes the developer of the imported RAW photos after the import;
  - the `collide-pairs` set (`5a20e9af`): RAW+JPEG pairs whose names collide in the library.

## The items

### 1. Delete what nothing uses (`71e5d8e5`)

- **What changed:** the code that nothing called is gone.
- **Check:** the matrix against `own-base` gives 21 of 21 SAME; the tests give 24 of 24.
- **Lines:** -105.

### 2. The source of a file does not change (`5c9eb5a7`)

- **What changed:**
  - `ImportRequest` is made by the listing and not changed after: its properties have private setters.
  - `write()` returns `ImportWritten`, the record of the files it wrote, and its one `made` list replaces the 10 identical `made.add` lambdas.
  - `ImportIndex` keeps "the first file with these contents in this import", and gives the earlier file's name for the report. `BatchImport.Library.seen` is gone.
  - `FileFacts` lost `source_data`, so nothing casts back to the request.
- **Check (measured):**
  - Matrix: 18 SAME. `ambiguous` ×2 DIFFERENT, as decided in item 3.
  - `real3k` lazy was DIFFERENT once, on the baseline's side ("timestamp is not the mtime of the file", a LibraryMonitor race of the baseline). The rerun was SAME.
- **Found with the new `dupes` set:**
  - With lazy jobs, `duplicate_of` named the camera path instead of the first download's copy in the library.
  - Fixed by an explicit rule, `BatchImport.reported_file()`: a written download is named by its copy. `ImportIndex.rename()` does this from the writer.
  - Then `dupes`, `dupes` lazy and the lazy pair cases are SAME.
- **Changed at an edge (read from the code, not in the matrix):** a file that is in the library by its path, but whose contents changed, followed later in the import by a copy of it. Before: `FILE_ERROR` ("contents were in the library when read, and are not now"). Now: `PHOTO_EXISTS`, a duplicate of the first. This is a fix.
- **Types that carry the facts of one file:** 11 before, 14 after (+`ImportWritten`, `PhotoThumbnails`, `VideoAnalysis`).
  - There are more types, each with one owner, not fewer.
  - The 4 of `import-v2-goal.md` are not reached.

### 3. One way for a camera to give its files, and one pairing (`201fc72a`)

Item 3 was done before item 2, because the old lazy path was what changed `associated`, `copy_to_library` and `file`.

- **What changed:**
  - A camera gives its files through the import's own download, and the old camera path is gone.
  - Pairs are found by one rule, `RawJpegPairing.find_pairs()`, through `ImportList.find_pairs()`. The camera page shows the pairs that this rule gives.
  - An ambiguous name is not paired, for every source (the owner's decision).
  - `ImportDecision.decide()` classifies a failed file with `ImportResult.convert_error()`, so a failed camera download is `CAMERA_ERROR` (the owner's decision). It has its row in `import-decision-test`.
- **H0 on the item 3 build (measured):** the folder and lazy imports are identical: 7 photos, only `IMG_3` paired, 4 backing rows, 0 invariant problems. The monitor adds nothing at the next start.
- **Check (measured):**
  - Matrix: 19 SAME. `ambiguous` and `ambiguous` lazy are DIFFERENT, as decided: `IMG_1.JPEG` and the other ambiguous files are now photos of their own.
  - Crash check: 5 of 5 pass, 0 problems.
  - Camera: 6 alternated runs with 0 differences, and 2 self runs with 0 differences. Each import gives 99 photos, 198 library files and 297 thumbnails.
- **What the old import gave for a failed camera download (read from the code):** mainline's `CameraImportJob.prepare` threw, and `report_error` → `convert_error` gave `CAMERA_ERROR`. The v2 import before this round gave `FILE_ERROR`.
- **Side effect, read from the code, not run:** `convert_error()` turns `IOError.FAILED` (a short read, or EIO) into `DISK_FAILURE`. `DISK_FAILURE` is a non-user abort, so the import stops. Before, the file was `FILE_ERROR` and the import went on. See "Questions for the owner".

### 4. The kind of a file is decided once (`a43ecaac`)

- **What changed:**
  - `ImportFileKind.of()` gives VIDEO, PHOTO (with the format by name), UNSUPPORTED or NOT_AN_IMAGE. It runs once, in the constructor of `ImportRequest`.
  - The walk filter, `analyze()` (one switch on the kind) and `PhotoAnalyzer` (one switch on the sniffed format) use it.
  - `ImportDecision` is generic over the source, so `BatchImport` tests no format.
  - A video's metadata is read once.
- **Before (`af74e689`):** BI:373 and BI:378, ImportList:87-88, LIS:58 and LIS:90, LIS:230-234, and `VideoReader.prepare_for_import`:92.
- **After:** only `ImportFileKind.of()`. `DiscoveredCamera`:506 also decides, for the camera page's display list, outside the import path.
- **Check (measured):**
  - Matrix: 21 SAME, `ambiguous` ×2 DIFFERENT (decided).
  - Invariants: 17 cases, all HOLD.
  - Crash check: 5 cases pass, 0 problems.
  - Camera: 6 alternated runs with 0 differences.
- **Not explained:** 1 of 7 self runs of the camera build had 6 thumbnail differences, at most 6.41/255. That is within `THUMBNAIL_TOLERANCE=8`. The other 6 self runs of that build had 0, and so did 6 of `cam-own-base`. The camera checks of items 5 and 6 ran 4 more self runs: 0 differences.

### 5. The development of a RAW file has its own owner (`c3866c73`)

- **What changed:**
  - `src/photos/RawDevelopment.vala` is the unit.
  - `choose(wanted, has_camera, embedded_available)` is a pure function with a table test (`/unit/photos/raw/choose`).
  - `make()` is the worker's call, once per RAW file, with the default developer read once at the start of the import. `make_with()` is for a developer that was chosen already. `camera()` makes the camera JPEG's development from the row that the worker made from the bytes.
  - `LibraryPhoto.set_raw_developer()` calls `choose()`, and applies the prepared development when the import has one.
  - These are gone: `prepare_raw_development_for_import()`, `PreparedRawDevelopment`, the main thread's own choice in `import_ready()`, `read_developed_backing_photo()` and `add_backing_photo_for_development()`.
  - `develop()` takes a `ClaimFunc`, so the journal's copy of the naming rule is gone (finding 12).
  - `Commands.vala`:1283 and `Photo.redevelop_raw()` also chose a developer; the audit did not list them. Both now go through `set_raw_developer()` and `choose()`.
- **Grep:**
  - `choose()` is called by `Photo.set_raw_developer`, `RawDevelopment.make` and `LibraryImportStages.analyze` (whether the photo shows the camera JPEG).
  - `RawDeveloper.develop()` is called only in `RawDevelopment`.
- **Main-thread reads (measured, the `MAIN_RAW_DEVELOPMENT_READ` probe):**

  | Set | Before (CAMERA / EMBEDDED / SHOTWELL) | After |
  |---|---|---|
  | `raw600` | 0 / 0 / 0 | 0 / 0 / 0 |
  | `rawjpeg600` | 545 / 545 / 545 | 0 / 0 / 0 |
  | `s1-n99-pairs` | 99 / 99 / 99 | 0 / 0 / 0 |

- **`regenerate_thumbnails` (measured):** 0 in all 9 cases, before and after. It stays.
- **Why two SHOTWELL developments differ (measured):**
  - Only the RAF (Fujifilm X-Trans) files differ, 55 of 545 in `raw600`. Their metadata is identical. The first differing byte is in the entropy-coded data.
  - `dcraw_emu` on one RAF, 3 times, gives 3 checksums. With `OMP_NUM_THREADS=1` it gives 3 identical ones.
  - Two threaded decodes differ in 121 of 78,137,460 samples, by at most 11/255.
  - So the pixels differ, in libraw 0.21.5's OpenMP path. Shotwell writes nothing that differs.
  - The SHOTWELL cases are compared with `OMP_NUM_THREADS=1`, byte for byte.
- **Check (measured):**
  - Matrix: every default case SAME, except `ambiguous` ×2 (decided).
  - EMBEDDED: `raw600`, `rawjpeg600` and `s1-n99-pairs` SAME.
  - SHOTWELL with one libraw thread: `s1-n99-pairs`, `raw600` and `rawjpeg600` SAME.
  - The developer changed by hand, with one libraw thread, 5 of 5 SAME: `s1-n99-pairs` CAMERA→SHOTWELL, SHOTWELL→EMBEDDED and SHOTWELL→CAMERA; `raw600` EMBEDDED→CAMERA and SHOTWELL→EMBEDDED.
  - Invariants: 17 of 17 HOLD. Crash check: 5 of 5 pass, 0 problems.
  - Camera: 6 alternated runs with 0 differences, and 2 self runs with 0 differences.
- **P8 (measured):** see "Speed".
- **Behaviour changes, none in what the import reports (read from the code):**
  - The default developer is read once, at the start of the import.
  - A photo whose developer is CAMERA without a camera JPEG gets the EMBEDDED or SHOTWELL development when it is next fetched. Before, nothing happened.
  - After a failed development, the developer in memory is the chosen one.
  - The main thread develops only when the camera JPEG could not be attached, and that development is not in the journal.

### 6. One library writer, which names a unit once (`78051729`)

- **What changed:**
  - `LibraryFiles.write_unit()` writes a unit in one flow. The master gets the date folder. The other files take the master's stem with their own extension.
  - `generate_unique_unit()` claims the names together, and the journal is told first. Then each file is blacklisted, written, given its attributes, and given `0600`.
  - A copy and a download go through it; only where the attributes come from differs.
  - These are gone: `write_bytes()`, `write_download()`, `write_download_next_to()` and `write_download_into()`.
  - `duplicate()` is left only for `LibraryPhoto.duplicate()`, which is not on the import's path.
  - If a file of the unit cannot be written, the unit's files are deleted and the error fails the file.
  - A development made later is named from the master's name by `create_backing_row_for_development()`, as before.
- **Grep:**
  - `write_unit` is the one writer on the import's path. `LibraryFiles.vala`:231 is the one place that sets the mode.
  - No `duplicate(` is on the import's path; its only caller is `Photo.vala`:5139.
- **The names that change** (measured, `collide-pairs`, `ambiguous` and `collide`, with and without lazy jobs, with 1 worker and with the default). Only `collide-pairs` changes. The owner kept these names on 2026-12-03.

  | Source | `own-base` | `own-i6` |
  |---|---|---|
  | b/IMG_0002.CR2 + .JPG (the RAW name is taken) | IMG_0002_1.CR2 + IMG_0002.JPG | IMG_0002_1.CR2 + IMG_0002_1.JPG |
  | b/IMG_0003.ORF + .JPG (the JPEG name is taken; 1 worker) | IMG_0003.ORF + IMG_0003_1.JPG | IMG_0003_1.ORF + IMG_0003_1.JPG |
  | c/IMG_0004.CR2 (2024-08-10) + .JPG (2024-08-08) | 2024/08/10/IMG_0004.CR2 + 2024/08/08/IMG_0004.JPG | both in 2024/08/10 |

  - With the default worker count, b's ORF pair was written first. The checksums show that it got `IMG_0003.ORF` + `IMG_0003.JPG`, and a's lone JPEG got `IMG_0003_1.JPG`.
  - With lazy jobs, all the files go into the folder of the file date, so IMG_0004 does not move.
  - `ambiguous`: `own-i5` and `own-i6` give the same names. Its two extra `_CR2_embedded.jpg` files against `own-base` come from item 3.
- **Modes (measured):** every copy stays `644`, and so does every download in the camera check.
- **Check (measured):**
  - Matrix with modes: every default case SAME, except `ambiguous` ×2 (item 3, decided) and `rawjpeg600`.
  - `rawjpeg600` (rerun with both runs kept): 3,815 differences, and all of them are the 545 camera JPEGs. Their dates differ from their RAW files' (2013/01/01 or 2013/01/02, against the RAW dates), so each JPEG moves from its own date folder into its RAW file's folder, with the same name and the same bytes. The 545 RAW files are in the same place. The library holds the same contents. Every file is 644 in both builds. This is the decided folder rule; in this corpus it applies to every pair.
  - `collide-pairs`: only the names in the table above. With lazy jobs: only IMG_0002_1.JPG.
  - Invariants: 17 of 17 HOLD. Crash check: 5 of 5 pass, 0 problems.
  - Camera: 6 alternated runs with 0 differences, and 2 self runs with 0 differences. The camera's downloads were 644 already (umask 022), so adding `0600` changes no mode here.

### 7. Stretch: thumbnails by one path. Not done.

### 8. Stretch: `BatchImport` is the commit and the reports. Not done.

## Measures, before and after

By grep (`own/measures.sh`, its regexes corrected for the end state), and read from the code for the rows the audit counted by hand.

| What | Before (`af74e689`) | After |
|---|---|---|
| Fields of `ImportRequest` | 16 public fields, written on 5 threads or callers | 7 properties with private setters, set by the constructors (+ `is_video`, computed) |
| Writes into a request after the listing (`request.X =` outside its class) | 17, 3 of them in `write()` | 0 |
| Casts of `source_data` back to the request | 6 | 0 (`source_data` is gone) |
| Records of the files written | 2 (`made`, `written`), with 11 identical `made.add` lambdas | 1 (`ImportWritten.made`), passed as `written.made.add` |
| Places that decide the kind of a file | about 13, 6 of them in `BatchImport` | 1 (`ImportFileKind.of()`), + the camera page's display list |
| Kind or format tests in `BatchImport.vala` | 4 | 0 |
| Choices of the RAW developer for one file | 3 (+2 that the audit did not list) | 1 (`RawDevelopment.choose()`) |
| Files read on the main thread for a pair | 1 per pair (545 in `rawjpeg600`) | 0 |
| Pairing rules | 2 | 1 (`RawJpegPairing.find_pairs()`) |
| Library writers | 4, with different modes and error handling | 1 on the import's path (`write_unit()`); `duplicate()` for `LibraryPhoto.duplicate()` |
| Types that carry the facts of one file | 11 | 14 |
| `BatchImport.vala` lines | 875 | 865 |
| `src/import` lines | 2,961 | 3,103 |
| Main thread at P8 | 0.690 ms per file (`own-base`, this machine, load 5 to 8) | 0.702 (`own-i6`): no difference the runs can see |

## Lines of product code

`src/` without the benchmark-only files (`BenchCounters.vala`, `BenchmarkImport.vala`, `type-registration-check.c`): +1,204, -1,385, net **-181**. All the `.vala`, `.c` and `.h` files of `src/`: 99,356 lines before, 99,174 after.

| Item | Net |
|---|---|
| 1 | -105 |
| 2 | +94 |
| 3 | -225 |
| 4 | +86 |
| 5 | -38 |
| 6 | -3 |

The rest, +10, is the bench probes in product files.

## Speed

All measured on this machine with `shotwell-bench:p8`, in interleaved runs that alternate the order, each run under the bench lock.

**P8, `own-base` against `own-i6`** (the product code of the round's end; 10 runs each; load 5.4 at the start and 7.8 at the end):

| Build | Main thread, ms per file (median, runs) | Files/s (median) |
|---|---|---|
| `own-base` | 0.690 (0.662 0.726 0.727 0.688 0.713 0.649 0.652 0.692 0.710 0.677) | 1,645 |
| `own-i6` | 0.702 (0.701 0.731 0.663 0.717 0.701 0.711 0.690 0.642 0.721 0.704) | 1,645 |

**P8, `own-base` against `own-i5`** (10 runs each; load 25 at the start and about 4 from run 4 on): main thread 0.661 against 0.671 ms per file; 1,688 against 1,690 files/s.

The main thread's median is 10 µs (item 5) and 12 µs (item 6) per file higher, about 1.5%. Neither is a difference that the runs can see: Mann-Whitney U is 36 and 41 of 100, and a 5% two-sided test needs 23 or less. A permutation test of the medians gives p = 0.36 and 0.42, and p = 0.33 for the two batches pooled. Both batches lean the same way, so a real difference of about 10 µs per file is not ruled out; measuring one that small would need many more runs. Files/s is the same.

**The other cases, `own-base` against `own-i6`** (3 runs each; load 7.8 at the start and 11.3 at the end). The RAW sets skip the same 55 files in both builds (545 imported), which is why their runs exit with status 1.

| Case | Build | Time (s) | Files/s (median, runs) | Main thread, ms per file |
|---|---|---|---|---|
| `raw600` | `own-base` | 4.373 | 124.6 (126 125 120) | 1.018 |
| `raw600` | `own-i6` | 4.540 | 120.0 (118 126 120) | 0.798 |
| `rawjpeg600` | `own-base` | 3.970 | 274.6 (309 275 273) | 1.457 |
| `rawjpeg600` | `own-i6` | 3.724 | 292.7 (293 303 226) | 0.605 |
| `rawjpeg600` lazy | `own-base` | 5.032 | 216.6 (200 217 226) | 1.303 |
| `rawjpeg600` lazy | `own-i6` | 4.533 | 240.4 (241 211 240) | 0.420 |
| `real3k` | `own-base` | 4.975 | 603.0 (575 603 609) | 0.311 |
| `real3k` | `own-i6` | 5.044 | 594.8 (592 604 595) | 0.297 |
| `real3k` lazy | `own-base` | 5.524 | 543.1 (529 554 543) | 0.240 |
| `real3k` lazy | `own-i6` | 5.289 | 567.3 (529 567 582) | 0.269 |

- `rawjpeg600`: the main thread takes 0.605 ms per file instead of 1.457, and 0.420 instead of 1.303 with lazy jobs. This fits item 5: the main thread no longer reads the camera JPEG or the RAW file's previews (measured by the probe).
- `raw600`: the main thread takes 0.798 ms per file instead of 1.018. Files/s is 4% lower, but the runs overlap (one run of each build gave 126 and 125).
- `real3k`: 1% lower files/s with the runs overlapping; with lazy jobs, 4% higher.
- With 3 runs at load 8 to 11, these are inside the spread. None is slower beyond it.

Item 5, P8 (measured, 10 runs each, alternated, load 25 at the start and about 4 from run 4): the main thread took 0.661 ms per file on `own-base` and 0.671 on `own-i5` (medians). Throughput was 1,688 and 1,690 files/s. Mann-Whitney U = 36 of 100; a 5% two-sided test needs U ≤ 23. So these runs show no difference.

## Questions for the owner

Open decisions (asked 2026-12-03, after items 5 and 6 were pushed; the goal asked for them before):

- **P8's main thread, about +10 µs per file for the round: kept (the owner's decision, 2026-12-03).** The owner is not inclined to chase about 1.5% of the main thread's time when throughput is the same and the code is simpler. The 30 more interleaved runs per build (load 4.4 to 7.0) gave 0.675 against 0.686 ms per file (+11 µs; Mann-Whitney U 519 of 900; permutation p = 0.42). `own-i6` was higher in 20 of the 30 runs paired by their moment (sign test p ≈ 0.10). Files/s was 1,649 against 1,705 (p = 0.47), so throughput is not lower. P8 imports only JPEGs, so the time, if it is real, comes from the per-file main-thread path that items 2 to 4 changed. P8 was not measured after each of items 2 to 4.
- **Item 6's folder rule at scale: kept (the owner's decision, 2026-12-03).** The owner kept the names from the `collide-pairs` listing. `rawjpeg600` then showed the rule for all 545 pairs. The corpus's JPEGs have no EXIF, so they are dated by their file time (2013-01-01), while their RAW files are dated by EXIF. A real camera writes the same capture time into both files. The dates differ only for a JPEG without its metadata, a JPEG that was re-exported, or a JPEG of the same name that is not the camera's. The photo's date in the database was always the RAW file's EXIF date (`PhotoAnalyzer.describe()`, from the master), so with the rule the folder agrees with the photo's date: a pair has one date. For later: when the RAW file has no readable EXIF date, take the JPEG's. Today such a photo has no date, and its folder comes from the RAW file's time. This would change the photo's date in the database, so it is a change of its own.

1. **B3's side effect (item 3).** `convert_error()` makes a short read or EIO a `DISK_FAILURE`, which stops the import. Before this round, the v2 import reported such a file as `FILE_ERROR` and went on. Mainline's old camera path used `convert_error()` too. Keep it, or keep `FILE_ERROR` for a read that fails on a folder file?
2. **A download's report name (item 2).** A written download is named by its copy in the library, in failure reports and in `duplicate_of`, by an explicit rule (`BatchImport.reported_file()`). This keeps the reports as they were. Drop the special case, so that a download is named by its camera path, as a folder file is named by its source? That would change `duplicate_of` for camera duplicates, and the reports of a written download that already exists or is revived.
3. **The camera page and a subset (item 3, read from the code, not run).** The camera page pairs over all the camera's files, and the import pairs over the selected ones. If the user selects 2 files of an ambiguous trio, the import pairs them, but the page does not. Then "delete from the camera" would not delete the JPEG.

## Corrections

- An earlier claim said "the v1 pipeline does the same, so B1 predates v2". It was wrong. There is no v1 pipeline in `src/`. The matrix's A and B sides differ only by build.

## Found, and left as it was

- Before and after this round, REVIVED for a download sets the master file to `request.file`: a deleted library copy, or a camera path (read from the code).
- `LibraryFiles.duplicate()` is declared `private` but is called from `Photo.vala`, as before. Vala does not enforce `private` for namespace functions across files.

## Not done, or not checked

- Items 7 and 8 (stretch).
- The 4 types per file of `import-v2-goal.md`: there are 14.
- The camera page's subset pairing (question 3).
- For later (the owner's decision, 2026-12-03): a pair whose RAW file has no readable EXIF date takes the JPEG's EXIF date, for the photo and its folder.
- The one camera self run of item 4 with thumbnail differences is not explained.
