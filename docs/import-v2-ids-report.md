# Report: the workers write everything an import makes

The round of `docs/import-v2-ids-goal.md`, on `joe/import-v2-ids` (from `ca76ad1f`, fork PR #74). Baseline build `ids-base` from `ca76ad1f`: `meson test` 23 of 23. The head: 24 of 24 (the new test is `row-id-counter`).

All four items are done. Two kill-test failures that item 2 brought in are fixed. One check is not met: `cam2-import.sh` does not give 0 differences. The baseline does not give 0 either: it is a LibraryMonitor race from before this round, and item 2 makes it show more often. See "Not done or not checked" below; that one is a decision for the owner.

## The commits

| Commit | What |
|---|---|
| `efcb815d` | item 1: row ids from a counter |
| `579624dc` | item 2: the workers write the thumbnails; the `ThumbnailWriterJob` stage is deleted |
| `88ded6f6` | bench: `crash-check.sh` passes variables to the killed run |
| `432c3f62` | item 3: a camera download is named and written in `write()`, as a copy is |
| `3e558eab` | item 4: the bytes of a download in the item only |
| `3ea5401a` | fix for item 2: a killed import's thumbnails are journaled before they are written |
| `38d0a970` | fix for item 2: a copy's name is journaled before the file is made |
| `981c04a2` | bench: `crash-check.sh` lists the files it finds without a row |
| `cb612dd3` | rest of item 3: the record of what an import made has no claims |

## Item 1: row ids from a counter

What changed: `RowIdCounter` (`src/db/RowIdCounter.vala`) is seeded with `MAX(id)` when the table is opened, and hands out the next id. `PhotoTable` and `VideoTable` each have one. Every insert takes its id from the counter and binds it explicitly:

- `PhotoTable.add()`: the import, the LibraryMonitor's auto-import, and any other caller;
- `PhotoTable.duplicate()`: the Duplicate command;
- `VideoTable.add()`.

grep shows that these are the only three `INSERT INTO PhotoTable/VideoTable` in `src`. `add()` takes an id reserved earlier (`reserve_id()`), or takes the next one from the counter.

The counter uses a mutex, not an atomic: that was your decision. The import takes one id per file.

Checks:

- Unit test `test/testRowIdCounter.vala`. Ids from 8 threads × 1,000 are unique and larger than the table's largest. A row gets the id it was given. An id that was handed out and never inserted is not handed out again. An empty table starts at 1.
- Matrix against `ids-base` (`ids-i1`): 17 of 17 SAME. Invariants: 13 of 13 HOLDS.
- Start-up of the 1,000,000-photo snapshot, interleaved (`import_start_s`): `ids-base` 11.89 and 9.98; `ids-i1` 13.58 and 10.13. That is within the spread.

## Item 2: the thumbnails are written by the workers

What changed:

- `LibraryImportStages.write_thumbnails()` reserves the row's id and writes the three thumbnails under their final names. It uses `ThumbnailCache.write_encoded_for()` for JPEG bytes as they are, or `write_pixbufs_for()` for pixbufs. The names come from `Photo.thumbnail_name_for()` / `Video.thumbnail_name_for()`. The main thread makes the row with that id (`import_create(..., reserved)`).
- A thumbnail that cannot be written refuses the file in `write()` (`refuse_written()`), with the result of the error.
- Deleted: `ThumbnailWriter.vala` (76 lines), the `import_workers` pool, `ready_thumbnails`, `flush_import_jobs()`, `max_outstanding_import_jobs`, and the writer's completion and cancel callbacks.

Two fixes were needed for a kill in the middle of an import (`crash-check.sh`):

- `3ea5401a`: the clean-up at the next start deleted the thumbnails of photos whose rows had been committed. The fix:
  - a thumbnail now counts as known when the id in its name has a row (`is_thumbnail_of_a_row()` in `main.vala`, with `PhotoTable/VideoTable.has_row()`);
  - each thumbnail goes into the journal before it is written;
  - a JPEG thumbnail is written into its own file, not through GIO's temporary file of another name.
- `38d0a970`: `generate_unique_file()` claims a name by making an empty file, and the journal was told of the name only after that. A kill in between left an empty file in the library with no row. The baseline has the same order. The workers now journal four lines per photo instead of one, so they wait on the journal with the empty file already made: the new build hit it in 3 of 52 kills, the baseline in 0 of 30. The fix: the name is journaled before the file is made. A name that exists already is passed over without being journaled, so the clean-up never deletes a file that the import did not make. These claims are made one at a time.

Checks:

- grep in `src`: 0 for `ThumbnailWriterJob`, `ready_thumbnails`, `flush_import_jobs` and `max_outstanding_import_jobs`. `import_workers` is found once, as a field name in the benchmark's JSON output (`BenchmarkImport.vala`). 0 for `import_failed(` in `BatchImport.vala`.
- Matrix on the final build `ids-i5`, `THUMBNAIL_TOLERANCE=8`: 14 of 17 SAME. The three that are DIFFERENT are all lazy cases:
  - `real3k` lazy: the reports are the same, and 2 photos have thumbnails 1 px taller (85 against 86). The counters account for it: `library_photo_generate_thumbnails` is 2 in `ids-base` (its LibraryMonitor race made those thumbnails again) and 0 in `ids-i5`.
  - `corrupt-jpeg` lazy and `s1-n99` lazy with `SHOTWELL_FAIL_EVERY=7`: see item 3.
- Matrix on the head build `ids-i6` (`cb612dd3`): 15 of 17 SAME, `real3k` lazy included; this time the baseline made no thumbnails again. The two DIFFERENT are the same two report changes as above. Invariants: 13 of 13 HOLDS.
- Invariants: 13 of 13 HOLDS. This includes no thumbnail without a row, and no journal left.
- `crash-check.sh`, `ids-i5` (each kill is followed by a start of the killed library):

  | Case | Runs passed |
  |---|---|
  | `real3k`, killed at 700 ms | 30 of 30 (`ids-i4c`, before `38d0a970`: 28 of 30; `ids-base`: 23 of 30) |
  | `rawjpeg600` at 1500 ms | 3 of 3 |
  | `real3k` lazy at 1500 ms | 3 of 3 |
  | `rawjpeg600` lazy at 2000 ms | 3 of 3 |
  | `s1-n99-pairs` lazy at 600 ms | 3 of 3 |
  | the same four, in the final gates | 4 of 4 |

  The baseline's 7 failures are all photos with a row but not all of their thumbnails: the baseline wrote the thumbnails after the row. The new build has none of these.
- Speed: see the table at the end.

What follows from it (reported, not decided):

- **Cancel:** every photo that has a row when the user cancels now stays. Before, some were removed, depending on timing.
- **The order of results:** successes are reported in the order of the files. H1 compares sorted results, so it is not affected.

## Item 3: a camera download is named and written like a copy

What changed:

- `CameraImportJob.download()` and `LazyCopyJob.download()` read the bytes and record what the names are made from: `download_basename`, `download_metadata`, `download_time` and `associated_basename`. They claim nothing and blacklist nothing.
- `write()` names and writes the files with `LibraryFiles.write_download()` and `write_download_next_to()` (the camera JPEG of a pair), the same way it writes a folder copy.
- `write_claimed()` is gone. `ImportMadeFiles.add_claimed()` and its release callback are gone too (`cb612dd3`).

You decided that a download that fails is reported by its camera path. That is the only change in what the import reports: a failed file is now `SRC/c_trunc_after_sof.jpg` where the baseline gave `LIB/2026/11/07/c_trunc_after_sof.jpg`.

Checks:

- grep: 0 for `write_claimed`, and 0 for `add_claimed` in `src`. No blacklist call in `download()`; the ones in `DiscoveredCamera.vala` and `BenchmarkImport.vala` are in `prepare()`, the v1 path.
- Matrix, lazy cases:
  - `corrupt-jpeg` and `s1-n99` with `SHOTWELL_FAIL_EVERY=7` are DIFFERENT only in the per-file results. These are the failed files, now reported by their camera path (2 records and 14 records). The libraries are the same: 0 differences.
  - `real3k` lazy: see item 2.
  - The other lazy cases are SAME.
- No name in the library changed. In `cam2-import.sh` the differences are in thumbnails only, and the files and rows match.
- `cam2-import.sh`: **not 0**. See "Not done or not checked".
- Crash check with the lazy jobs: passes (item 2).

## Item 4: the bytes of a download in the item only

What changed: `download()` loads the bytes into `request.download_item.contents` and `associated_contents`. The item is set on the request while `download()` runs. `ImportRequest.contents` and `associated_contents` are gone.

Checks:

- grep: 0 for the two fields.
- Bytes read per corpus byte (`rchar/B`), the same as the baseline: `real3k` lazy 1.000 in both builds, `rawjpeg600` lazy 1.085 in both builds.
- The lazy cases: as in item 3.

## Speed

On a laptop with other work running; the load is given with each table. Interleaved with `ids-base`.

P8 (3,000 files of 27 KB into 100,000 photos), measured first, 5 runs each, load 7 to 8:

| Build | Main thread, ms per file (median, runs) | Files/s (median, runs) |
|---|---|---|
| `ids-base` | 0.721 (0.821 0.635 0.660 0.721 0.925) | 1,461 (1,334 1,558 1,594 1,461 1,228) |
| `ids-i5` | 0.741 (0.741 0.756 0.880 0.664 0.706) | 1,587 (1,587 1,506 1,310 1,689 1,617) |

The main thread's median is 20 µs per file higher, which is well inside the spread of both builds. Files/s is 9% higher. An earlier run of `ids-i4` at load 16 gave 0.904 against the baseline's 0.971. I read this as no change on the main thread. If you want it settled, it needs more runs on a quiet machine.

The other cases, 3 runs each, load 11:

| Case | Build | Time (s) | Files/s | Main thread, ms per file | Runs (files/s) |
|---|---|---|---|---|---|
| `raw600` | `ids-base` | 4.718 | 115.5 | 0.904 | 116 116 100 |
| `raw600` | `ids-i5` | 4.555 | 119.6 | 0.924 | 120 121 120 |
| `rawjpeg600` | `ids-base` | 4.350 | 250.6 | 1.415 | 289 251 231 |
| `rawjpeg600` | `ids-i5` | 3.882 | 280.8 | 1.490 | 281 280 307 |
| `rawjpeg600` lazy | `ids-base` | 5.285 | 206.2 | 1.289 | 210 206 192 |
| `rawjpeg600` lazy | `ids-i5` | 5.035 | 216.5 | 1.287 | 216 206 232 |
| `real3k` | `ids-base` | 5.116 | 586.4 | 0.331 | 586 589 545 |
| `real3k` | `ids-i5` | 5.187 | 578.4 | 0.339 | 578 565 591 |
| `real3k` lazy | `ids-base` | 5.911 | 507.5 | 0.237 | 507 520 508 |
| `real3k` lazy | `ids-i5` | 5.534 | 542.1 | 0.231 | 553 542 530 |

Nothing is slower beyond the spread of the runs. `real3k` is 1.4% lower in files/s, inside its spread (545 to 591).

## Lines of product code

`git diff ca76ad1f HEAD -- src`, without the benchmark-only files (`BenchmarkImport.vala`, `BenchCounters.vala`): 19 files, **+468 / −329, 139 more lines.**

| Commit | Added | Deleted |
|---|---|---|
| item 1 `efcb815d` | 76 | 12 |
| item 2 `579624dc` | 154 | 193 |
| item 3 `432c3f62` | 90 | 53 |
| item 4 `3e558eab` | 19 | 21 |
| fix `3ea5401a` (thumbnails in the journal) | 92 | 15 |
| fix `38d0a970` (names journaled before the claim) | 50 | 30 |
| `cb612dd3` (no claims in the record) | 14 | 32 |

The items alone are 46 lines more. Item 2 removed a stage and a thread pool, so it has fewer lines. The two crash fixes add 97 lines: they close windows that the stage after the commit used to hide. Tests: +102 / −14.

What is simpler, beyond the line count:

- Everything an import writes is written in one place, the worker's `write()`.
- The main thread decides and makes rows. It no longer runs a second pool, and no failure can come after a row exists.
- Cancel no longer depends on timing.

## Not done or not checked

1. **`cam2-import.sh` does not give 0 differences.** Across 12 runs of each build against itself:
   - `cam-ids-base` differs in 1 run;
   - `cam-ids-final` differs in 5 runs;
   - in the final gates, the cross runs (order alternated) gave 0 differences in 5 of 6, and 6 in the other.

   Every difference is the three thumbnails of one RAW+JPEG pair. The files and the rows are the same.

   The cause is a LibraryMonitor race from before this round. The monitor's walk of the library at start-up (`LibraryMonitor.file_discovered()`) does not check the blacklist. A pair's camera JPEG that the import writes while the walk runs is listed as unknown. When the walk ends, `PhotoMonitor.relink_editables_and_developments()` matches it "by file characteristics alone" with several photos and gives it to the first. That photo's thumbnails are then made again from another source. Both builds log about 24 of these warnings a run:

   `Unknown file …/c00070_Nikon_D600_14bit_lossless.JPG could be matched with 9 photos; giving to …`

   The baseline's stage after the commit usually wrote the import's thumbnails over the ones the monitor made. Now the workers write them first, so the monitor's are the ones that stay more often. A bisect of the camera build puts the change at item 2 (`cam-ids-i2`: 2 of 6 runs differ; `cam-ids-i3`: 2 of 6).

   Fixing it means changing the LibraryMonitor or the PhotoMonitor, outside this round. It is the owner's decision.
2. **The start-up of the 1,000,000-photo snapshot** was run only for item 1, with one run per build in each order. It was not run again after items 2 to 4.
3. **P8** was not run on a quiet machine. The main thread's median is 20 µs per file higher, inside the spread (see "Speed").
4. **The `collide` set** was not run on its own in this round.
5. **One kill failure on `ids-i4c` was not captured** (1 problem in the first 3 runs). It came before `crash-check.sh` listed the files, and it was most likely the same empty claimed file. It has not appeared again on `ids-i5`: 0 of 30, and 0 of 13 in the other cases.
6. **The non-JPEG thumbnails** (a format other than JPEG for `write_pixbufs_for()`) still go through GIO's `replace()`. A kill during that write can leave a temporary file in the thumbnail folder. In these runs, every thumbnail is a JPEG.
7. **The other in-process writers of the library** that claim a name without telling the journal (a RAW development's claim in `RawSupport` and the v1 `prepare()` paths) can still, in theory, take a name between the import's check that it is free and the claim. In that case the import's journal names a file that is not its own. The development's names follow a different pattern from the files the import copies, so I don't expect them to collide.
