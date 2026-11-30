# LibraryMonitor discovery: quadratic when many files share a size

Status 2026-11-27 (evening): fixed in fork PR #49 (draft, branch `joe/gitlab/discovery-snapshot`, commit 54456645, worktree `.claude/worktrees/discovery-snapshot`); not opened upstream yet. See "Fix and measurements" at the end. The text below is the original analysis.

Status 2026-11-27 (earlier): observed once, by accident, while profiling the page switch (see `docs/sort-profile/`). Not reported upstream, not reproduced outside the bench library. Written down so we can come back to it.

## What was seen

Starting Shotwell on a 60,000-photo library kept the main thread at about 100% CPU for 9.7 minutes (587 s of samples for thread 25, `docs/sort-profile/results/perf1.perf.data`). In the samples from 2700 s to 3100 s, 399,519 main-thread samples:

| Frame (inclusive) | Share |
|---|---|
| `PhotoMonitor.candidates_for_unknown_file` | 99.5% |
| `LibraryPhoto.global.fetch_by_matching_backing` | 97.4% |
| `compare_backing` | 80.1% |
| `BackingPhotoRow.matches_file_info` | 40.7% |
| `g_file_info_get_modification_date_time` | 20.9% |

The page-switch numbers in the sort profile come from a later window where this had finished (3191 s to 3194 s).

## Mechanism (read from the code, not yet confirmed by a counter)

`LibraryMonitor` discovery walks the library directory. For each file the DB does not know by path, it calls `candidates_for_unknown_file()` ([src/PhotoMonitor.vala:308](../src/PhotoMonitor.vala#L308)) to see whether the file is a moved or renamed copy of a known photo. That calls `fetch_by_matching_backing()` ([src/Photo.vala:5168](../src/Photo.vala#L5168)), which does two things:

1. loops over `filesize_to_photo.get(info.get_size())`, every photo with the same file size, and runs `compare_backing()` on each (size and mtime compare, which allocates a `DateTime` from the `FileInfo` each time);
2. loops over every offline photo, whatever its size.

So one unknown file costs O(photos with the same size + offline photos). With U unknown files that is O(U x bucket size). The same per-size scan is used on import by `get_basename_filesize_duplicate()` ([src/Photo.vala:5177](../src/Photo.vala#L5177)).

## Why it happened here, and how much that says about real libraries

Two conditions held at once, both caused by the bench setup:

- **Every file was unknown.** I ran the app on a copy of the kept library (`/work/sw-work.run.6TRj8A`). The DB rows point at `/work/run.6TRj8A/home/Pictures/...`, but the monitored directory was the copy's `Pictures`, so all 60,000 files looked new. U = 60,000.
- **Every file had the same size.** The generated corpus patches EXIF dates in place in one 27,542-byte JPEG, so all 60,000 files are 27,542 bytes. The size bucket held all 60,000 photos. Real JPEGs differ in size, so real buckets are small.

Worst case here: about 60,000 x 60,000 = 3.6 billion comparisons, roughly consistent with 587 s. I did not count calls, so that is an estimate, not a measurement.

Where it could still matter for real users, none of it checked:

- Uncompressed or fixed-size RAW files from one camera body have identical sizes, so large buckets are plausible for RAW-heavy libraries.
- A library directory that moved or was restored from a backup, so many files look unknown.
- A large number of files appearing at once (a bulk copy into the library directory).

## What to check before deciding it is a real bug

1. Count `compare_backing` calls and bucket sizes at startup on the bench library, and on a library with realistic file sizes (a copy of a real library, not the user's own).
2. Re-run the page-switch benchmark on the original library path (no copy). Expected: discovery finds nothing unknown and is cheap. If it still takes minutes, the cause is different from the one above.
3. Check whether discovery runs on the main thread by design. In the profile it runs inside `g_main_context_iteration`, so the UI is blocked while it runs. Not yet checked whether it yields.

## Ideas, not tried

- Match by path first, and only fall back to size and mtime for files whose path is unknown.
- Key the lookup by (size, mtime) instead of size, so one bucket holds only photos that can match.
- Skip the offline-bin loop when there are no offline photos, or key it the same way.
- Compare mtime as an integer from the `FileInfo` rather than allocating a `DateTime` per comparison.

None of these should change behaviour: `matches_file_info` is a pure size-and-mtime test.

## Related

- `docs/sort-profile/` has the scripts, results and `stackcount.py` used for the numbers above.
- The bench corpus that made this visible is `lib60k-b` in the `shotwell-bench-corpus` volume; `lib60k` has no ties and also 60,000 identical sizes.

## Fix and measurements (2026-11-27)

What the fix does (fork PR #49): at the start of the loop over the unknown files, each monitor takes a snapshot, a hash map from (size, mtime in whole seconds) to its photos (master, editable and RAW development rows; offline photos included; videos have their own). Each unknown file is one lookup. The snapshot exists only during that loop, so the runtime single-file path is unchanged (`candidates_for_unknown_file` is also called from the runtime handler). `FindMoveJob` hashes first and stats only the candidates whose MD5 matches when there is more than one candidate; with one candidate it still stats first. `filesize_to_photo` is untouched (it is still used by the import duplicate check).

The bench library is tie-heavy: 60,000 photos, one file size (27,542), 125 distinct mtimes, 60,000 distinct MD5s. So a (size, mtime) lookup returns about N/125 candidates (480 at 60k), not 1. That is why the `FindMoveJob` reorder is part of the change: without it every unknown file would stat up to 480 paths.

Measured (old = upstream b4963d49 plus a timer; new = the change plus the same timer; time from `discovery_completed` to the top of `discovery_stage_completed`, headless in `shotwell-bench:perf`; one run each, 60k new twice):

| Photos (all unknown) | Old | New |
|---|---|---|
| 10,000 | 16.7 s | 0.72 s |
| 20,000 | 67.8 s | 0.96 s |
| 30,000 | 145 s | 1.42 s |
| 60,000 | 587 s (earlier perf run) | 2.7 / 2.9 s |

The old numbers match the quadratic prediction (587 s x (N/60k)^2 = 16 / 65 / 147 s). Remaining cost is quadratic only in the number of files sharing both size and mtime (tie case); an `md5 -> photos` lookup would remove that, not done.

Equivalence: `disc-eq` (3,000 photos, 1,200 real relinks: moved masters, offline photos, editables, RAW developments; 900 files that must stay unknown: changed bytes, copies of existing photos, new files). Old and new produce identical dumps of the pending updates, equal to the expected set. The dump has to be read with the 500 ms pending-update flush turned off (`FLUSH_PENDING_UPDATES_MSEC`), otherwise the slower old build loses relinks to the flush before they are read.

Harness (all in the session scratchpad, not in the repo): `make-subset.py N` (disc-N from run.6TRj8A, DB trimmed, files copied with mtime kept), `make-eq.py` (disc-eq), `run-disc.sh BUILD N` (restores photo.db, runs the build under Xvfb, prints `BENCH-DISCOVERY`), builds `disc-base` / `disc-new` in the `shotwell-bench-builds` volume from `.claude/worktrees/discovery-bench-{base,new}` (uncommitted timer + dump patches on top of upstream and the change).

## Update (2026-11-27, later): lookup by hash

The first version (commit 54456645) still gave each unknown file the list of all photos with its (size, mtime): 480 per file on the bench corpus (125 mtimes), copied twice per file on the main thread (perf: `fetch_by_stamp` ~1.4 s of the 2.5 s loop at 60k). Commit f12bf9d9 replaces it with two flat maps in `MoveIndex` ((size, mtime) -> first photo + count as a gate; (size, mtime, md5) -> photos) and a `MoveCandidates` object that the job queries with the file's hash. A photo without an md5 counts for the gate but is not in the second map. Editables and RAW developments keep the stamp lists.

Measured (same harness, `disc-new`): 10k/20k/30k/60k = 0.25 / 0.53 / 0.66 / 1.24-1.31 s (first version 0.72 / 0.96 / 1.42 / 2.8 s; old code 16.7 / 67.8 / 145 / 587 s). `disc-tie30000` (30,000 photos, one size, one mtime, `make-tie.py`): 0.63 s, same as without ties. Equivalence library `disc-eq`: 2,100 lines identical to the old code and to expected; 32 ms (old 1,260 ms).

Profile of the new version at 60k (`perf-disc.sh`; 7.5 s CPU samples in the whole run): discovery loop on the main thread 10.9% (~0.8 s), of which `workers_enqueue` 6% (~0.45 s). Next step if wanted: batch the jobs (a chunk of files per `FindMoveJob`) and yield per time slice; posted as a comment on fork PR #49, not built. Below that the floor is reading and hashing every stamp-matching file.
