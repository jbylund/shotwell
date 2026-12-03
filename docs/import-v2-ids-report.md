# Report: the workers write everything an import makes

The round of `docs/import-v2-ids-goal.md`, on `joe/import-v2-ids` (from `ca76ad1f`, fork PR #74). Baseline build `ids-base` from `ca76ad1f`: `meson test` 23 of 23. The head: 24 of 24 (the new test is `row-id-counter`).

All four items are done, and the checks of the goal pass on the head build `ids-i7` (`ab5238dd`). Item 3 changes which camera file gets which numbered name when names collide; the owner accepted that (2026-12-03), and `equiv.py` now pairs such files by their bytes (see item 3). Three fixes were needed on the way:

- two for a kill in the middle of an import (item 2);
- one for a LibraryMonitor race from before this round, which made `cam2-import.sh` differ and which item 2 made show more often.

The last one is outside the import. It is its own commit, so it can be dropped or sent on its own (see item 3).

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
| `ab5238dd` | fix for item 3's camera check: a file the LibraryMonitor's walk found unknown is not matched if an import is writing it, or if a monitor knows it by now |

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
- The same on the head build `ids-i7`. Timing, 3 runs each: `ids-base` 10.91, 11.11 and 10.44; `ids-i7` 10.48, 10.14 and 12.31. All `ok`, 1 file imported, 0 failures.
- The rows after the start, 2 runs each with `ROWS=1` (`docs/import-measurements/rows-fingerprint.py`): every run of both builds gives the same fingerprint for every table. That covers the 1,000,000 photos of the snapshot (all columns), the 33,325 events, and the one photo and one event that the start added.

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
- Matrix on `ids-i6` (`cb612dd3`): 15 of 17 SAME, `real3k` lazy included; this time the baseline made no thumbnails again. The two DIFFERENT are the same two report changes as above. Invariants: 13 of 13 HOLDS.
- Matrix on the head build `ids-i7` (`ab5238dd`): 14 of 17 SAME. The DIFFERENT are the same three:
  - `real3k` lazy: 3 photos with thumbnails 1 px taller; `library_photo_generate_thumbnails` is 7 in `ids-base` and 0 in `ids-i7`;
  - the two report changes.

  Again with the `equiv.py` that pairs colliding names (item 3): 15 of 17 SAME, `real3k` lazy included (the baseline made no thumbnails again that time); the two DIFFERENT are the two report changes.

  Invariants: 13 of 13 HOLDS. Crash check: the four cases pass, and 10 more `real3k` kills at 700 ms pass.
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
- **Names: one change, accepted by the owner (2026-12-03).** Among camera files with the same name and the same date folder, which file gets the plain name and which gets `_1`, `_2` used to follow the order of the files. Now it follows the order the workers finish, as folder copies have since the last round. The set of names is the same, and each name's row, thumbnails and bytes stay together. Before the pairing below, `collide` (4 runs of each build against itself) was folder 4 of 4 and lazy 2 of 4 SAME on `ids-i7`, and against `ids-base` folder 2 of 3 and lazy 0 of 3 SAME: in every DIFFERENT case the colliding files had swapped numbers.

  `equiv.py` now pairs the files of a group of colliding names (a name and the names numbered from it, such as `IMG_0001.JPG`, `IMG_0001_1.JPG`, `IMG_0001_2.JPG`) by the SHA-256 of their bytes. It renames B's files to A's only if the whole group pairs one for one; otherwise the group is compared by name, as before. Each rename is listed as "differs between runs of one build". A file with other bytes put in a group is still DIFFERENT (checked on a copied run). With it:

  | Builds (A v1, B v2) | `collide`, folder | `collide`, lazy |
  |---|---|---|
  | `ids-i7`, `ids-i7` | 4 of 4 SAME | 4 of 4 SAME |
  | `ids-base`, `ids-i7` | 6 of 6 SAME | 6 of 6 SAME |
  | `ids-base`, `ids-base` | 2 of 2 SAME | 2 of 2 SAME |

  Invariants of `collide`: HOLDS. `cam2-import.sh` did not show it, because its card has no names that collide.
- `cam2-import.sh`: 0 differences, after the fix `ab5238dd` (below):

  | Runs | 0 differences | Monitor warnings a run |
  |---|---|---|
  | `cam-ids-i7` against itself | 6 of 6 | 0 |
  | `ids-base` with only `ab5238dd` added, against `cam-ids-i7`, order alternated | 6 of 6 | 0 |
  | `cam-ids-base` against itself (12 runs before the fix) | 11 of 12 | about 24 |
  | `cam-ids-final` (`38d0a970`, without the fix) against itself | 7 of 12 | about 24 |
  | `cam-ids-base` against `cam-ids-i7`, order alternated | 5 of 6 | 9 to 26 on the baseline's side, 0 on the other; the run that differs has 26 |

The camera check needed a fix outside the import (`ab5238dd`):

- **The race:** the LibraryMonitor's walk of the library at start-up (`LibraryMonitor.file_discovered()`) lists the files that no photo or video has. When the walk ends, `PhotoMonitor.relink_editables_and_developments()` matches each of them with the photos "by file characteristics alone", and gives a JPEG to the first of several photos as its development. A pair's camera JPEG that the import writes while the walk runs is unknown when the walk finds it. So it was given to some photo, and that photo's thumbnails were made again from another source. The log line is `Unknown file …/c00070_Nikon_D600_14bit_lossless.JPG could be matched with 9 photos; giving to …`, about 24 a run in both builds.
- **Why it showed more often:** the baseline's stage after the commit usually wrote the import's thumbnails over the ones made again. Now the workers write them first, so the ones made again stay. A bisect of the camera build puts the change at item 2: `cam-ids-i2` and `cam-ids-i3` each differ in 2 of 6 runs.
- **The fix:** at the match, a file that is blacklisted (an import is writing it), or that a monitor knows by now, is taken off the unknown files, as an adopted file is. It adds a blacklist lookup and the monitors' lookup for each unknown file, once, when the walk ends.
- Crash check with the lazy jobs: passes (item 2).

## Item 4: the bytes of a download in the item only

What changed: `download()` loads the bytes into `request.download_item.contents` and `associated_contents`. The item is set on the request while `download()` runs. `ImportRequest.contents` and `associated_contents` are gone.

Checks:

- grep: 0 for the two fields.
- Bytes read per corpus byte (`rchar/B`), the same as the baseline: `real3k` lazy 1.000 in both builds, `rawjpeg600` lazy 1.085 in both builds.
- The lazy cases: as in item 3.

## Speed

On a laptop with other work running; the load is given with each table. Interleaved with `ids-base`.

P8 (3,000 files of 27 KB into 100,000 photos), measured first, 5 runs each:

| Build | Load | Main thread, ms per file (median, runs) | Files/s (median, runs) |
|---|---|---|---|
| `ids-base` | 7 to 8 | 0.721 (0.821 0.635 0.660 0.721 0.925) | 1,461 (1,334 1,558 1,594 1,461 1,228) |
| `ids-i5` | 7 to 8 | 0.741 (0.741 0.756 0.880 0.664 0.706) | 1,587 (1,587 1,506 1,310 1,689 1,617) |
| `ids-base` | 8 | 0.739 (0.739 0.809 0.669 0.671 0.929) | 1,454 (1,454 1,405 1,623 1,516 1,154) |
| `ids-i7` | 8 | 0.781 (0.820 0.675 0.688 0.790 0.781) | 1,535 (1,409 1,606 1,613 1,461 1,535) |

The main thread's median is 20 µs per file higher on `ids-i5`, and 42 µs on `ids-i7`. Both are inside the spread of the runs of both builds. Files/s is higher in both pairs, by 9% and 6%. An earlier run of `ids-i4` at load 16 gave 0.904 against the baseline's 0.971.

Nothing in these changes adds work per file on the main thread:

- it makes no thumbnail stage;
- `import_create()` takes an id that it is given;
- the monitor fix runs once, when the walk ends.

Then 10 runs each, interleaved, at load 6 to 8:

| Build | Main thread, ms per file (median) | Runs | Files/s (median) |
|---|---|---|---|
| `ids-base` | 0.655 | 0.903 0.661 0.638 0.634 0.664 0.728 0.646 0.676 0.644 0.650 | 1,615 |
| `ids-i7` | 0.699 | 0.645 0.700 0.797 0.668 0.712 0.699 0.866 0.663 0.705 0.684 | 1,634 |

With 10 runs the difference is clear: **the main thread does 44 µs more per file (7%) at P8**, and files/s is not lower. The extra time is not in the per-file callback: it is in the callbacks that add photos to the collections and show them.

| Main-thread probe, µs per file (median of 10) | `ids-base` | `ids-i7` |
|---|---|---|
| `main_process_prepared_file` (3,000 calls) | 133.4 | 134.2 |
| `main_flush_ready_sources` (14 calls) | 261.1 | 278.2 |
| `main_display_imported_timer` (13 calls) | 258.5 | 283.8 |
| `main_thumbnail_writer_completed` | 0.5 | 0 (gone) |

**Profile.** P8 with perf on the main thread (`PERF_TEST=1`, `shotwell-bench:p8dbg`), 2 runs each, interleaved. perf could not name most frames: the return addresses carry arm64 pointer-authentication bits. A scratch script masked them off and named them with `addr2line` from the process's memory maps.

- The main thread is on the CPU as much in one build as in the other. Main-thread samples: `ids-base` 2,082 and 2,188, `ids-i7` 2,049 and 2,176. Inclusive samples of the main loop (`g_main_context_iteration`): 761 and 775, against 774 and 757.
- No function of the import, the collections or the views takes more than a few samples more. The largest differences are GTK's drawing (`gsk_render_node_draw_full`, 30 samples fewer in `ids-i7`) and `event_generate_event` (11 more). At this rate one sample is about 0.7 µs per file, so 44 µs per file would be about 66 samples.
- The wakeups of other threads from the main thread are the same: 227 against 232 samples, nearly all of them GTK's drawing (`gdk_parallel_task_run`).

From the 10 runs:

| Median of 10 | `ids-base` | `ids-i7` |
|---|---|---|
| CPU of the process (user + system), s | 18.25 | 18.31 |
| Wall time of the import, s | 1.86 | 1.84 |
| `main_thread_busy_fraction` | 1.061 | 1.141 |

**What it shows:** the main thread does not do more work, the process uses the same CPU, and the import takes the same time. What is longer is the wall time inside the main thread's callbacks (`main_thread_callbacks_s` is wall time, perf counts time on the CPU). This fits the main thread waiting for a CPU more often: the workers now write the thumbnails during the import, on a machine at load 8. It is not proven, because there is no per-thread CPU counter in the results.

**The owner's decision (2026-12-03): accepted.** The main thread does no more work, and files/s and the import's time are not worse.

The other cases on `ids-i7`, 3 runs each, load 8:

| Case | Build | Time (s) | Files/s | Main thread, ms per file | Runs (files/s) |
|---|---|---|---|---|---|
| `raw600` | `ids-base` | 5.306 | 102.7 | 0.965 | 103 104 82 |
| `raw600` | `ids-i7` | 4.769 | 114.3 | 1.036 | 108 114 117 |
| `rawjpeg600` | `ids-base` | 5.973 | 182.5 | 1.947 | 168 200 183 |
| `rawjpeg600` | `ids-i7` | 4.631 | 235.3 | 1.560 | 198 291 235 |
| `rawjpeg600` lazy | `ids-base` | 5.804 | 187.8 | 1.288 | 108 188 201 |
| `rawjpeg600` lazy | `ids-i7` | 6.084 | 179.2 | 1.366 | 162 179 187 |
| `real3k` | `ids-base` | 6.584 | 455.7 | 0.361 | 518 456 434 |
| `real3k` | `ids-i7` | 5.848 | 513.0 | 0.381 | 505 561 513 |
| `real3k` lazy | `ids-base` | 5.776 | 519.4 | 0.249 | 542 396 519 |
| `real3k` lazy | `ids-i7` | 5.552 | 540.3 | 0.264 | 540 542 509 |

The same cases on `ids-i5`, load 11:

| Case | `ids-base` files/s | `ids-i5` files/s |
|---|---|---|
| `raw600` | 115.5 (116 116 100) | 119.6 (120 121 120) |
| `rawjpeg600` | 250.6 (289 251 231) | 280.8 (281 280 307) |
| `rawjpeg600` lazy | 206.2 (210 206 192) | 216.5 (216 206 232) |
| `real3k` | 586.4 (586 589 545) | 578.4 (578 565 591) |
| `real3k` lazy | 507.5 (507 520 508) | 542.1 (553 542 530) |

Nothing is slower beyond the spread of the runs. Bytes read per corpus byte are the same in both builds: 1.000 for `real3k` and its lazy case, 1.085 for `rawjpeg600` and its lazy case, 1.094 for `raw600`.

## Lines of product code

`git diff ca76ad1f HEAD -- src`, without the benchmark-only files (`BenchmarkImport.vala`, `BenchCounters.vala`): 20 files, **+493 / −329, 164 more lines.**

| Commit | Added | Deleted |
|---|---|---|
| item 1 `efcb815d` | 76 | 12 |
| item 2 `579624dc` | 154 | 193 |
| item 3 `432c3f62` | 90 | 53 |
| item 4 `3e558eab` | 19 | 21 |
| fix `3ea5401a` (thumbnails in the journal) | 92 | 15 |
| fix `38d0a970` (names journaled before the claim) | 50 | 30 |
| `cb612dd3` (no claims in the record) | 14 | 32 |
| fix `ab5238dd` (the monitor's match) | 25 | 0 |

The items alone are 46 lines more. Item 2 removed a stage and a thread pool, so it has fewer lines. The two crash fixes add 97 lines and the monitor fix 25: they close windows that the stage after the commit used to hide. Tests: +102 / −14.

What is simpler, beyond the line count:

- Everything an import writes is written in one place, the worker's `write()`.
- The main thread decides and makes rows. It no longer runs a second pool, and no failure can come after a row exists.
- Cancel no longer depends on timing.

## Not done or not checked

1. **The main thread at P8 is 44 µs per file higher (7%) in wall time**, in `flush_ready_sources()` and `display_imported_timer()`. Its time on the CPU is the same, by the profile (see "Speed"). The owner accepted it (2026-12-03). That it waits for a CPU is not proven: there is no per-thread CPU counter.
2. **The numbering of camera files whose names collide** follows the order the workers finish, not the order of the files (item 3). The owner accepted it (2026-12-03). Which photo of a camera gets the plain name can differ between two imports of the same card.
3. **The monitor fix (`ab5238dd`) is outside the import** and applies to upstream too. It is a candidate for a change of its own, like #72. It was checked only with `cam2-import.sh`, the matrix and the crash check. It was not checked with auto-import on (the #72 repro), or with files moved while Shotwell was closed, which is the case the matching is for.
4. **One kill failure on `ids-i4c` was not captured** (1 problem in the first 3 runs). It came before `crash-check.sh` listed the files, and it was most likely the same empty claimed file. It has not appeared again: 0 of 30 on `ids-i5`, 0 of 13 in its other cases, and 0 of 14 on `ids-i7`.
5. **The non-JPEG thumbnails** (a format other than JPEG for `write_pixbufs_for()`) still go through GIO's `replace()`. A kill during that write can leave a temporary file in the thumbnail folder. In these runs, every thumbnail is a JPEG.
6. **The other in-process writers of the library** that claim a name without telling the journal (a RAW development's claim in `RawSupport` and the v1 `prepare()` paths) can still, in theory, take a name between the import's check that it is free and the claim. In that case the import's journal names a file that is not its own. The development's names follow a different pattern from the files the import copies, so I don't expect them to collide.
