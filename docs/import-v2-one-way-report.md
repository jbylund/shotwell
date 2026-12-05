# Report: one way for each thing the import does, and the bugs the review found

The goal is `import-v2-one-way-goal.md`. The branch is `joe/import-v2-one-way`, from `joe/import-v2-simple` at `21d385a6`; the goal is `c885e3d7`. Every claim says whether it was measured, read from the code, or is a guess.

## In short

- The four bugs are fixed, each with a test or a run that failed before the fix (measured):
  - A: a file that changes while it is read is a "File error" of that file, and the import goes on.
  - B: after a disk-full stop, the files it cancelled are reported as the disk full, not as the user's cancel.
  - D: the progress of RAW+JPEG pairs reaches its total.
  - E: a later copy of a file that failed is no longer "already in the database". E was real: it was in the bench's `formats-bad` too, for 19 files.
- One rule for a duplicate: the same contents, whatever the file is named. Renamed copies of library photos are "already imported" now (99 of 99), not "File error".
- A refusal is kept in one place (`ImportAnalysis`), a unit is written by one call, and a file refused by its name is refused in the listing, without being read (measured: 3 of 3 such files not read).
- The checks are as the base at every step (measured), apart from the decided differences:
  - From step 4, a download is put in the folder of the date in its bytes, as a copy is. The benchmark's 7 lazy-job cases differ by their folders only.
  - From step 5, the benchmark's refused files leave the progress total.
  - The camera check (0 differences) and the hide check (SAME on 3 cards) did not change.
- Product code: +239 −295 lines, net −56 (measured).
- Not slower (measured): P8 1768.5 against 1774 files/s (p 0.82), main thread 0.483 against 0.494 ms a file (p 0.15); the other cases are level in files/s, `raw600` and `real3k` in 8 runs (p 0.80 each). `raw600`'s main thread is 9% higher in 8 runs at p 0.06, the other way round in 3: not significant, noted to watch.
- For the owner: whether a later copy of a file that failed should give that file's reason ("Unable to decode file") in place of "File error". See "Not done".

## Where it started

- The baseline build `oneway-base` (the goal's commit, `c885e3d7`: the product code of `21d385a6`; image `shotwell-bench:p8`) passed `build.sh --test` with 24 of 24 (measured), before any change.
- The camera and hide-check builds of the base are `cam-simple-c7` and `camh-simple-c7`, built in the simple round from `21d385a6` with the same patches: the same product code, so they were not built again.
- The observers' record of the base is `simple-c7`'s, from the simple round, for the same reason.
- The simple round's open check (8 runs of the two speed cases that were lowest in its 3 runs): see "Speed".

## The checks of each step

Against `oneway-base`, at `THUMBNAIL_TOLERANCE=8` (the scratchpad's `checks.sh`): the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, the 20 invariant cases, the 5 crash checks. Then the observers' record (2 runs of 4 cases), the camera check (6 runs with the order alternated and 2 self runs) after steps 1, 2, 4 and 5, and the hide check (3 cards) after steps 2 and 4. The checks ran at the head of each step: for step 1 that is the head of its four commits.

All measured; `meson test` is from `build.sh --test` of each build.

| Build (step) | `meson test` | Matrix: SAME, HOLDS | Crash | Observers (2 runs of 4 cases) | Camera | Hide check |
|---|---|---|---|---|---|---|
| `oneway-base` | 24 of 24 | | | (`simple-c7`'s record) | | |
| `oneway-c0` (0) | 22 of 24: the 2 new tests of A and B fail, as they should | | | | | |
| `oneway-c1` (1) | 24 of 24 | 28, 20 | 5 of 5 | timing only (below) | 0 differences, 6 + 2 self | |
| `oneway-c2` (2) | 24 of 24 | 28, 20 | 5 of 5 | timing only | 0 differences, 6 + 2 | SAME on 3 cards, before and after |
| `oneway-c3` (3) | 24 of 24 | 28, 20 | 5 of 5 | timing only | | |
| `oneway-c4` (4) | 24 of 24 | 21, 20; 7 DIFFERENT, the lazy cases' folders (step 4) | 5 of 5 | timing only | 0 differences, 6 + 2 | SAME on 3 cards, before and after |
| `oneway-c5` (5) | 24 of 24 | 21, 20; the same 7 | 5 of 5 | timing, and `n99fail`'s progress total (step 5) | 0 differences, 6 + 2 | |

"Timing only": in some runs the second `cancel` run imports another number of files before the cancel (96 against 99, for example), and a `pairsfail` run has one progress tick where the other has none. Two runs of the base differ from each other in the same way, so it is the timing of the runs, not the code. No run had a rule problem.

The hide check and the camera check use `camh-simple-c7` and `cam-simple-c7` as the base: built in the last round from `21d385a6`, which has the same product code as `c885e3d7`.

own-base (the owners round's base, against `oneway-c5`; measured): 15 SAME. Of the 9 DIFFERENT, 3 are the owners round's own, as at the end of the last round (`rawjpeg600`, `ambiguous`, `ambiguous` with lazy jobs, which now also has step 4's folders), and 6 are the other lazy cases of step 4.

## Step 0: the tests of the bugs, and the benchmark hooks (`da17a36f`, tests and benchmark only)

- `progress_bytes` in the benchmark's result: the bytes done and the total of the progress at the end of an import.
- `SHOTWELL_BENCHMARK_FAIL_WRITE_EVERY=n`: the write of every n-th unit fails (`FileError.ACCES`, a `FILE_WRITE_ERROR`).
- `SHOTWELL_BENCHMARK_REIMPORT=renamed`: the files are imported once, then copies of them, each named as a PNG (`a.jpg.png`), are imported.
- Unit tests of A (`/buffered-file-reader/shrinks`, `/grows`: the file changes while the reader waits for room in the budget, after it has looked at it) and of B (two rows of the decision table).

On `oneway-c0` (measured):

| Bug | Test | On `oneway-c0` |
|---|---|---|
| A | `/buffered-file-reader/shrinks` | fails: "400 bytes were read of 1000 is Disk failure, not FILE_ERROR". `/grows` does not run (the test binary stops at the first failure); read from the code, the base reads the first 1,000 bytes of the 1,400 and imports them |
| B | 2 rows of `/import-decision/order` | fail: a file the stop cancelled before it was read gives `USER_ABORT BY_SOURCE`, and after it was read `USER_ABORT FROM_ERROR`, not `DISK_FULL` |
| D | `s1-n99-pairs`, `progress_bytes` | 2,583,945,132 done of 2,828,275,945 at the end; `s1-n99` (with 36 pairs) 2,336,120,541 of 2,424,981,762 |
| E | `dupes` with `SHOTWELL_BENCHMARK_FAIL_WRITE_EVERY=1` | real: `b/IMG_5.JPG` and `b/IMG_6.CR2` are "already in the database" as duplicates of `a/IMG_1.JPG` and `a/IMG_2.CR2`, whose writes failed |
| C (the misnamed copy) | `s1-n99` with `SHOTWELL_BENCHMARK_REIMPORT=renamed` | 99 of 99 renamed copies of library photos are `FILE_ERROR`; the 36 renamed camera JPEGs of pairs (developments, not photos of the library) are imported, as they are at every step |

## Step 1: the bugs

### A: a file that changed while it was read is a failure of the file (`e4a29cbb`)

The reader throws `FileReadError.CHANGED` when the bytes read are not the size the file had when it was looked at, or when the file has another size after the read (one more `stat()` per file). `convert_error()` has no case for it, so it is the caller's default, `FILE_ERROR`, and the import goes on. A read error of the disk (`EIO`) is still `IOError.FAILED`, a `DISK_FAILURE`. A file rewritten with the same size while it is read is not seen (read from the code): the goal's decision was about the size.

### B: a file that a stop cancelled is a failure of the stop (`d5ffa695`)

`decide()` gives the stop's result to a file whose error is `IOError.CANCELLED`, as it does to one with no error.

### D: the progress of a unit is the bytes the listing counted for it (`3bed7f24`)

`ImportRequest.listed_size` is what the listing put in the total for the unit (summed for a pair), and `progress_size()` is that, whether the unit was read or not.

### E: a later file is a duplicate of an earlier one only if that one is imported (`ba923720`)

`ImportIndex.imported()` marks the first file of a contents once the committer has imported it; `earlier_in_import()` names only a marked one. The committer decides in file order, so the earlier file's fate is known when the later one comes. The later file was left alone by its worker (nothing was analyzed or written), so it is a `FILE_ERROR`, with the warning of a file whose photo was removed meanwhile, which now says "in the library or in an earlier file of the import".

On `oneway-c1` (measured): `s1-n99-pairs` ends at 2,828,275,945 of 2,828,275,945, `s1-n99` at 2,424,981,762 of 2,424,981,762; `dupes` with every write failing has 3 write failures and 2 `FILE_ERROR`, and 0 "already imported"; `dupes` alone is as before (2 duplicates of the imported files). The unit tests pass.

E is in the bench's `formats-bad` too (measured, found after the steps, in the runs of step 5): its empty and text-only files have the same contents in each format, and the first of each (`webp_empty.webp`, `webp_text.webp`) fails to decode. On `oneway-base` and `oneway-c0` 19 of the later ones are "already in the database" as duplicates of those two, which are not in the library; on `oneway-c1` to `oneway-c5` they are "File error" (the other 3 duplicates, of a photo that is imported, stay). The matrix did not show it: `formats-bad` is an invariant case, which is not compared with the base. A later copy of a file that failed now says "File error", not the earlier file's reason ("Unable to decode file"), because it was not analyzed: whether it should give the earlier file's result is the owner's (see "Not done").

## Step 2: one rule for a duplicate (`f64bfbf0`)

A photo or a video is a duplicate of a row of the library when the row has the same XXH3, or has no XXH3 and the same MD5 (a row from before XXH3), or has the same file name (`DatabaseTable.get_duplicate_row_ids()`, one query that `PhotoTable` and `VideoTable` both use). The file format and the name of the file in the import are not part of the rule now. The name term stays because it is how a photo in the trash whose file was changed since is found (read from the code).

The generic `<S>` of `ImportCase`, `ImportLibraryView`, `decide()`, `ask_library()` and `revive_from()` went with it, and `ImportCase.source`: the decision no longer looks at the request.

On `oneway-c2` (measured): the 99 renamed copies of library photos are "already imported" (99), not `FILE_ERROR`; the 36 renamed camera JPEGs are imported as before. That is the report the owner chose: the hash alone.

## Step 3: a refusal is kept in one place (`63fb55c7`)

`ImportAnalysis.refuse(result, file)` is the only place a unit is refused: it sets the result, the refused file and the kind `REFUSED`. `ImportWritten.refused` is gone, the thumbnail makers return their result in place of setting it on the analysis, and `case_of()` does not merge two places any more. There are 5 calls of `refuse()` (read from the code).

## Step 4: a copy and a download are written by one call (`39dff1ad`)

`write_files()` calls `LibraryFiles.write_unit()` once. The folder is picked from the metadata read from the bytes, and where they have no date, from the time of the file: the reader's look at it, or for a download the job's time. The source file's time is not looked up a second time. `BatchImportJob.get_download_metadata()` is gone, with the camera job's copy of the preview's metadata.

What changes (read from the code): a camera file whose bytes have another date than gphoto gave for it at the preview, or none because the preview's fetch of its EXIF failed, goes into another folder than before. The camera check has no such file: 0 differences in 8 runs on `oneway-c4` (measured).

The benchmark's lazy jobs (`SHOTWELL_BENCHMARK_LAZY_JOBS=1`, files imported as downloads, one job a file) are where the change shows (measured). On the base their job gave no metadata, so every file went into the folder of its modification time: all 99 files of `s1-n99` in `2026/11/06`, the day the corpus was made. On `oneway-c4` they go into the folders of their EXIF dates, and the 99 names are the same as those of a plain copy of the same files. So the 7 lazy cases of the matrix whose files have dates (`s1-n99`, `s1-n99-pairs`, `s1-n99` with `SHOTWELL_FAIL_EVERY=7`, `corrupt-jpeg`, `ambiguous`, `dupes`, `collide-pairs`) are DIFFERENT from the base from step 4 on, by their destinations; with the folders taken out of the names, their per-file results, results and counts are the same as the base's (measured, on the runs the matrix kept). `real3k` and `collide`, lazy, are SAME.

## Step 5: a file refused by its name is refused in the listing (`899d2ba1`)

A file given by itself (not from a folder) whose name is not of a kind that is imported is reported by the listing, with the result of its kind (`ImportFileKind.refusal()`), and its bytes leave the total. It is not read, and no worker sees it. The kind `REFUSED_BY_NAME`, its constructor, its step in `decide()` and its row of the decision table are gone. A file from a folder walk with such a name was already left out by the walk (read from the code).

The benchmark's `SHOTWELL_FAIL_EVERY` and `SHOTWELL_SKIP_EVERY`, which made `analyze()` refuse every n-th file by name, are in the listing now too (`#if BENCHMARK`, after the pairing): they refuse the n-th unit of the listing, not the n-th file a worker takes. With them the matrix's fault cases are SAME as the base at step 5 (`s1-n99` with `SHOTWELL_FAIL_EVERY=7`, `s1-n99-pairs` with `=5`; measured), so the same files are refused. What the observers see changes in one way: the refused files' bytes leave the progress total, as a refusal's do. `n99fail` has a total of 2,069,144,294 bytes on `oneway-c5` and 2,424,981,762 on the base and on `oneway-c4` (measured; the 14 refused files are 355,837,468 bytes).

The count the goal asks for (measured): a set made for it, `names-refused` (added to the bench's corpus volume: the 4 files of `dupes/a`, and `notes.txt`, `photo.dat` and `layers.xcf`, the last two with the bytes of a JPEG), imported as lazy jobs so that each file is a job given by itself:

| Build | Downloads (`ordered_prepare_items`) | The 3 named files | Progress total |
|---|---|---|---|
| `oneway-base` | 6 | "Not an image file" each, after they were read | not counted (before step 0's field) |
| `oneway-c4` | 6 | the same | 43,985,897 |
| `oneway-c5` | 3 | the same, from `ImportList` | 36,281,043 (the 3 files' 7,704,854 bytes less) |

So no file refused by its name is read at step 5. `layers.xcf` is `NOT_AN_IMAGE` too (`Photo.is_file_image()` does not know the extension), so the `UNSUPPORTED_FORMAT` refusal is from the code, not from a run. An unreadable such file was not tried: the runs are as root, which reads any file. The bench's `formats-bad` and `formats-good` sets, also run as lazy jobs on base and step 5, have no file refused by its name (their unsupported files have names of images) and give the same downloads (85, 63) on both.

## Step 6: the design notes (`1744a3e9`)

`import-v2-design.md` has an "As built (2026-12-05)" note at P6, P10, P12, P15, P16, section 4 and section 7, and section 5's note is new. P15 (pairing the camera files once) is not built: it was out of this round. The comment of `ImportIndex` no longer names tombstones, which it does not have.

## Speed

All measured, each run started under the load gate (1-minute load under 5), the order of the two builds turned each run; p from a Mann-Whitney test.

P8 (3,000 files into a library of 100,000), `oneway-base` against `oneway-c5`, 10 runs each, load 4.74 at the start and 3.49 at the end:

| | `oneway-base` | `oneway-c5` | p |
|---|---|---|---|
| files/s, median | 1774 | 1768.5 | 0.82 |
| main thread, ms a file, median | 0.494 | 0.483 | 0.15 |

The other cases, 3 runs each (load 3.49 to 5.86 at the runs' starts and ends):

| Case | `oneway-base` files/s | `oneway-c5` files/s | main ms a file, base / c5 |
|---|---|---|---|
| `raw600` | 133.0 (113 134 133) | 129.9 (110 130 133) | 1.478 / 1.265 |
| `rawjpeg600` | 301.3 (329 301 244) | 327.8 (264 328 336) | 0.613 / 0.569 |
| `rawjpeg600`, lazy | 247.4 (247 247 288) | 247.6 (240 255 248) | 0.471 / 0.479 |
| `real3k` | 658.6 (592 659 660) | 636.4 (638 590 636) | 0.321 / 0.312 |
| `real3k`, lazy | 610.6 (611 625 529) | 643.5 (643 662 554) | 0.253 / 0.250 |

The raw sets exit 1 on every build (their 55 CR3 files are not supported), as in the rounds before.

`raw600` and `real3k` were lower in 3, so they ran 8 times each (load 3.59 to 6.62 at the runs' ends):

| Case | `oneway-base` files/s | `oneway-c5` files/s | p | main ms a file, base / c5 | p |
|---|---|---|---|---|---|
| `raw600` | 133.4 (130 133 134 136 133 134 130 126) | 133.5 (130 130 129 134 133 134 134 134) | 0.80 | 1.308 / 1.423 | 0.06 |
| `real3k` | 640.1 (598 640 663 640 640 606 640 673) | 640.2 (606 579 659 594 640 656 640 673) | 0.80 | 0.319 / 0.325 | 0.72 |

Neither is slower in files/s. The main thread of `raw600` is 9% higher in the 8 runs with p 0.06, where in the 3 runs it was 14% lower: not shown to be real, and the main thread is not what bounds `raw600` (its files/s are the same). It is the one figure to watch in the next round's runs.

The check the simple round left open (8 runs of the two cases that were lowest in its 3), run before the steps: `oneway-base` (the simple round's product code) against `tidy-base`, under a load of about 5 to 6 (over the gate's 5 at some runs' ends): `rawjpeg600` 249.0 against 295.5 files/s (p 0.16), `real3k` lazy 554.5 against 552.7 (p 0.19). Neither difference is significant.

## The measures of "What is there now", before and after

Read from the code, `c885e3d7` against the head of the round (`1744a3e9`):

| Measure | Before | After |
|---|---|---|
| Rules for a duplicate | 2: the workers' `ImportIndex` (XXH3 alone), and the SQL of `PhotoTable.get_duplicate_stmt()` (`filename OR ((xxh3 OR legacy md5) AND file_format)`, the format from the file's name) | 1 rule, the hash alone, in the same 2 places: `ImportIndex` for the files of the import, and `DatabaseTable.get_duplicate_row_ids()` (`filename OR xxh3 OR (no xxh3 AND md5)`) for the library, one query that photos and videos share. The filename term finds a photo in the trash whose file changed since |
| Places a refusal is kept | 3: `ImportAnalysis.kind/result/refused_file`, `ImportWritten.refused` (and `write_photo()` could change `PhotoAnalysis.result`), merged in `BatchImport.case_of()` | 1: `ImportAnalysis`, set only by `refuse()` (5 calls); nothing to merge |
| Ways a unit's files are written | 2 calls of `LibraryFiles.write_unit()` | 1 |
| Times the modification time is taken for one photo | 3 | 2: the written file's (`final_timestamp`, the row's), and the camera JPEG's of a pair; the source file's is the reader's look at it |
| Where a file refused by its name is refused | after it is read and hashed, in `analyze()` | in the listing, not read (measured: see step 5) |
| Design notes that do not match the code | P6, P10, P12, P15, P16, section 4, section 5's note, the `ImportIndex` comment | none that I found; P15 says it is not built |

## Lines of product code

`git diff -U0 c885e3d7 1744a3e9 -- src`, without `src/BenchmarkImport.vala`: +273 −309, net −36 (measured). Of these, the lines inside `#if BENCHMARK` blocks of product files (the progress fields, the write fault, the listing's refusal hooks, and the analyzer's hooks that moved out) are +34 −14; without them the product code is +239 −295, net −56. So there are fewer product lines than in `oneway-base`. Tests, docs and `build-aux` are not counted.

## Not done, or not checked

- **A file rewritten with the same size while it is read** is not seen: the check is on the size, as decided (read from the code). Seeing it would take a time or a hash of the file again.
- **A later copy of a file that failed** says "File error" (E's fix), not the failed file's own reason: in `formats-bad`, 19 empty and text files that are copies of a file that could not be decoded (step 1, measured). Giving the later file the earlier one's result would be a change to what the import gives: the owner's.
- **The `UNSUPPORTED_FORMAT` refusal in the listing** is read from the code; the run of step 5 has only `NOT_AN_IMAGE` names. **An unreadable non-image given by itself** was not tried (the runs are as root).
- **A camera file whose bytes have another date than gphoto's preview** goes into another folder from step 4 (read from the code); the camera check has none, and no real camera was tried.
- **The hide and camera checks' base builds** are the last round's (`camh-simple-c7`, `cam-simple-c7`), from the same product code; they were not built again from `c885e3d7`.
- **The observers' fault case** (`n99fail`) refuses its files in the listing from step 5, so its progress total is smaller than the base's (measured); the same files are refused.
- **The main thread of `raw600`** is 9% higher at step 5 in 8 runs (p 0.06) and 14% lower in 3: not shown to be real, and not looked into. Files/s are the same.
- **The main thread of `real3k`** is higher than in the tidy round since that round's step 3, with the same files/s; its cause was not looked for in this round either.
- **Pairing the camera's files once** was out of this round (the page and the listing both pair them).
- No pull request, issue or comment was made; the branch is pushed to the fork.
