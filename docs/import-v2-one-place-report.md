# Report: the one-place round

This is the report of the round in `import-v2-one-place-goal.md`, on branch `joe/import-v2-one-place`. Each number says how it was found: **measured** (a run or a count), **read** (from the code) or a **guess**.

## In short

- The reader gives back its read slot in one place: `read()` is one `try`, one `catch` and one `finally` (1 release, from 3; read).
- The settings that name the library's files are read once, on the main thread, when the import starts (`LibraryFiles.Naming`). No function that a worker of the import calls reads `Config.Facade` (read). With lower-case names and a `%Y-%m` folder pattern, the import names its files as the base does (7 cases SAME; measured).
- A camera's RAW+JPEG pairs are found once, by its page: `find_pairs()` runs once per camera import, from twice (measured, on two cards). The page gives the RAW file's job its JPEG's job through the new `BatchImportJob.get_paired_job()`.
- The hand-over has a bound. The committer takes no outcome while 512 photos wait to be reported. No measured case reaches it: the most held is 320, at P8 (measured). With a bound of 8, every case gives the same result as the base (measured).
- What an import gives did not change. Every check passed at every step where it ran, with the base's results. The differences in the observers' record are timing, and the base shows the same kind against itself (measured).
- Product code: +76 code lines, +14 comment lines, +6 blank lines, +96 in all (measured). Step 3 adds 42 code lines and step 4 adds 23. See "Lines of product code" for why.
- Not slower (measured): at P8 the base's median is 1777 files/s and the head's 1796, with 0.495 and 0.490 ms of main thread per file. The other speed cases show no difference: `raw600` and `real3k` at 8 runs (means within 0.9%, p = 0.86 and 0.90), and `rawjpeg600` lazy at 16 runs (mean 1.5% higher, p = 0.83).
- Own-base gives the same 15 SAME and 8 DIFFERENT as at the end of the split round (measured).

## Builds and tests

| Build | From | `meson test` |
|---|---|---|
| `onep-base` | ff16c87c (the goal) | 27 of 27 |
| `onep-c1` | bdeb14be (step 1) | 27 of 27 |
| `onep-c2` | a0587ec0 (step 2) | 27 of 27 |
| `onep-c3` | bd90491d (step 3) | 27 of 27 (3 new cases in `import-list`) |
| `onep-c4a` | 10d2190c (step 4, the counter) | 27 of 27 |
| `onep-c4b` | 751b9a01 (step 4, the bound) | 27 of 27 (1 new case in `import-pipeline`) |
| `onep-head` | 2f76bc4d (step 5, comments and notes) | 27 of 27 |

The camera builds are `cam-onep-*` and `camh-onep-*`, with `docs/camera-repro/cam2-stage-counts.patch`. `camfp-onep-base` and `camfp-onep-c3` add `cam2-find-pairs-count.patch`, and `camho-onep-c4a` and `camho-onep-c4b` add `cam2-handover-counts.patch`. The compiler gives the same 649 warnings for every build (measured).

Two commits change only the benchmark: 6502420d (`LOWERCASE_NAMES` and `DIRECTORY_PATTERN` for a run) and 7acb9fad (the find-pairs patch logs a warning). Neither changes the import.

## The steps

### 1. The reader gives back its read slot in one place (bdeb14be)

**What changed.** `read()` is one `try`, with one `catch`, which calls `give_up()`, and a `finally`, which gives back the read slot and counts the item out of the readers. The reading and hashing move to `read_members()`. The work slot is taken and given back as before.

The stage counters keep their meaning. An item made by a prepare function is unread until its read ends; that leave is in a `finally` of its own around `read_members()`. An item is working from when it waits for a work slot; if that wait is cancelled, it leaves the working count there. Only the `reading` count could share the read slot's `finally`.

**The checks** (against `onep-base`; measured): `meson test` 27 of 27, with `/import-pipeline/cancel-waiting`. The default matrix: 23 of 23 SAME. Crash checks: 5 of 5 recover. Camera check: 0 differences in 6 alternated runs and 2 self runs.

### 2. The settings read once, when the import starts (a0587ec0)

**What changed.** `LibraryFiles.Naming` holds the library folder, the pattern of the date folders and whether names are in lower case. `LibraryImportView` makes it on the main thread when the import starts. The stages, the commit and the RAW development take it. A setting changed during an import takes effect at the next import, as the owner decided.

The functions that take the naming now: `LibraryFiles.claim_unit()`, `write_unit()` and `folder_for()`; `RawDeveloper.develop()` and `create_backing_row_for_development()`; `RawDevelopment.make()`; and `ImportRequest.copies_file()`, which takes its library folder. The naming replaces `AppDirs.get_baked_import_dir()` and `LibraryFiles.convert_basename()`.

**The callers outside the import** make the naming when they are called, so they read the settings as they did:
- `LibraryFiles.duplicate()`, for `LibraryPhoto.duplicate()`;
- `RawDevelopment.make_with()`, when the user changes a photo's developer.

**Found while doing it (read).** The goal named two settings paths, but there were two more:
- The name of a RAW development read `use-lowercase-filenames` from the worker (`create_backing_row_for_development()` through `convert_basename()`).
- `ImportRequest.copies_file()` read the library folder from the workers and from the commit.

Both now take the naming. So the worker and the commit also give the same answer for "is this file copied?".

**Functions a worker of the import calls that read `Config.Facade`** (read):
- At the base: `convert_basename()`, through `claim_unit()`, `make_folder_for()` and `create_backing_row_for_development()`; `AppDirs.get_baked_import_dir()`, through `make_folder_for()`; and `AppDirs.get_import_dir()`, through `copies_file()`.
- At the head: none. `Naming()` is the only place in the import that reads these settings, and `LibraryImportView()` calls it on the main thread.

**The checks** (measured):
- `meson test` 27 of 27; the default matrix 23 of 23 SAME; crash checks 5 of 5.
- Seven cases with settings other than the defaults (`LOWERCASE_NAMES=1`, `DIRECTORY_PATTERN=%Y-%m`, through the new benchmark variables) are SAME against the base: `s1-n99`, `s1-n99-pairs` plain and lazy, `rawjpeg600` with the SHOTWELL developer, `collide` plain and lazy, and `videos`.
- The settings took effect: the files are in `LIB/2024-08/` and named `img_000001.cr2`.

### 3. A camera's pairs are found once (bd90491d)

**What changed.**
- The page makes the job of a RAW file that has a JPEG with the JPEG's job as its paired job (`CameraImportJob.pair_with()`). It gives the import only the RAW file's job.
- `BatchImportJob.get_paired_job()` is the one new virtual method, with a default of null, as the owner allowed. The existing jobs are unchanged.
- The listing lists the paired job after its RAW file's job and makes the two one request. It runs `find_pairs()` only on the files it finds itself (a folder, files given by path), not on downloads.
- A listing that is cancelled reports both jobs of a pair as cancelled, as it did when they were two jobs.
- The benchmark's lazy jobs, which are downloads too, are paired once with `find_pairs()` when they are made.

**The order is kept.** The page still sorts the JPEG's job in with the others, and takes it out afterwards. The page's `SortedList` places a job with the same time as another by binary search (read: `get_sorted_insert_pos()` returns `mid` on a tie), so the place of jobs taken in the same second depends on what the list holds. Taking the JPEGs out before the sort could change the order of a burst. Taking them out after it keeps each pair where its RAW file was, which is where the listing put the pair before.

**The pairs did not change.** The page and the listing used the same function on the same paths. I found no case where they differ.

**The checks** (measured):
- `meson test` 27 of 27, with 3 new cases in `import-list`: `files-paired`, `paired-job` (a download is paired as its job is, not by its name) and `paired-job-cancelled`.
- The default matrix: 23 of 23 SAME, including `s1-n99-pairs` and `ambiguous`, plain and lazy. On the first run, `s1-n99` lost its wrapper's result file. The import itself had the same counts, and the case is SAME when run again, plain and lazy.
- Crash checks 5 of 5. Camera check: 0 differences in 8 runs.
- `find_pairs()` per camera import (`cam2-find-pairs-count.patch`): on the pairs card, 2 calls at the base and 1 at step 3, each of 198 paths. On the mixed card, 2 calls (72 and 87 paths) and 1 call (72 paths). The libraries are the same (0 differences).

The hide check did not run at step 3, as the page changes only in making the jobs.

### 4. The hand-over has a bound (10d2190c, 751b9a01)

**The numbers first** (10d2190c adds the counters to `ImportStageCounts` and to the benchmark's `stage_most`; measured at that commit, whose hand-over is the base's):

| Case | Runs | Most held | Most not reported | Most preview MB |
|---|---|---|---|---|
| P8 | 2 | 316, 313 | 316, 313 | 155, 153 |
| `real3k` | 2 | 145, 148 | 145, 148 | 75, 76 |
| `real3k` lazy | 2 | 111, 128 | 111, 128 | 57, 66 |
| `rawjpeg600` | 2 | 59, 70 | 59, 70 | 31, 37 |
| `rawjpeg600` lazy | 2 | 32, 34 | 31, 31 | 17, 17 |
| camera, pairs card | 2 | 21, 32 | 21, 32 | 11, 17 |
| camera, thumbs card | 2 | 40, 40 | 40, 40 | 20, 20 |
| camera, mixed card | 2 | 81, 81 | 81, 81 | 41, 41 |

**What the numbers mean** (measured, from P8's probes). The goal suggested 4 × `FLUSH_COUNT` (40) as "a few ticks' worth". A tick does not report about 10 photos, though. It reports everything that arrived since the last tick:
- At P8, 14 ticks report 3000 photos, about 215 a tick.
- The 3000 `imported` signals take 25 to 40 ms in all, so the tick's 10 ms budget never runs out.
- The timer runs every 125 ms. So the list holds what arrives in about one tick, plus the flush: 316 is about 1.4 ticks at P8's rate.

**The choice of K.** A bound that the import reaches paces the import at K photos per tick, so K × 8 photos a second. K = 40 would hold P8 to about 320 files/s, against the 1780 it makes. So K must be above what a tick reports at the fastest rate we know. I chose **K = 512**:
- It is above two ticks' worth at 1,800 files a second, and above every measured case (the most is 320).
- It holds the previews to about 250 MB, at about 0.5 MB each.
- On a faster machine, or when the main loop is late, it stops the list from growing with the rate.

**What changed (751b9a01).**
- `ImportPipeline.deliver()` gets an optional `ready` function, which is asked before each outcome is taken. While it says no, nothing is given, until `resume_delivery()`.
- BatchImport gives it `ImportHandOver.has_room()`, and the hand-over's timer calls `resume_delivery()` after each tick.
- The pipeline's window then holds the files back, as it does when the committer is slow, so there is no new queue.
- A benchmark build takes another bound from `SHOTWELL_HANDOVER_MAX`.

**The checks** (measured):
- **Unit tests:** `meson test` 27 of 27, with the new `/import-pipeline/deliver-held`. In it, no outcome is given while `ready` says no, every outcome comes in order, and the outcomes waiting stay within the window.
- **Fast set:** the default matrix 23 of 23 SAME; crash checks 5 of 5.
- **Camera check:** 0 differences in 8 runs.
- **Hide check** (against `camh-onep-c3`): SAME on the thumbs, mixed and pairs cards.
- **Observers' record:** see "Checks".
- **With K = 512, the most held** (1 run each): P8 320; `real3k` 180 (lazy 120); `rawjpeg600` 41 (lazy 37); camera pairs 20 and 31, thumbs 40 and 40, mixed 79 and 81. All are at most K.
- **With K = 8 (`SHOTWELL_HANDOVER_MAX=8`):** 11 cases SAME against the base:
  - `s1-n99`;
  - `s1-n99-pairs`, plain and lazy;
  - `real3k`, plain and lazy;
  - `rawjpeg600`;
  - `s1-n99` with failures;
  - `s1-n99-pairs` with failures;
  - `dupes`;
  - `collide` lazy;
  - `videos`.

  Three cancels hold their invariants (`real3k` at 700 ms, `rawjpeg600` at 1500 ms, `s1-n99-pairs` lazy at 300 ms). The most not reported is 8 in each run counted, and those imports run at 62 to 63 files/s, as 8 photos per tick predicts. So the bound holds the files back and changes no result.

### 5. Comments, design notes and what is left (2f76bc4d)

The pipeline's head comment says that the read slot is given back in one place, and that the hand-over is the third bound on memory. The design notes' "As built" paragraphs say:
- the listing pairs only the files it finds, and a camera's pairs are its page's;
- the settings are read once;
- the hand-over has its bound.

The head comment of `ImportHandOver.vala` was written in step 4. `comments-only.py` shows that 2f76bc4d changes no code, so it had no per-step checks; the head's full set ran on its build.

## Checks

Every check ran against `onep-base`, at `THUMBNAIL_TOLERANCE=8` (measured):

| Check | c1 | c2 | c3 | c4b | head |
|---|---|---|---|---|---|
| `meson test` | 27 of 27 | 27 of 27 | 27 of 27 | 27 of 27 | 27 of 27 |
| default matrix | 23 SAME | 23 SAME | 23 SAME | 23 SAME | |
| full set: matrix, developer, formats, videos, `large-video`, `collide-pairs` and the invariant cases | | | | | 36 SAME, 20 HOLDS |
| crash checks | 5 of 5 | 5 of 5 | 5 of 5 | 5 of 5 | 5 of 5 |
| camera check (6 alternated runs, 2 self runs) | 0 differences | | 0 | 0 | 0 |
| hide check (thumbs, mixed, pairs) | | | | SAME | SAME |
| observers' record | | | | timing only | timing only |
| streamed matrix (`SHOTWELL_LARGE_FILE_MB=1`) | | | | | 26 SAME, 5 HOLDS |
| streamed counts (s1-n99, pairs, rawjpeg600, videos; plain and lazy) | | | | | 126, 173, 1200, 1 streamed: the base's |
| bug runs | | | | | disk full: exit 1, 9 imported, 90 failed; large files peak 122 and 131 MB |

The full set at the head is 2 cases more than the split round's 34 SAME, because it adds `videos` plain and lazy.

**The observers' record** (measured, every head record against every base record):

| Case | Head against base |
|---|---|
| `n99` | SAME, 4 pairs of 4 |
| `n99fail` | SAME, 4 pairs of 4 |
| `pairsfail` | SAME in 2 pairs of 4; the other 2 differ in a progress total, as base 1 against base 2 does |
| `cancel` | each head run is SAME as the base runs that stopped at the same file; 2 head runs stopped at 96, which no base run did |

The rule that `observers.py` and the earlier rounds use is this: compare what does not depend on the timing, and check the rules for the rest. The rules hold in every record. Two differences showed, and both are timing:
- **`pairsfail`, run 1 at c4b:** progress totals 1 against 0. The base's run 1 differs from its own run 2 in the same way.
- **`cancel`, run 1 at the head:** 96 imported and 3 cancelled at 700 ms, against 99. To see whether this is the head or the timing, the case was run 6 more times on each build, alternated (measured):
  - The base imported 74 of 99 in 2 of its 6 runs.
  - The head imported 74 in 1 run and 96 in 1.
  - Every other run of both imported all 99.
  - The base's run cut at 74 and the head's run cut at 74 give the same record (SAME).
  - All 12 runs have 0 rule problems.

  So both builds cut the import at the cancel wherever their files have got to. Every pair of the 8 runs of each build was compared (measured):
  - Each head run that imported 99 or 74 is SAME as every base run that imported as many.
  - The two head runs that imported 96 are SAME as each other. No base run stopped at 96.
  - The base against itself is DIFFERENT too: its runs at 74 against its runs at 99.
  - In all 18 cancel records (base, c4b and head), the sources are imported in the same order, the order of a full run, up to where the import stops. The bound cannot be involved, as 512 is above the 99 files. The split round saw the same kind of difference (87 against 99).

**Against own-base at the end** (`onep-head`, measured): 15 SAME and 8 DIFFERENT. These are the same cases with the same verdicts as at the end of the split round (`diff` of the two records: none).

**No check failed at the head**, so no bisect was needed.

## Speed

**P8 at the end** (10 runs each, interleaved, each started at a 1-minute load under 5; the load was 3.12 at the start and 4.17 at the end; measured):

| Build | Median files/s | Median main-thread ms per file |
|---|---|---|
| `onep-base` | 1777 (1731 to 1891) | 0.495 |
| `onep-head` | 1796 (1754 to 1887) | 0.490 |

**The speed cases** (`onep-base` against `onep-head`, the order alternated, each run under the gate; measured):

Each run started at a 1-minute load under 5; the load ran from 4.17 to 6.28 between runs. Three cases were lower at the head after 3 runs, so they were run 8 times:

| Case | Runs | `onep-base` files/s | `onep-head` files/s | Main-thread ms per file (base, head) |
|---|---|---|---|---|
| `raw600` | 8 | 128.5 (135 139 141 119 116 117 127 130) | 127.1 (131 135 139 111 128 119 127 125) | 1.248, 1.255 |
| `rawjpeg600` | 3 | 307.2 (245 307 389) | 366.3 (366 308 372) | 0.726, 0.732 |
| `rawjpeg600` lazy | 8 | 246.8 (247 278 247 233 270 216 192 247) | 216.8 (206 247 279 197 270 206 206 228) | 0.567, 0.558 |
| `real3k` | 8 | 656.2 (637 679 682 598 541 676 677 541) | 619.8 (659 679 698 581 680 566 580 542) | 0.343, 0.326 |
| `real3k` lazy | 3 | 594.9 (595 644 593) | 611.7 (628 612 518) | 0.308, 0.277 |

The medians are the first number. `rawjpeg600` exits with 1 on every run of both builds, because 55 of its 600 files are not imported by design.

After 8 runs, the runs overlap widely. An exact rank test gives:
- `raw600`: means 128.0 against 126.9 (−0.9%), p = 0.86;
- `rawjpeg600` lazy: means 241.2 against 229.9 (−4.7%), p = 0.49;
- `real3k`: means 628.9 against 623.1 (−0.9%), p = 0.90.

`rawjpeg600` lazy swings by about ±15% between runs, as `rawjpeg600` does, so it was run to 16 runs per build (the load was 4.77 at the start and 4.97 at the end):

| Case | Runs | `onep-base` median, mean files/s | `onep-head` median, mean files/s | Rank test | Main-thread ms per file (base, head) |
|---|---|---|---|---|---|
| `rawjpeg600` lazy | 16 | 236.5, 231.9 | 240.0, 235.5 | p = 0.83 | 0.561, 0.558 |

At 16 runs the head's mean is 1.5% higher. No case shows a difference: the means are within 0.9% for `raw600` and `real3k`, and the main thread's time per file is the same or lower. With P8 not slower, the round is not slower.

## The measures of "What is there now"

| What | Before (`onep-base`) | After (2f76bc4d) |
|---|---|---|
| Places the read slot is given back | 3 in `read()`, with two `catch` blocks that do the same thing (read) | 1, in the `finally` of `read()` (read) |
| Settings read by a worker for each unit | the library folder, the directory pattern and its custom form, lower-case names; also the library folder in `copies_file()` and lower-case names for a RAW development's name (read) | none; they are read once on the main thread, in `LibraryFiles.Naming()` (read) |
| Times a camera's RAW+JPEG pairs are found | 2 (measured: 2 calls of `find_pairs()`) | 1 (measured: 1 call) |
| Bound on the hand-over list | none; the most held is 316 at P8 (measured) | 512 not reported; the most held is 320 at P8 (measured) |

## Lines of product code

These lines are measured with `lines2.py`, over `src/`. They exclude tests, docs, `build-aux`, `BenchCounters.vala`, `BenchmarkImport.vala` and the `#if BENCHMARK` blocks.

| Step | Code | Comment | Blank | All |
|---|---|---|---|---|
| 1 | +42 −41 = **+1** | 0 | −1 | 0 |
| 2 | +71 −61 = **+10** | +2 | −3 | +9 |
| 3 | +54 −12 = **+42** | +6 | +5 | +53 |
| 4, the counter | 0 | 0 | 0 | 0 |
| 4, the bound | +28 −5 = **+23** | +5 | +5 | +33 |
| 5 | 0 | +1 | 0 | +1 |
| The round | +195 −119 = **+76** | +14 | +6 | **+96** |

**Why the code lines rose.** No step adds a second way of doing a job; each one moves a job to one place. But each place needed more code than the duplicate it replaced:
- **Step 1** moves the read into `read_members()`. Its lines are the same code, one level less indented.
- **Step 2** threads one value through the functions that named files from the settings. The value is a class of 25 lines, and the functions gain a parameter each. `get_baked_import_dir()` and `convert_basename()` are gone.
- **Step 3** adds 42 code lines (read):
  - the job method and the camera job's field (about 10);
  - the listing's paired request and its cancel (about 10);
  - keeping the downloads out of `find_pairs()` (about 8);
  - the page keeping the sort order (about 10).

  The page's second pairing was 4 lines. Keeping the order costs about 10, but without it a burst of photos taken in the same second could be imported in another order.
- **Step 4** adds 23 code lines for a bound that no measured case reaches. It is there for a faster machine or a late main loop. Whether that is worth 23 lines is the owner's call (see "For the owner").

**Comment density** (`comment-density.py --import`, measured): 0.17 comment lines per code line (622 of 3672). The highest in one file is 0.32, in `BatchImportJob.vala` and `ImportIndex.vala`. The limits are 0.18 and 0.35.

## The definition of done, item by item

| Item | Where it is shown | Status |
|---|---|---|
| 1. Steps 1 to 5 done | "The steps" | done; step 4 built, as its numbers were not small |
| 2. `meson test` passes, with the new tests | "Builds and tests" | 27 of 27 at the head |
| 3. Every check passes where it runs, or its differences are the ones decided | "Checks" | SAME or HOLDS everywhere; the observers' differences are timing (the cancel cut-off and a progress total), and the base shows both against itself |
| 4. P8 at the end, 10 runs interleaved, under the load gate, with the load | "Speed" | 10 runs each; loads 3.12 at the start and 4.17 at the end; medians 1777 and 1796 files/s |
| 4. The speed cases, 3 runs, then 8, then 16 for `rawjpeg600` | "Speed" | 3 runs of each; `raw600`, `real3k` and `rawjpeg600` lazy were lower at 3, so they ran 8 times; `rawjpeg600` lazy ran 16 times; means and rank tests given |
| 5. The structure and the lines of product code against `onep-base` | "The measures of 'What is there now'" and "Lines of product code" | +76 code lines, with the reason |
| 6. The report | this file | done |

## Not done, or not checked

- **The hide check did not run at step 3.** The page changes only in making the jobs. It ran at step 4 and at the head, both SAME.
- **The bound is reached only with `SHOTWELL_HANDOVER_MAX`.** No measured case reaches 512, so the bound has not been seen to work in a real import at its own size, only at 8. The camera builds have no benchmark code, so a small bound has not been run with a camera.
- **`find_pairs()` was counted on two cards** (pairs and mixed), not on the thumbs card, which has no RAW files.
- **A listing error of the paired job** (a JPEG whose size cannot be found) is reported with the RAW file's job, as the listing reports any error of a job. Camera and lazy jobs know their sizes, so this is not reached (read).
- Not in this round, as the goal says: the disk I/O on the main thread and `real3k`'s main-thread time, the order of the duplicate checks, the fixed 2 GB budget, P15, and XXH3.

## For the owner

- **Step 4's bound, K = 512.** The numbers were not small: the most held is above the goal's example threshold of 40 in every case but three. So, as the goal says, the bound is built, and K is chosen from the numbers. That is not the owner's decision that the goal keeps for small numbers. The example threshold assumed a tick reports about 10 photos. A tick reports what arrives in its 125 ms, though, about 215 at P8, so a bound of 40 would cut P8 to about 320 files/s. K = 512 is above every measured case (the most is 320). It holds the previews to about 250 MB, and it costs 23 code lines. If you want another K, it is one constant (`HANDOVER_MOST_NOT_REPORTED` in `BatchImport.vala`). 751b9a01 is the whole of the bound.
- **The `cancel` case of the observers' record** stopped at 96 in 2 of the head's 8 runs, a file no base run stopped at. I read this as timing: where the import is cut depends on when the cancel lands, every record imports in the same order up to its cut, and the base's own runs differ from each other in the same way. If you want a cut-off difference counted as a failure, say so, and I will find which commit makes 96 more likely.
- **The settings that name files** are now read when the import starts. A change during an import applies from the next import, as you decided.
- **`BatchImportJob.get_paired_job()`** is the one new method of `BatchImportJob`, with a default of null, as you allowed.
- Nothing is pushed beyond the branch, and there is no pull request.
