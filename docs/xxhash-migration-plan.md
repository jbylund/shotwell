# Hashing at import: parallel, and XXH3 instead of MD5

Status: design agreed 2026-11-29 and implemented the same day on the fork (branches joe/xxh3/00a to 03, tip joe/composite-xxh3); results in section 9. Priority: behind the other import work. Decision: an additive schema bump, XXH3 for everything new, MD5 only as a lazy fallback for rows that have no XXH3 yet, and a background backfill. A fully converted library never computes an MD5 (sections 4b and 6). Built on the fork composite (`joe/composite`), kept as separate commits so it can be rebased onto upstream master. The measurements are from local, uncommitted builds of the camera import (see `docs/camera-import-pipeline-plan.md`, section 12), run in a headless container on an arm64 Mac (18 CPUs).

## 1. The two axes

How the hash is computed has two independent choices:

| | MD5 (today) | XXH3 |
|---|---|---|
| **serial** (today: one feeder thread hashes every file) | today | skips the parallel step |
| **parallel** (many threads hash at the same time) | step 1 | end state |

Both axes are about the same code (`PrepareFilesJob` in `BatchImport.vala`), but they cost very different amounts to change. Going parallel is a code change in one place. Going to XXH3 changes the database, the duplicate lookups, the tombstones and the camera page, and needs a migration. The path matters more than the end state, so this document compares the corners, then the two paths.

## 2. What it is worth (measured)

**Speed of the hash itself** (`hashbench.c`, the same 64 KB streaming reads as `md5_file`, 6,000 real JPEGs, 3.14 GB, page cache, one thread):

| | Time | Throughput |
|---|---|---|
| read only | 0.25 s | 12,400 MB/s |
| MD5 (GLib `GChecksum`, as `md5_file`) | 4.76 s | 661 MB/s |
| XXH3 64-bit | 0.31 s | 9,990 MB/s |
| XXH3 128-bit | 0.31 s | 10,060 MB/s |
| XXH64 | 0.37 s | 8,400 MB/s |

XXH3 costs about 0.06 s over the read: about 15 times faster than MD5 end to end.

**Import time with each corner** (camera import, 99 real RAW+JPEG shots, 2.7 GB; camera stack + folder-import stack 04 to 08; medians of 3, ranges in brackets; "free hash" means `md5_file` reads the file but does not hash it, as a stand-in for XXH3):

| | MD5 | free hash (about XXH3) |
|---|---|---|
| serial | **5.03 s** (4.9 to 5.1) | **1.63 s** (1.5 to 1.6) |
| parallel (MD5 computed in the import workers) | **1.77 s** (1.8 to 1.9), emulated | about 1.6 s, not run separately |

- Serial to parallel and MD5 to XXH3 each get the RAW import to about 1.6 to 1.8 s **on this 18-CPU machine**, because there are idle cores for the parallel version to use.

**The same card restricted to 4 CPUs** (`docker run --cpuset-cpus=0-3`; Shotwell then sees 4 CPUs and starts 3 workers; medians of 3), and the whole-container CPU time for each run:

| | Import wall | Container CPU for the run |
|---|---|---|
| serial MD5 (today) | 5.26 s (5.0 to 5.3) | 16.1 s |
| parallel MD5 (emulated) | **5.65 s** (5.4 to 6.0) | 16.0 s |
| serial free hash (about XXH3) | **4.26 s** (4.1 to 4.6), -19% | **12.1 s**, -25% |

On 18 CPUs the same comparison is: serial MD5 5.02 s and 17.7 s of CPU; serial free hash 1.63 s and 14.8 s (-17% CPU).

- **Parallel MD5 does nothing when the cores are busy.** With 4 CPUs the import is limited by total CPU: spreading the hash over three workers leaves the same 4 s of MD5 to compute (CPU 16.0 s against 16.1 s) and wall time is no better (5.65 s against 5.26 s).
- **XXH3 removes the CPU**: -25% CPU and -19% wall on 4 CPUs, and -68% wall on 18 CPUs (serial MD5 5.03 s to serial free hash 1.63 s). It also leaves the machine more usable while the import runs: 4 s less CPU taken from the user's other work.
- So the two axes are not equal. XXH3 is a win on every machine; parallelism is a win only where cores are idle.
- The emulation of parallel MD5: the feeder returns a hash of the path (unique, so duplicates still work), and each worker computes the real MD5 and throws it away. It is not the real change; see section 5.

**6,000 unique real JPEGs (3 GB)**: import 14.84 s with serial MD5, 14.97 s with a free hash, 14.83 s with parallel MD5. No change in any corner: the 6,000 import workers (about 190 s of CPU, 31 ms per photo) set the pace, not the feeder. The feeder's own time does drop (prepare step 6.7 s to 1.4 s). Its CPU drops by only 2% (189.4 s to 186.3 s), because the hash is a small part of 190 s of work. The hash only matters where the feeder is the limit, which today is the RAW import. For JPEGs it starts to matter once the per-photo worker cost goes down.

**Caveats.** One small card for the RAW result (99 shots, 3 runs), the test machine is much faster than a typical laptop, the first rounds of some runs had a load of 10 to 19, and these are page-cache reads. On a real card the read time dominates (3 GB at 90 MB/s is 33 s): the hash only changes CPU use and responsiveness there, not the wait.

## 3. Where hashes are used

Counts of `md5` per file on master (`git grep -c -i md5`): `db/PhotoTable.vala` 69, `Photo.vala` 59, `BatchImport.vala` 35, `db/VideoTable.vala` 18, `camera/ImportPage.vala` 16, `Tombstone.vala` 11, `photos/GlycinSupport.vala` 9, `MediaDataRepresentation.vala` 8, `LibraryMonitor.vala` 8, `db/TombstoneTable.vala` 8, `photos/PhotoMetadata.vala` 7, others 1 to 6 (22 files in all).

**Stored hashes** (`DatabaseTable.SCHEMA_VERSION` is 24):

| Table | Columns | Index |
|---|---|---|
| `PhotoTable` | `md5`, `thumbnail_md5`, `exif_md5` (nothing computes `exif_md5`; it has been ignored since schema version 6, see the comment at `Photo.vala:1208`) | `PhotoTableMD5FormatV2 (md5, file_format)`, `PhotoTableThumbnailMD5Format (thumbnail_md5, file_format)` |
| `VideoTable` | `md5` | |
| `TombstoneTable` | `md5` (with `filepath`, `filesize`) | |

**Where they are computed**
- `md5_file()` (`util/misc.vala`: 64 KB reads into a `GChecksum`): the import feeder (`BatchImport.vala`, `prepare_file`), `RawSupport` (when the caller did not supply one), `LibraryMonitor` (change detection, two places), `LibraryFiles.duplicate()` (error path only: it compares source and destination).
- The thumbnail hash: `PhotoMetadata.thumbnail_hash()`, an MD5 of the bytes of the EXIF thumbnail. The camera page computes the same kind of hash over the preview bytes it gets from gPhoto (`GPhoto.load_preview`, `Checksum.compute_for_bytes`) and compares it with the library (`ImportPreview.is_already_imported`, through `LibraryPhoto.has_nontrash_duplicate(null, preview_md5, ...)`). **The two sides must always use the same algorithm**, so the thumbnail hash has to change in one step on both.
- `GlycinSupport` (a checksum updated while sniffing).

**Where they are compared**
- `PhotoTable.get_duplicate_stmt`: `filename=? OR ((md5=? OR (md5 IS NULL AND thumbnail_md5=?)) AND file_format=?)`. The `md5 IS NULL` fallback already exists, so a row without a full hash is matched by its thumbnail hash.
- `VideoTable.get_duplicate_stmt` (file name or md5).
- `process_prepared_files` in `BatchImport.vala` (main thread): `Video.is_duplicate`, `get_in_current_import` (duplicates within the batch), `Photo.is_duplicate`, `get_trashed_by_md5`, `get_offline_by_md5`. **All of these need the hash before a prepared file reaches the main thread.**
- `Tombstone.matches(file, filesize, md5)`: a deleted file that comes back is recognised by size and MD5. A tombstone's file is usually gone, so its hash cannot be recomputed.
- `LibraryMonitor`: compares `get_master_md5()` of a library photo with the hash of the file on disk.

## 4. The four corners, and two paths

| | Code | Database | Risk | Wall-clock gain on 18 CPUs (RAW; measured or emulated; see 4b for 4 CPUs) |
|---|---|---|---|---|
| serial, MD5 (today) | none | none | none | baseline (5.03 s) |
| **parallel, MD5** | one place in `BatchImport.vala`, about 40 to 60 lines (my estimate; section 5) | none | low: can ship and revert; no data migration | 1.77 s |
| serial, XXH3 | about 22 files; new dependency | schema 25, backfill | high | 1.63 s |
| **parallel, XXH3** | both | both | highest | about 1.6 s |

The four corners are compared with the 4-CPU measurements in the next section. The first version of this plan recommended parallel MD5 first (path A) because of the 18-CPU numbers; section 4b replaces that recommendation.

## 4b. Which path

Measured on 4 CPUs, parallel MD5 gains nothing and XXH3 gains 19% of the wall time and 25% of the CPU, so **XXH3 first; parallel hashing only if the feeder is still the limit afterwards** (section 8).

The corners, as measured:

| | 18 CPUs wall | 4 CPUs wall | CPU saved | Change needed |
|---|---|---|---|---|
| serial, MD5 (today) | 5.03 s | 5.26 s | none | none |
| parallel, MD5 | 1.77 s | 5.65 s | none | one stage in `BatchImport.vala` |
| serial, XXH3 | about 1.65 s | about 4.3 s | 17 to 25% | the migration (section 6) |
| parallel, XXH3 | about 1.6 s | about 4.3 s | 17 to 25% | both |

**The requirement that shapes the design:** keeping MD5 code in the tree is acceptable, but a **fully converted library must get the whole benefit and pay nothing for MD5**. So MD5 is a lazy fallback that is only computed when a row without an XXH3 could match, never a mode that is on by default, and there is no cutover event, no mode flag and no purge. The schema change is an ordinary additive bump, so the shape is also one that could go upstream.

## 5. If parallel MD5 is built: what is not simple about it

`PrepareFilesJob.execute` is a single thread (`feeder_workers = new Workers(1, false)`). For each file it does `create_file` (for the camera: `GPhoto.save_image`, which must stay serial because gPhoto is not thread-safe per camera), then `prepare_file`, which reads the whole file for `md5_file` and also takes the thumbnail hash from the EXIF data. It collects the results in clusters and calls `notify()` to hand them to the main thread, where `process_prepared_files` does the duplicate checks that need the hash (section 3).

What I tried is emulation only: it moved the MD5 into the import workers, after the duplicate check. That is wrong for a real change: the duplicate check would see no hash. The real change has to hash before the cluster reaches the main thread. Two shapes:

1. **A hash stage inside the feeder**: split `prepare_file` into the part that needs the file in order (copy, sniff) and the hash; hash the files of a cluster in parallel (a `ThreadPool` or `Workers` plus a semaphore) before `notify()`. Simple to read, but the feeder waits for the hashes of each cluster before it copies the next file, so the serial copy and the parallel hash do not overlap. For the camera, the copy (about 1 to 2 s for 3 GB) is a small part of the total, so this may be good enough. Not measured.
2. **A hash pool between the feeder and the main thread**: the feeder hands each copied file to a pool as soon as the copy is done, and the cluster goes to the main thread when its hashes are ready. Overlaps copy and hash. More state (a queue and a per-cluster counter), more code.

In both, files imported from a card with `copy_to_library` read the source file in the feeder: hashing them in parallel from the source could slow a slow card by making its reads non-sequential. The camera import hashes the library copy after the copy (page cache), so it is safe. That difference is why I would limit the first change to files that are already on a fast disk.

Another question for step 1: **order and failure reporting.** `report_failure`, `abort_check` and the counters (`prepared_files`, progress) are all updated in the feeder today. Hashing in parallel means collecting errors from the pool and keeping the counters consistent.

## 6. The design, in steps that can be shipped separately

Each step works on its own and loses no data. An older Shotwell cannot open a database with a newer schema (`Db.VerifyResult.FUTURE_VERSION`), so the schema bump is one-way for the library; check Shotwell's usual backup before the upgrade.

**The rules**
1. New rows get `xxh3` and `thumbnail_xxh3` only. `md5` and `thumbnail_md5` stay NULL.
2. A lookup matches on `xxh3` first. If that finds nothing, the incoming file's MD5 is computed lazily, and only if a **legacy row** could match: a row with `xxh3 IS NULL` and the same `filesize` (a partial index on `filesize WHERE xxh3 IS NULL`, empty once everything is converted). Then the row is matched on `md5`, as today.
3. The background backfill gives legacy rows their `xxh3`. When it has finished, rule 2 never fires.
4. The feeder cannot query the database per file. Keep a cached count of legacy rows, updated by the backfill and by the schema upgrade, and skip the lookup when it is zero. This keeps the path of a converted library free of extra database work.

**Step 0: a hash abstraction, no behaviour change.** One function that returns the hash of a file or of bytes (`ContentHash`: algorithm and hex string), used by every compute site in section 3. It still computes MD5. Decide the dependency: the single `xxhash.h` header vendored with `XXH_INLINE_ALL` (BSD-2-Clause is compatible with LGPL-2.1+; chosen, because the Flatpak runtime's libxxhash is unchecked), with a small Vala binding. Use XXH3 128-bit, written as 32 hex characters, so columns and indexes keep their shape.

**Step 1: schema 25.** `DatabaseTable.add_column()` adds nullable `xxh3` to `PhotoTable`, `VideoTable` and `TombstoneTable`, and `thumbnail_xxh3` to `PhotoTable`, with indexes like the MD5 ones, plus the partial `filesize` index. Nothing reads or writes them yet. Checkpoint: upgrade a v24 library; the columns exist and nothing else changed.

**Step 2: new rows and lookups.** The feeder, `BatchImport`, `Photo`/`Video` duplicate queries, `Tombstone.matches`, `LibraryMonitor`, and the camera page's preview check use rules 1 and 2. The camera page compares the preview hash with `thumbnail_xxh3`, and falls back to `thumbnail_md5` for rows that have none (the preview is a few hundred KB, so that MD5 costs nothing). Both sides of the thumbnail hash change in this one step.

**Step 3: the backfill.** A background job at idle priority, resumable (the `xxh3 IS NULL` rows are the work list), pausing during an import. For each row it reads the file once and computes XXH3 (and the MD5, to compare with the stored one: a mismatch means the file changed since import, so the row is left for the monitor, not trusted). `thumbnail_xxh3` needs the EXIF thumbnail, which means an exiv2 parse per photo: the heavier part. A library with 100,000 photos at 5 MB is 500 GB to read; at 600 MB/s that is about 14 minutes of hashing (a guess; a NAS is slower), spread over as many sessions as it takes. Tombstones whose file still exists are hashed too; the others keep only their MD5 and are never purged (rule 2 covers them: an MD5 is computed only when an incoming file has the same size as one).

**Step 4 (optional, much later): drop the old columns and indexes.** Only if no legacy row or tombstone is left that matters.

## 7. Risks and open questions

- **One-way schema change.** The library opens in an older Shotwell only until step 1; decide what the user sees then (the message for `FUTURE_VERSION` already exists).
- **Collisions.** XXH3-128 is not a cryptographic hash. For duplicate detection by accident the chance is negligible, but anyone who can choose file contents can make colliding files (MD5 has the same weakness in practice). Lookups that also compare `filesize` (as tombstones do) cost nothing and narrow it.
- **The camera page.** The preview hash from gPhoto must equal `thumbnail_xxh3` of the same photo imported earlier. Test it by importing from a camera photos that were imported before the migration (the backfill has reached them, or the MD5 fallback is used).
- **Offline or never-reachable files** keep rule 2 alive for their size only, which costs one MD5 in the rare case of a same-size incoming file.
- **Legacy-row count (rule 4).** It must stay correct when rows are added, removed or converted; a wrong zero would skip a needed fallback. Make it derived from a query at startup and updated only by the code that changes `xxh3`.
- **JPEG imports** will not get faster from any of this until the per-photo worker cost drops (190 s of CPU for 6,000 photos); the hash is not their limit.
- **Review size.** About 22 files in all; step 2 is the large one and may need to be split by call site.

## 8. What I would measure or build first

1. Step 0, plus the real XXH3 in the feeder (not a stand-in), to confirm 1.63 s on 18 CPUs and 4.26 s on 4 CPUs.
2. Measure the 4-CPU case for the JPEG card too (not run: the import takes about a minute at 3 workers).
3. Step 1, then step 2 with a test that uses a library with legacy rows, a converted library, a tombstone, an offline photo, and a camera re-import of photos imported before the migration.
4. The backfill (step 3).
5. Parallel hashing only if the XXH3 numbers still show the feeder as the limit on a many-core machine.

   **2026-11-30:** they do, for RAW. The feeder job runs for 92 to 93% of the wall time of an import of 400 RAW files (about 45 files/s), although XXH3 is only 6% of its CPU: the cost is the single thread reading 20 MB per file. See `import-performance-plan.md` section 13.2. Hash and read in parallel with a byte budget, as in section 5 shape 1 or the reader of that plan's C2 and C4.

Files: the hash benchmark is `docs/camera-repro/hashbench.c`; the experiments were local builds in `bench/e2e-perf`.

## 9. What was built and measured (2026-11-29)

Branches on the fork, each on top of the previous one, all on top of `joe/composite`: `00a-content-hash` (every hash through `ContentHash.vala`), `00b-xxh3-binding` (vendored `xxhash.h` 0.8.3, binding, `HashAlgorithm`), `01-schema` (schema 25, nullable `xxh3` and `thumbnail_xxh3`, partial indexes of the rows that have none), `02-lookups` (rules 1 to 4: `ContentHashes`, `LegacyHashes`, new rows XXH3 only, duplicate queries, monitors, tombstones, camera page), `03-backfill` (`HashBackfill`, `--convert-hashes`).

**Tests.** 8 of 8 unit tests (`content-hash` has XXH3 vectors made with xxhsum). `docs/composite/itest.sh OLD NEW` runs real headless imports: an old build (schema 24) makes a library, the new build opens it, and the scenarios check the upgrade, legacy rows found by MD5, new rows XXH3-only with no MD5, duplicates of converted rows, a library only the new build made (no legacy size, so no MD5 is made), the backfill (its XXH3 and thumbnail XXH3 equal what an import makes of the same files) and a second run that has nothing to do. All pass.

**Measured, camera-sized import** (99 shots, 135 files, 2.4 GB, unthrottled, 18 CPUs, arm64 container, 3 runs each): import 4.64 s with the MD5 feeder, 2.02 s with XXH3 (-56%); the feeder job 4.10 s to 0.33 s.

**Tested later the same day** (`docs/composite/scenarios-extra.sh`, `scenarios-monitor.sh`, `scenarios-big.sh`, run with `ITEST_SCENARIOS=... itest.sh OLD NEW`), all passing:
- Videos (synthetic .mp4 files, since the corpus has none): legacy videos found by MD5, new ones XXH3-only, a copy of a legacy video rejected, backfill gives the same XXH3 as a new import.
- Backfill with a tombstone whose file exists (converted), a missing file and a changed file (left alone, run still ends, the next run converts the file that came back), a photo in the trash can (converted), an offline photo (left).
- Backfill killed with SIGKILL after the first chunk (7 of 99 rows): database intact, no row has a thumbnail XXH3 without an XXH3, the next run finishes, result equals a fresh import.
- Library monitor, real app with auto-import on, files moved / tombstoned / added / copied while it was closed: on a legacy library and on a new one the final photos and tombstones equal what the old build makes of the same steps.
- 60,000 photos (1.7 GB): upgrade is instant, backfill 14 s for 60,000 rows, XXH3 and thumbnail XXH3 identical to a fresh new-build import, re-import of the library 17 s with no MD5.

Things the tests showed about the app, not about this change: batch import never looks at tombstones (only the monitor does, and it drops a tombstone whose file is gone at startup); a library with no photos shows the welcome dialog and waits for the user; an offline photo is relinked by a later import of its source file and keeps its (empty) XXH3 until the backfill reaches it.

**Still not tested.** The camera page (no camera; the change was reviewed by reading: the preview gets an XXH3, plus an MD5 only while some photo has none), a library on a NAS, and CPU at 4 CPUs was not remeasured. A video with real content (the synthetic files are not decodable) was not used.
