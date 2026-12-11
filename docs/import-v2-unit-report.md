# Report: the steps and the unit of an import

The goal is `import-v2-unit-goal.md` (prompt `import-v2-unit-goal-prompt.md`), and the design is `import-v2-carriers-design.md`. The branch is `joe/import-v2-unit`, from `joe/import-v2-owners` at `fc8c7988`. Steps 1 to 4 are done, and one more commit (5) removes the last copy, by the owner's decision. Every claim says whether it was measured, read from the code, or is a guess.

## Summary

- The unit of an import is a list of members, master first, at every step: the request (`ImportRequest`'s members), the envelope (`ImportItem`'s paths), the read (one `FileFacts` per member), and the effect (`ImportWritten.files`). A single file and a pair go through the same loops. Only what a pair means reads member 1, by name.
- The envelope `ImportItem<S, A, W>` is the one record of a unit in flight. The tuples `LoadedFile` and `ImportOutcome` are gone, and `FileFacts` no longer copies the envelope's order and path.
- A download's bytes have one owner (`FileFacts`), and a unit's memory is given back in one way (`FileFacts.release()`). The reader hashes a download and asserts, at its exit, that every read has its hashes.
- `VideoImportParams` and `ImportCase.source_identifier` are gone.
- The only fact copied into a second type is `ImportCase`'s, as the measure allows. The item's copy of its members' paths, which the design kept, is gone too (the owner's decision, 2026-12-04): the stages name a unit's members from its source.
- What an import gives is the same (measured): the matrix, the developer cases, `videos`, the invariants, the crash check and the camera check. `collide-pairs` is SAME once `equiv.py` follows a unit's collision rename to its other files (a harness fix, `e22ce612`, `build-aux` only); before that, it showed the accepted worker-order numbering as differences, on `unit-base` against itself too.
- Step 2 at first kept every item until the import ended (P8: a peak of 2.65 GB instead of 0.94 GB, and the main thread +6.7%). That is fixed in the same commit, and a test now fails without the fix.
- Speed: P8 shows no difference that the runs can see, after step 2 or at the end. The machine was loaded (load average 10 to 19 on 18 cores), and the runs say so. The other speed cases are the same or faster; `real3k` lazy, lower in 3 runs, is the same in 8.
- Product code: code −26 lines, comments +33, blank lines −6 (+382, −381). The design guessed 150 to 250 fewer. That guess was wrong (see "Lines").

## Where it started

- The baseline build `unit-base` (`fc8c7988`, image `shotwell-bench:p8`) passed `build.sh --test` with 24 of 24 (measured), before any change. Its source is the same as `own-i6`.
- Each commit of the series was built with `--test` and gives 24 of 24 (measured). The new pipeline tests are cases inside `testImportPipeline`, so the count of tests does not change.
- The measures of "What is there now" are in "Measures, before and after" below.

## Harness

- **Two matrices must not share `TMPDIR` (measured).** The matrix names its result files by the time and the build. Two matrices that ran at once with one `TMPDIR` wrote two `unit-base` results in the same second, and one overwrote the other. The step 1 check showed this as a false DIFFERENT (`collide-pairs` lazy: "File error"). The case run alone was SAME, and `unit-base` against itself gave 6 of 6 SAME. From then on, each run of the checks had a folder of its own.
- **The matrix shows the last line of `equiv.py` on its summary line.** When a case is DIFFERENT, that line can be a "differs between runs of one build" note, and the real differences are in the lines below it. For each DIFFERENT case below, the report reads those lines.
- **Check memory as well as time.** The load moves the time of a run, but not its peak memory. P8's JSON has `peak_rss_mb`, and the retention bug of step 2 showed up there as a factor of 2.8.

## The steps

The checks of each commit are against `unit-base`, at `THUMBNAIL_TOLERANCE=8`:
- the 22 default cases of the matrix;
- `collide-pairs`, with and without lazy jobs;
- `raw600`, `rawjpeg600` and `s1-n99-pairs` with `RAW_DEVELOPER=SHOTWELL,OMP_NUM_THREADS=1`;
- the 17 invariant cases;
- 5 crash checks (folders and lazy jobs).

The checks of steps 2 and 3 were run again after the fix of step 2 was put into its commit, and the commits after it were rebuilt.

| Commit | Default cases | `collide-pairs` (plain, lazy) | Developer cases | Invariants | Crash checks |
|---|---|---|---|---|---|
| 1 `dfdc1910` | 22 SAME | SAME, SAME on rerun (the `TMPDIR` clash) | 3 SAME | 17 HOLD | 5 exit 0 |
| 2 `1cedb294` | 22 SAME | SAME, SAME | 3 SAME | 17 HOLD | 5 exit 0 |
| 3.1 `0b4a5a28` | 22 SAME | SAME, DIFFERENT (order) | 3 SAME | 17 HOLD | 5 exit 0 |
| 3.2 `6c14e098` | 22 SAME | DIFFERENT (order), DIFFERENT (order) | 3 SAME | 17 HOLD | 5 exit 0 |
| 3.3 `60e5d59a` | 22 SAME | SAME, SAME | 3 SAME | 17 HOLD | 5 exit 0 |
| end `7a6ee9fb` | 22 SAME, and `videos` ×2 SAME | DIFFERENT (order), SAME | 3 SAME | 17 HOLD | 5 exit 0 |

"(order)" is the order in which two colliding units take their names. See "`collide-pairs`" below. With the harness fix (measured): 3.1 and 3.2 give `collide-pairs` 4 of 4 SAME each (2 plain, 2 lazy; 2 of 3.2's plain runs had a swap), and the end gives 22 default cases SAME and `collide-pairs` 4 of 4 SAME. So every commit passes the matrix.

### 1. `ImportCase.source_identifier` is gone (`dfdc1910`)

- **What changed:** the field is deleted. Nothing read it: `decide()` does not use it, and `failure_of()` asks the job. The compiler confirms this, because the build and the tests pass without it.
- **Check:** the table above. The lazy `collide-pairs` case was DIFFERENT in the first run, because two matrices shared `TMPDIR` (see "Harness"). It was SAME when run again alone.
- **Lines:** −2.

### 2. The envelope is the record of a unit in flight (`1cedb294`)

- **What changed:**
  - `ImportItem<S, A, W>` holds the read (`facts`), the analysis, the record of what was written, and the error.
  - The queues, the reorder buffer and `deliver()` move the item, and the stages are given it.
  - `LoadedFile` and `ImportOutcome` are gone.
  - `FileFacts.sequence` and `FileFacts.path` are gone. The index, the test variables and the report's rename read `item.sequence`, and `PhotoAnalyzer.analyze()` is given the item's path.
  - The comment of `ImportItem` gives the rule: each field is written by one stage before the item goes to the next stage's queue, and is only read after that. It says which stage writes which field.
- **The retention bug, and its fix (measured).** At first, the dispatcher kept its list of every item until the import ended. Since step 2, an item carries its analysis and its record, so every unit's analysis and record stayed in memory. P8 (10 runs each):

  | Build | Peak memory (median) | Main thread ms/file (median) | Files/s (median) |
  |---|---|---|---|
  | `unit-base` | 945 MB | 0.706 | 1631 |
  | step 2 before the fix | 2,656 MB | 0.753 (+6.7%, Mann-Whitney p=0.04, permutation p=0.01) | 1663 (+2.0%, p=0.60) |

  The dispatcher now takes each item out of its own list (`(owned) to_dispatch[i]`) and lets go of it. A new test, `/import-pipeline/let-go`, counts the records alive while the import goes on: it fails without the fix (993 alive at once) and passes with it. The test also showed that the pipeline test used the same items for two runs. It now gives each run new items, and the dispatcher asserts that an item is new.
- **Check:**
  - The pipeline compiles in its own test executable (`testImportPipeline`), and names `ImportRequest` only in a comment (read).
  - `testImportPipeline` and `ImportV2Driver` pass.
  - The table above.
  - The camera check: 6 runs with the order alternated, and 2 self runs, all with 0 differences and no warnings.
  - P8: see "Speed".
- **Lines:** see "Lines" for the whole series.

### 3. The unit's members, and the bytes' one owner

**3.1 The source (`0b4a5a28`).** `ImportRequest` holds its unit's members, in order, each a file and its job. `paired()` makes a request of two members. The kind and the format are the master's, and `file` and `job` name it. `associated` and `associated_job` are gone. `prepare()` sums the download sizes over the members.

**3.2 The envelope and the read, with the bytes' one owner (`6c14e098`).**
- `ImportItem` has the paths of the members (`add_member()`, `path_of()`) and one `FileFacts` per member (`facts_of()`), without the nesting. `FileFacts.associated`, `ImportItem.associated_path`, `associated_contents`, `contents`, `hold` and `release_contents()` are gone, and so is `BufferedFileReader.from_memory()`.
- `prepare()` puts a download's bytes straight into the members' reads (`FileFacts.downloaded()`, without hashes). The unit's budget hold goes with member 0's read. The reader hashes them (member 0 with MD5 if the import wants it, the others without, as before), and asserts at its exit that every read has its hashes.
- The reader reads member 0 with room in the budget for the other members. Then it reads each member that the stages want (`wants_member()`, which was `wants_associated()`).
- A hold that `prepare()` made is given back when it is freed, if a download throws.
- **New tests:** `/import-pipeline/members` (a unit's members are read and released in order), and `/import-pipeline/download` (a download is hashed the same as the same files read from the disk). The download test found that the `FileFacts` constructor asserted on null hashes. That is fixed in the commit.
- **Camera check, after this commit (the goal's gate for the series):** 6 runs with the order alternated, and 2 self runs, all with 0 differences and no warnings.

**3.3 The effect and the commit (`60e5d59a`).** `ImportWritten.files` holds the library files of the members, in order, as `LibraryFiles.write_unit()` returns them, or the members' own files for a unit imported where it is. `final_file` and `final_associated_file` are gone: `file` names member 0's file, and `camera_jpeg` names member 1's. The writer builds the unit to write with one loop over the members.

The goal's fourth commit, the commit step, is in this one (read). After 3.3, `BatchImport`'s commit has no plumbing of the pair left, only its meaning: attaching the JPEG, the CAMERA development and the check that remakes the thumbnails. Those read `written.camera_jpeg` and `written.camera_development`, and there was nothing to make a loop of.

**Done, by the goal's checks:**
- **No line in the import names `associated`** (measured, the goal's grep: 0 lines, at `7a6ee9fb` and again at `5bb356d8`). The camera page and the jobs' API are outside the grep's files and are not changed.
- **The lines that name the paired file** are 71 before, of which 58 are code, in 6 files. After, there are 24, of which 22 are code, in 3 files (measured at `7a6ee9fb`, and the same at `5bb356d8`). Each line that is left is the pair's meaning:

  | File | Lines | What they are |
  |---|---|---|
  | `PhotoAnalyzer.vala` | 9 | the camera JPEG's row (`camera_backing`) and its thumbnails, made from member 1's bytes (`add_camera_jpeg()`), and the parameter that gives it |
  | `LibraryImportStages.vala` | 10 | `ImportWritten.camera_jpeg` (member 1) and `camera_development`, the analysis given member 1's read, the CAMERA development (`RawDevelopment.camera()`), and the check of which development the thumbnails show |
  | `BatchImport.vala` | 5 | attaching the CAMERA development, and the check that remakes the thumbnails |

  Before, the other lines were in `ImportPipeline.vala` (14), `BufferedFileReader.vala` (9), `FileFacts.vala` (3), and the plumbing in `LibraryImportStages.vala` (20 of its 30) and `BatchImport.vala` (1 of its 6).
- **A download's bytes have one home** (`FileFacts`), and a unit's memory is given back in one way (`FileFacts.release()` of each read, which the pipeline's `release_reads()` calls) (read).
- **Camera check** after 3.2 and at the end: 0 differences each time (see above and "End").

### 4. `VideoImportParams` is gone (`0e1be802`)

- **First check (read):** nothing outside the import calls `VideoReader.prepare_for_import()` or `Video.import_create()`. Each has one caller, in `LibraryImportStages.vala` and `BatchImport.vala`.
- **What changed:** `VideoReader.prepare_for_import()` takes the file in the library, the import id, the hash, the `VideoAnalysis` and the exposure time of the job. It gives out the `VideoRow` and the thumbnails of the preview frame. `Video.import_create()` takes the row. `ImportWritten` holds both. The type leaves `TypeRegistration` and the build.
- **Check:** `synth-video` SAME, `videos` and `videos` lazy SAME, and the video invariant cases (`videos`, `videos` cancelled at 500 ms) HOLD, at `unit-end` and again at `unit-end2`. `unit-4` and `unit-end` differ only in comments and wrapping (`7a6ee9fb`).

### 5. The item names its members through its source (`5bb356d8`)

- **Why:** the report first left one copy besides `ImportCase`: `ImportItem` held its members' paths, which copied the request's member files. The design kept it, because the pipeline does not know `ImportRequest`. The measure allows no such copy. A conflict between the design and the measure is the owner's to settle, but the first version of this report kept the copy on the design's word, without asking. A review pointed that out, the owner was asked, and decided to remove it (2026-12-04).
- **What changed:**
  - `ImportStages` has `member_count(S source)` and `member_path(S source, int member)`. `LibraryImportStages` answers from the request (for a download, the paths the job has the files under), and the reader asks the stages.
  - `ImportItem` has no paths. `add_member()`, `path_of()`, `member_count` and `path` are gone, and an item is made from its source alone (`new ImportItem<...>(request)`).
  - `BatchImport` no longer copies the members into a plain item, and `prepare()` no longer copies them into a download's. A lazy item has its request from the start, so the request names its members before `prepare()` runs (read).
  - The pipeline still knows S only through the stages. Its tests give each unit a `TestUnit` with its members' paths, and the driver's source is the path of its one file.
- **Check** (the build `unit-end2`, from the commit, measured):
  - The tests: 24 of 24, with the same 4 compiler warnings as before, none new.
  - Against `unit-base`: the 22 default cases SAME; `collide-pairs` 4 of 4 SAME (2 plain, 2 lazy); the 3 developer cases SAME; `videos` ×2 SAME. 17 invariants HOLD, 5 crash checks exit 0.
  - The camera: 6 runs with the order alternated and 2 self runs, all 0 differences, no warnings.
  - Against `own-base`: the same 3 decided differences, with the same counts (`rawjpeg600` 3,815, `ambiguous` 30 and 16); the rest SAME.
  - P8 and the speed cases: see "Speed".
- **Lines:** product code +33, −38 (−5); tests +94, −66 (measured).

## End

The end is `5bb356d8` (`unit-end2`); its checks are under step 5. Before step 5, the end was `7a6ee9fb` (`unit-end`), with these checks:
- **Against `unit-base`:** the table above. The tests give 24 of 24.
- **Camera:** 6 runs with the order alternated and 2 self runs, all 0 differences, no warnings (measured).
- **Against `own-base`:** 20 default cases SAME. `rawjpeg600` and `ambiguous` ×2 are DIFFERENT, and these are the differences the owners round decided (measured):
  - `rawjpeg600`: 3,815 differences, the same count as the owners round's, all of them the 545 camera JPEGs moving into their RAW file's folder (item 6).
  - `ambiguous`: the ambiguous files are photos of their own, and the CR2s get an embedded development (item 3).

### `collide-pairs`

In the checks above, `collide-pairs` was DIFFERENT 4 times in 12. Each time, the lines under the summary show only this (measured, read from the matrix's output):
- Two units collide in a folder, and they take their names in the order the workers finish: `IMG_0002.*` and `IMG_0002_1.*`, or the other way round. In the lazy case at 3.1, the pair `IMG_0003.ORF` + `.JPG` and a single `IMG_0003.JPG` collide in the same way. This order is the worker-order numbering the owner accepted in the ids round.
- `equiv.py` renamed B's RAW files to A's by their bytes. But the two pairs' JPGs have the same bytes, so the bytes cannot say which JPG is which, and the embedded developments (`IMG_0002_1_CR2_embedded.jpg`) are in no collision group. So the rows that join a RAW file to its JPG and its development differed: 14 differences for one swap.
- The swap is in the baseline too. Each build against itself, 6 times in each variant, alternated: `unit-base` was DIFFERENT 3 times in 12, `unit-end` 5 times in 12 (measured). With 6 runs, 4 against 2 in the plain case is not a difference the runs can see.

**The harness fix** (`e22ce612`, `build-aux/bench` only):
- `equiv.py` (`follow_units()`): when the bytes move a unit's file to another stem, the unit's other files of B follow the same stem. A file is renamed only to a file of A with the same bytes, and only if B's names stay one for one.
- `equiv-matrix.sh`: the per-file check takes a collision number out of a name when another entry of the same folder has the plain stem, and compares the entries as a multiset. The result, the duplicate and the message of each file are still compared.
- Tested on made-up libraries: the swap of two pairs and a pair against a single are the same; other bytes in a development, and a JPEG with the other unit's RAW file, are still differences (the second shows in the rows).

**With the fix (measured):**
- Each build against itself, 6 times in each variant: 24 of 24 SAME. Then 10 more of `unit-end` against itself with the whole output kept: 10 of 10 SAME, and 3 of them had a swap (two of the CR2 pair, with the embedded developments followed; one of the ORF pair against the single JPEG).
- `unit-end` against `unit-base`: the 22 default cases SAME again, and `collide-pairs` 4 of 4 SAME (2 plain, 2 lazy).
- `unit-end` against `own-base`: the same 3 DIFFERENT cases as before, with the same counts (`rawjpeg600` 3,815, `ambiguous` 30 and 16), and the rest SAME.

- `unit-3a` (3.1) and `unit-3b` (3.2) against `unit-base`: `collide-pairs` 4 of 4 SAME each, 2 plain and 2 lazy. At 3.2, 2 of the plain runs had a swap of the CR2 pair, and were SAME.

Before the fix, the differences at 3.1 and 3.2 were the same swap (read: 3.1 lazy, the ORF pair against the single JPEG; 3.2, the CR2 pair, both variants).

## Speed

The machine was not idle. The load average was 10 to 19 during the runs of the night (18 cores), and 5.5 to 16 during those of step 5 the next morning, measured with each run. The runs are interleaved, so the load falls on both builds alike, but it widens the spread.

**P8** (`SEED=1 PAD=1 MONITOR=1`, 10 runs each, interleaved, medians; the tests are Mann-Whitney and a permutation test of the medians):

| Run | Build | Main thread ms/file | Files/s | Peak memory | Load (1 min) |
|---|---|---|---|---|---|
| after step 2, with the fix | `unit-base` | 0.902 | 1260 | 937 MB | 10.3 to 13.2 |
| after step 2, with the fix | `unit-2` | 0.917 (+1.7%, p=1.00, p=0.90) | 1279 (+1.5%, p=0.94) | 937 MB | |
| end | `unit-base` | 0.829 | 1397 | 928 MB | 13.3 to 19.0 |
| end | `unit-end` | 0.820 (−1.0%, p=1.00, p=0.77) | 1334 (−4.5%, p=0.41, p=0.16) | 924 MB | |
| step 5 | `unit-base` | 0.734 | 1602 | 917 MB | 5.5 to 8.1 |
| step 5 | `unit-end2` | 0.735 (+0.2%, p=0.26, p=0.92) | 1612 (+0.6%, p=0.76, p=0.35) | 908 MB | |

The step 2 rows are the build of `1cedb294` as committed, with the retention fix, run after the fix (the runs before the fix are under step 2). The runs:
- after step 2, main thread: `unit-base` 1.079 0.861 0.998 1.049 0.765 0.926 1.030 0.877 0.802 0.806; `unit-2` 1.140 0.812 1.009 0.981 1.043 0.793 0.891 0.822 0.942 0.797.
- end, files/s: `unit-base` 1496 1390 1119 1391 1379 1404 1258 1436 1409 1457; `unit-end` 1418 1325 1255 1332 1399 1336 1452 1251 1331 1466.

No difference is one that the runs can see. The main thread's times are higher than the owners round's (0.675 to 0.702 ms per file), on both builds alike; that is the load (a guess, from the load figures).

**The other speed cases** (3 runs each, interleaved, at the end):

| Case | `unit-base` files/s (runs) | `unit-end` files/s (runs) | Main thread ms/file, base / end |
|---|---|---|---|
| `raw600` | 92.0 (94 91 92) | 98.3 (98 100 96) | 1.351 / 1.058 |
| `rawjpeg600` | 203.7 (229 193 204) | 226.3 (261 226 187) | 0.742 / 0.586 |
| `rawjpeg600` lazy | 174.2 (202 164 174) | 173.8 (211 174 158) | 0.360 / 0.396 |
| `real3k` | 456.9 (457 470 451) | 468.3 (468 496 459) | 0.427 / 0.473 |
| `real3k` lazy | 427.1 (398 427 442) | 397.9 (392 398 404) | 0.226 / 0.220 |

At step 5 (`unit-end2`, 3 runs each, interleaved, load 5.5 to 16):

| Case | `unit-base` files/s (runs) | `unit-end2` files/s (runs) | Main thread ms/file, base / end |
|---|---|---|---|
| `raw600` | 116.4 (112 116 120) | 107.9 (108 106 114) | 0.900 / 0.824 |
| `rawjpeg600` | 252.8 (318 247 253) | 316.5 (246 316 330) | 0.621 / 0.593 |
| `rawjpeg600` lazy | 207.2 (207 212 206) | 222.5 (211 222 299) | 0.421 / 0.399 |
| `real3k` | 526.7 (522 557 527) | 572.1 (582 518 572) | 0.399 / 0.400 |
| `real3k` lazy | 497.8 (498 568 486) | 494.9 (487 495 497) | 0.245 / 0.254 |

`raw600` was 7.3% lower at step 5 in 3 runs (and 7% higher at `unit-end`). Run again with 8 runs each, interleaved (load 9.6 to 12.0): `unit-base` 116.0 files/s (123 117 108 119 103 117 113 116), `unit-end2` 116.2 (107 110 116 116 120 108 122 122). The same (measured).

`raw600` and `rawjpeg600` exit 1 on both builds, because 55 of their files are skipped by design.

`real3k` lazy was 6.8% lower in files/s at the end, in 3 runs that overlap. It was run again with 8 runs each, interleaved (load 7.8 to 17.4): `unit-base` 425.0 files/s (426 434 378 424 379 459 450 414), `unit-end` 437.5 (475 434 468 426 432 425 441 466), main thread 0.257 against 0.255 ms per file. The end is 2.9% higher, which is not a difference the runs can see (Mann-Whitney U=49 of 64, permutation test of the medians p=0.26). The 3 runs were noise (measured).

## Measures, before and after

| What | Before (`fc8c7988`) | After (`5bb356d8`) | How it was counted |
|---|---|---|---|
| Types of one file, by step | 14 | 13 (`VideoImportParams` gone) | read, the design's table |
| Tuple types between the steps | 2 (`LoadedFile`, `ImportOutcome`) | 0 | grep: 0 uses |
| Lines that name the paired file | 71, of which 58 are code, in 6 files | 24, of which 22 are code, in 3 files | the goal's grep |
| Lines that name `associated` | 57 | 0 | the goal's grep |
| Facts copied into a second type | 6 kinds | 1 (`ImportCase`) | read |
| Homes of a download's bytes | 2 (the envelope, then `FileFacts`) | 1 (`FileFacts`) | read |
| Ways to give back a file's memory | 2 (`ImportItem.release_contents()`, `FileFacts.release()`) | 1 (`FileFacts.release()`) | read |
| Main thread at P8 | 0.734 ms per file (`unit-base`, the step 5 run) | 0.735 (`unit-end2`) | P8, 10 runs each |
| Peak memory at P8 | 917 MB | 908 MB | P8 |

The greps were run again at `5bb356d8`: `LoadedFile`, `ImportOutcome`, `VideoImportParams`, `source_identifier`, `release_contents` and `add_member` have 0 uses in `src` and `test` (measured).

**The types by step, at the end** (read). These are the design's end table, with no type added:

| Step | Type |
|---|---|
| 1. Source | `ImportRequest`, of members |
| 2. Read | `FileFacts`, one per member |
| 3. Analysis | `ImportAnalysis` (variants `PhotoAnalysis` and `VideoAnalysis`; `PhotoThumbnails` inside the photo's) |
| 4. Effect | `ImportWritten`, with the members' files, the video's row, and `ImportMadeFiles` |
| 5. Decision | `ImportDecision` |
| 6. Result | `BatchImportResult` |
| Mechanism | `ImportItem` (the envelope), `ImportCase` (the decision's input), `CompletedImportObject` (the display entry) |

`BatchImportResult`, `CompletedImportObject` and `PhotoThumbnails` are not changed.

**Each copy that is left** (read):
- `ImportCase` copies its fields from the item, the request and the analysis, so that `decide()` stays pure. This is the one the measure allows.
- `ImportItem`'s member paths, a copy of the request's member files, are gone (step 5). The stages name a unit's members from its source.
- For a unit imported where it is, `ImportWritten.files` holds the same files as the request's members. This is not a copy of a fact: it is what the write did, which for that unit is nothing. It is the same as before (`final_file` was the source file).

## Lines

Product code is `src/`, without tests, docs, `build-aux` and the benchmark-only files (measured, `git diff fc8c7988 5bb356d8 -- src`):

| | Added | Removed | Net |
|---|---|---|---|
| Code | 271 | 297 | −26 |
| Comments | 99 | 66 | +33 |
| Blank | 12 | 18 | −6 |
| All | 382 | 381 | +1 |

Against the measured baseline: the 12 product files that the round changes have 4,120 lines at `fc8c7988` and 4,121 at `5bb356d8` (measured, `wc -l` of each file at each commit).

By file: `ImportPipeline.vala` ±286, `LibraryImportStages.vala` ±205, `VideoReader.vala` ±68, `BatchImport.vala` ±54, `BufferedFileReader.vala` ±41, `PhotoAnalyzer.vala` ±38, `FileFacts.vala` ±29, `VideoImportParams.vala` −31, and 5 lines in 4 other files.

Tests: +212, −83 (`testImportPipeline.vala`, `ImportV2Driver.vala`, `testBufferedFileReader.vala`, `testImportDecision.vala`).

The goal reports the lines and does not gate on them. For the record, the design guessed 150 to 250 fewer, most of them from the plumbing of the pair. The plumbing did go (36 of the 58 code lines that name the pair), but the code that replaces it is about as long:
- the loops over members, and the accessors of the request's members (`member_count`, `file_of()`, `job_of()`) and of the reads (`facts_of()`);
- the fix of the retention bug, and the dispatcher's assertion (about 12 lines);
- the comments that give the envelope's rule and who writes which field (+34 net).

## Not done, or not checked

- The goal's fourth commit of step 3 (the commit step) is not a commit of its own. It is in 3.3, because the commit step had no plumbing of the pair left (read).
- The checks of `unit-4` were not run on their own. `unit-4` and `unit-end` differ only in comments and wrapping (read, `git diff 0e1be802 7a6ee9fb`), and the end's checks cover step 4.
- The camera check was not run after 3.1 or 3.3 on their own, only after 2, 3.2, `7a6ee9fb` and `5bb356d8`, as the goal asks.
- P8 was run with the machine loaded (load average 10 to 19 at night, 5.5 to 8.1 for step 5). The runs are interleaved, but a difference of less than about 5% in files/s would not show.
- A unit of more than two members is not made or tested (not in this round).
- The questions the owners round left open are not looked at (the B3 `DISK_FAILURE` abort, a download's report name, the camera page's pairing of a selected subset), and neither is the pair's date when the RAW file has no EXIF date.
- No pull request is opened.
