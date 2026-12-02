# Library sync: the monitor on the architecture of the v2 import

Status: **partly built** (2026-12-02; see `library-sync-report.md` for what was built, what was measured and what was left; each section below says "Built" or "Not built" where it matters). It was a proposal when it was written. Every claim says where it comes from: **read** (from the code, with the file), **measured** (with the document that has the numbers), or **guess**. The import it builds on is `import-pipeline-design.md` (the properties P1 to P18), `import-pipeline-v2-plan.md` (what exists) and `import-v2-report.md` (where it stands). The goal prompt that builds this is `library-sync-goal.md`.

## 1. What this is, and what it is not

The library monitor keeps the library in step with the folder on disk. The v2 import (`joe/import-v2`) is the way new files get into the library, and the monitor's auto-import already uses it (**read**: `LibraryMonitor.on_flush_import_queue()` builds a `BatchImport`). So the question is not "move the monitor onto the import". It is: what else does the monitor do with files, which of that is the same work the import does, and what would it cost to do that work once.

This is **not** a rewrite of the monitor and **not** a second pipeline. The monitor's job is to *decide* what happened to each file; only some of the outcomes need work on the bytes. The proposal is to split the monitor into a part that decides (which stays, gets tests, and gets faster) and a part that does work on bytes (which uses the import's pieces).

## 2. What the monitor does today (read)

Files: `LibraryMonitor.vala` (1,033 lines), `MediaMonitor.vala` (672), `PhotoMonitor.vala`, `VideoMonitor.vala`, `DirectoryMonitor.vala` (1,505; the file system walk and the change events).

**At start-up (the scan)**
1. `DirectoryMonitor` walks the library folder; each file arrives at `file_discovered()`. Each `MediaMonitor` (photos, videos) says whether the file is **represented** (a known photo's master, editable or RAW development), **ignored**, or **unknown**. Unknown files of a supported type, and not in the tombstones, go to `unknown_files`.
2. `async_discovery_completed()`: for each unknown file, ask the media monitors for **move candidates** (known photos with the same size and modification time; `MoveIndex`, `FileStampIndex`, `fetch_by_matching_backing`). If there are candidates, a `FindMoveJob` hashes the file (`LegacyHashes.hash_file`) and compares with the candidates' hashes. A match is a **moved** file: the photo's master is updated to the new path. Files that match nothing stay unknown.
3. `discovery_stage_completed()`: every known photo and every offline photo gets a `verify_monitorable` (stat the master and the auxiliary files; online/offline state; `update_backing_file_info`, which marks a photo to be **reimported** if its size or modification time differ from the row). The remaining unknown files are queued for **auto-import** (`BatchImport`), and the tombstones are scanned for files that came back.

**While running**: `DirectoryMonitor` events (created, deleted, altered) go to the same media monitors; the blacklist (`blacklist_file`) keeps the application's own writes (the import's copies, the metadata writer) from being seen as outside changes.

**Reimport of a changed file** (`PhotoMonitor`: `ReimportMasterJob`, `ReimportEditableJob`, `ReimportRawDevelopmentJob`, at most 20 per cycle): a worker runs `Photo.prepare_for_reimport_master()`, which calls `query_backing_photo_row(file, GET_ALL, out detected)`. That is the **old per-file sniffer path**: `PhotoFileInterrogator` opens the file, reads the metadata and the hashes (more than one read), and the result is compared with the row to build a list of what changed (`metadata:md5`, `image:orientation`, `metadata:exposure-time`, `metadata:gps`, ...). `finish_reimport_master()` then writes the row on the main thread.

## 3. What is the same work as the import, and what is not

| Job of the monitor | Same work as the import? | Today | Proposal |
|---|---|---|---|
| Walk the folder, classify files as known / unknown | No (decision, not bytes) | `DirectoryMonitor` + media monitors | Keep; give it a test harness (section 7) |
| Match an unknown file to a known photo (a move) | **Partly**: it needs the hash of the file and a lookup by hash | size + mtime candidates, then `FindMoveJob` reads the whole file and compares | A shared known-file index (section 4) answers "is this content known, and where" with one read |
| Decide a file is new | No | the remainder of `unknown_files` | Keep |
| Import a new file | **Yes** | `BatchImport` (the v2 pipeline) | Already shared |
| Online / offline | No (stat) | `verify_monitorable` | Keep |
| Reimport a changed master / editable / development | **Yes**: read bytes, hash, parse metadata, thumbnails | `Photo.prepare_for_reimport_*` through the sniffers on the file (several reads, `PhotoFileInterrogator`) | `PhotoAnalyzer.analyze()` on the bytes; the monitor applies the result to the existing row (section 5) |
| Tombstone scan | Hashes files | `Tombstone.launch_scan` | Uses the same hash path; no change in what it does |
| The blacklist | No | static set, set by the import and the metadata writer | Keep |

So **three** jobs use the same bytes work as the import: moves (hash), reimport (analysis), and the tombstone scan (hash). The decision logic does not, and should stay where it is.

## 4. Proposal 1: one index of what the library knows

**Not built.** Step 0 of the goal found that `MoveIndex` and `FileStampIndex` answer a different question from `ImportIndex` (candidates by size and modification time, against a set of files by content hash), so sharing one class would have added a mode to each and removed nothing; the scan is cheap as it is (0.9 CPU s at 10,000 photos with 3,000 files that the library does not have, 7.0 s at 100,000, the same in both builds). The text below is the proposal as it was.

`ImportIndex` (v2; **read**: `src/import/ImportIndex.vala`) is a worker-side filter: it holds the hashes of the library and of the batch so that a worker can leave a duplicate alone before it analyzes or copies it. The monitor needs the same question in two places: "is this unknown file a known photo that moved" and "is this file a duplicate of a known photo". Today each answers it by its own means (the monitor by size and mtime candidates and a re-hash; the import by the index).

Proposal: one `KnownFiles` (the existing `ImportIndex`, extended, not a second class) with:
- lookup by **content hash** (what the import uses now);
- lookup by **size and modification time** (what the monitor's `MoveIndex` and `FileStampIndex` do now; the index of P15: "a known file is not read again");
- the same instance for the import and the monitor, filled from the database once and updated by the commit.

What it replaces (**guess**, to be counted by the goal's first step): `MoveIndex`, `FileStampIndex` and parts of `PhotoMonitor`'s candidate code, and `LegacyHashes` once nothing else uses it.

What it gains (**measured** for the old shape: the quadratic unknown-file matching is what fork PR #49 fixed; `shotwell-library-monitor-discovery` notes): a scan of a library with many files that moved or are new costs one read per unknown file and no comparison of every unknown file with every candidate.

**Risk**: the monitor's match is deliberately conservative (size and mtime first, then the hash) because a wrong move loses the user's edits. The shared index must give the same answers; the test is section 7.

## 5. Proposal 2: reimport runs the analyzer

**Built** (commits `5cd64caf`, `5d61613d`, `2c8867db` of `joe/library-sync`): the master, the editable and the RAW developments, and `file_exif_updated()`, take the facts of a changed file from `PhotoAnalyzer.identify_for_reimport()`; the thumbnails of a reimport are not made by the analyzer (a second read, see the report). The text below is the proposal as it was.

`PhotoAnalyzer.analyze(facts, ...)` (v2) takes the bytes of a file and gives a `PhotoAnalysis`: the backing row (format, size, mtime, orientation, dimensions), the hashes, the metadata, the keywords and the thumbnails, from one read. `Photo.prepare_for_reimport_master()` computes the same facts by the sniffers on the file and then diffs them against the row.

Proposal: `prepare_for_reimport_master()` becomes: read the file with `BufferedFileReader`, call `PhotoAnalyzer.analyze()`, and diff the `PhotoAnalysis` against the row (the diff and the `Alteration` list stay as they are; **read**: `Photo.vala` 1328 to 1420). The worker does the read and the analysis, the main thread does `finish_reimport_master()` as now. The editable (the user's edited export) and the RAW developments use the same call with a different `kind`.

What it deletes (**guess**): `query_backing_photo_row()` and the sniffer-on-file options for GET_ALL, if `DirectPhoto` (the viewer that opens a file that is not in the library) is the only other caller (to be checked; **read** shows `Photo.vala` 709, 1217, 1245 and 2215 use `PhotoFileInterrogator`).

**Risk**: a reimport must give the same alterations as today for the same change; it is a diff of facts, so the facts must be equal. The import's equivalence matrix already proves the analyzer's facts equal the old ones for every format, within the thumbnail tolerance; the reimport case adds "the same file, changed in one way" and checks the list of alterations.

## 6. What stays as it is

- `DirectoryMonitor` (the walk and the events), the media monitors' decision logic, online/offline, tombstones' rules, the blacklist and the roll rules of the auto-import.
- Videos: they have no `PhotoAnalyzer`; the video monitor keeps `VideoReader` (the import keeps it too, `import-v2-report.md` item 1).
- The metadata writer: it writes files and tells the monitor with the blacklist; it only reads the file to re-sync (**read**: `MetadataWriter.vala` 663). Out of scope unless step 2 shows it uses the same sniffer call.
- `DirectPhoto` (not in the library): out of scope; it may be the last user of the sniffers on files, and that is a result to report, not a task.

## 7. Properties and tests

The monitor has no tests (**read**: no monitor test in `test/`; **guess**: the behaviour is only checked by hand). That is the real risk of this work, so the tests come first.

- **S1. Same decisions.** For a library and a scripted set of changes on disk, the monitor gives the same database afterwards (rows, online/offline, events, tags, tombstones, the files) as the monitor before this work. Tool: a scenario harness in the style of `equiv-matrix.sh` (`docs/import-measurements/scenario.sh` is a start): build a library by an import, apply a script of changes (move a file, rename it, touch it, change its bytes, change its metadata only, delete it, add a new one, add a duplicate, add a file whose name is in the tombstones, replace a file with another of the same size and mtime), start the application with the monitor on, wait for the scan, dump the rows. Run on `v2base`-style baseline and on the new build; compare with `equiv.py`.
- **S2. Moves.** A moved or renamed file is found, and keeps its photo (tags, edits, event); a file with the same size and mtime but other content is not mistaken for it. A copy (not a move) of a known file is a duplicate, not a move.
- **S3. Reimport equals.** For a set of single changes (orientation, exposure time, GPS, title, rating, comment, keywords, the pixels), the list of alterations is the same as before. The pixels of the thumbnails are within the tolerance of the import (8, not widened).
- **S4. One read.** A file that is moved or reimported is read once (`rchar`, as in the import's matrix), not two or three times.
- **S5. The cost of a scan does not grow with the library** (P8 for the scan): scan time for libraries of 0, 10,000 and 100,000 photos with 3,000 unknown files; today's number is the baseline. **Not measured yet.**
- **S6. Cancel and close.** Closing the application during a scan leaves no partial rows and no leaked files (`invariants.py`).
- **S7. The main thread**: the scan's main-thread work per file does not grow (a cost of the same kind as P8's open item, and the reason to look at the scan on a 100,000 photo library before changing it).

## 8. How to get there

Each step is a commit that builds, passes the tests and S1 to S4, and says what it removed and what it added.

0. **Count and test.** Count the lines and the callers of everything this design proposes to remove (`MoveIndex`, `FileStampIndex`, `LegacyHashes`, `query_backing_photo_row`, the sniffer options). Build the scenario harness (S1) on the current code and record the results. No behaviour change. **This step decides whether the rest is worth doing**: if the removable code is small, say so and stop.
1. **S5 baseline.** Measure the scan against library size (monitor on, 3,000 unknown files). The result tells whether proposal 1 is for speed or only for code.
2. **Proposal 2 first** (reimport by the analyzer): it is the one that deletes the sniffers on files and has the smaller blast radius (a reimport is rare and per photo). S3 and S4.
3. **Proposal 1** (one known-file index): S1, S2, S5.
4. **Hash in one place**: the tombstone scan and whatever is left of `LegacyHashes` go through `BufferedFileReader` / `FileFacts`.
5. **Report.** Counts, numbers, what is not done; this design brought up to date.

## 9. Risks and open questions

- **Behaviour no one wrote down.** The monitor has a history of fixes (the comment at the top of `LibraryMonitor.vala` about zero modification times; the blacklist's warning). Each is a case for S1. Read the git log of the file for "fix" before step 0 ends.
- **A reimport throws away edits** if it decides wrongly (the comment at the top of the file). Any change that makes a reimport happen more often than today is a bug.
- **Thumbnails in a reimport.** The analysis makes thumbnails; today a reimport regenerates them later on the main thread (**guess**; `finish_reimport_master`). Whether the analyzer's thumbnails are used or dropped is a decision for step 2 and must be measured on the main thread.
- **The camera** is untested on hardware in the import work, so it stays so here.
- **NFS and the fallback copy** (`LibraryFiles.fallback_copy`): the known bug about setting the modification time before closing the file matters for any "same size and mtime" rule. Not changed; named so a test does not pass by accident.
- **For the owner**: (1) is it fine to change what a reimport reads (same facts, one read) given that user files are not written? (2) does the owner want the sniffers on files kept for `DirectPhoto`, or is deleting them the goal if the monitor stops using them?

## 10. What this is worth (step 0 count, 2026-12-02: deletions are small; the owner chose less duplication over fewer lines)

Not speed for the common case: a scan of a library with no changes is a stat per file and does not read bytes. The gain is (a) the **second file-reading code path of the application goes**, and the facts of a file have one definition; (b) a scan with many new or moved files reads each once; (c) the monitor gets the tests it has never had, which is worth doing even if steps 2 and 3 are not. If step 0 shows the removable code is under about 300 lines, the right outcome may be (c) alone, with proposal 2 done because it is the smallest.
