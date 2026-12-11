# Goal: the steps and the unit of an import

For the engineer (or agent) who does the next round of work on the v2 import. Read this first. It says what the work is, what "done" means for each part, the order, and the decisions that are not yours. The background:

- `import-v2-carriers-design.md`: the design that this round builds, with the owner's decisions. Read it after this file; this file does not repeat it.
- `import-v2-owners-report.md`: the round before this one, which gave each job of the import one owner.
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import.

## The goal, in one paragraph

An import does six steps for each unit of files: source, read, analysis, effect, decision, result. A unit is one file, or a RAW file with the JPEG that its camera made, and those files are its members, the master first. The code has a type for each step, but not for the unit. Every step carries the master, and then has special fields for "and maybe its JPEG": that is spelled six ways, in 58 lines of code. Between the steps, two tuple types (`LoadedFile`, `ImportOutcome`) are made at each hand-off. Some facts are copied into a second type: the order and the path of a file, the bytes of a download, and a video's facts. This round makes the unit a list of members at every step, makes the envelope the one record of a file in flight, and gives the bytes one owner. **What an import gives does not change**: no name, mode, row, thumbnail or report.

**The measure (the owner's, 2026-12-03):** one type for each step, and no fact copied into a second type, except into the decision's input (`ImportCase`), which is a copy so that `decide()` stays pure. Fewer lines are expected as a side effect, and they are reported, not gated.

**The principle (the owner's, from the owners round):** where two paths do one job, they go through the same code. Here that means a pair and a single file go through the same loop over members. Only what a pair *means* stays specific to it: the camera JPEG is the photo's CAMERA development.

## Where it starts

- Branch `joe/import-v2-unit`, worktree `~/scratch/shotwell-unit`, made from `joe/import-v2-owners` at its head. Keep each commit to one step of the order below, or to a short series.
- Baseline build: `unit-base` from that commit, built with `shotwell-bench:p8`. Its source is the same as `own-i6`, the end of the owners round; build it anyway, so that the baseline has its own name. Run `build.sh --test` and write the result in the report before any change (the owners round ended at 24 of 24).
- Count the measures of "What is there now" on the baseline, with the commands given, and write them in the report. The report gives them again at the end.

## What is there now (read at `407e41d5`)

| What | Measure at the start | How to count it |
|---|---|---|
| Types of one file, by step | 14 (the table in the design, "Where the code is today") | read |
| Tuple types between the steps | 2 (`LoadedFile`, `ImportOutcome`) | read |
| Lines that name the paired file | 71, of which 58 are code, in 6 files | `grep -rn -E 'associated\|camera_backing\|camera_development\|camera_jpeg' src/import src/BatchImport.vala src/LibraryFiles.vala src/photos`, then without comment lines |
| Facts copied into a second type | 6 kinds (the design, "What is copied") | read |
| Homes of a download's bytes | 2 (the envelope, then `FileFacts`) | read |
| Ways to give back a file's memory | 2 (`ImportItem.release_contents()`, `FileFacts.release()`) | read |
| Main thread at P8 | 0.675 ms per file on `own-base`, 0.686 on `own-i6` (30 runs each, owners report) | P8 |

## The steps

The design gives each step in full. Each step below has what "done" means. "Done" is a check (a grep, a test, a count or a run), not an argument.

### 1. Delete what nothing reads: `ImportCase.source_identifier`

Done when: it is gone, and the build, the tests and the matrix pass.

The grep that found it unread is not proof. The compiler is. The first version of the design said `FileFacts.sequence` and `FileFacts.path` were unread, and they are read: the grep missed `jpeg.path`. Use `grep`, not `git grep`, for patterns with `\b`.

### 2. The envelope is the record of a file in flight

- `ImportItem<S, A, W>` holds the read, the analysis, the effect and the error.
- The queues, the reorder buffer and `deliver()` move it, and the stages are given it.
- `LoadedFile` and `ImportOutcome` go.
- `FileFacts.sequence` and `FileFacts.path` go, because the stages read the envelope's.

Done when:
- The two tuple types are gone (grep).
- `FileFacts` has no field that the envelope also has.
- The pipeline still compiles in its own test executable, and knows nothing of `ImportRequest`.
- `testImportPipeline` and `ImportV2Driver` pass.
- P8, 10 runs interleaved, against `unit-base`. This step changes what the main thread is given.

The rule that makes this safe: each field of the envelope is written by one stage before the envelope is put in the next stage's queue, and is only read after that. Write the rule in the comment of `ImportItem`.

### 3. The unit's members, and the bytes' one owner

A short series, one step of the import per commit:
1. the source;
2. the envelope and the read, with the bytes' one owner;
3. the effect;
4. the commit.

At each step:
- the unit is a list of members, master first (the owner's decision);
- the plumbing of a pair becomes a loop over the members;
- the meaning of a pair reads member 1 by name.

The bytes:
- `prepare` makes a download's `FileFacts` (one per member) without hashes, and the reader fills in the hashes (the owner's decision).
- The reader asserts, at its one exit, that every `FileFacts` it hands on has its hashes.
- `ImportItem.contents`, `associated_contents` and `hold` go, and so does `release_contents()`.

Done when:
- No line in the import names `associated`, except where the camera page or a job's API still uses the word (list each line that is left, and why).
- The lines that name the paired file are only its meaning: the CAMERA development, the camera JPEG's row and thumbnails, attaching it, and the check that remakes the thumbnails. List them in the report, before and after.
- A download's bytes have one home, and a file's memory is given back in one way.
- The camera check gives 0 differences, 6 runs with the order alternated and 2 self runs. This series changes how a camera's pair is downloaded, so the camera check is the gate for it, and it runs after the commit of the envelope and the read, not only at the end.

### 4. `VideoImportParams` goes

- `VideoReader.prepare_for_import()` takes what it reads from, and returns the `VideoRow`.
- `Video.import_create()` takes the row.
- The effect holds the row.
- `typeof(VideoImportParams)` leaves `TypeRegistration`.

First check that nothing outside the import calls the two functions. If something does, stop and say what.

Done when: the type is gone (grep), and `synth-video`, `videos` and the video cases of the invariants are SAME.

## Definition of done for the whole round

1. Steps 1 to 4 are done, or stopped at an owner decision and said so.
2. `meson test` passes, with the tests that change.
3. The matrix says SAME for every default case, the per-file results included, at `THUMBNAIL_TOLERANCE=8`:
   - against `unit-base`, with no exception;
   - against `own-base` (the owners round's baseline), with only the differences that round decided: the `ambiguous` names, and item 6's names and folders.
4. `collide` and `collide-pairs` are SAME against `unit-base`. The invariants hold, `crash-check.sh` passes for folders and lazy jobs, and `cam2-import.sh` gives 0 differences with the order alternated.
5. The SHOTWELL developer cases (`raw600`, `rawjpeg600` and `s1-n99-pairs` with `RAW_DEVELOPER=SHOTWELL`) are SAME with `OMP_NUM_THREADS=1` in the case. libraw's OpenMP decode of Fujifilm RAF files differs from run to run (owners report).
6. Not slower: P8 after step 2 and at the end, 10 runs interleaved, medians, with the load reported. Then `real3k`, `raw600`, `rawjpeg600` and the lazy cases, 3 runs each.
7. The measure is met: one type for each step, and no fact copied into a second type except `ImportCase`. The report lists the types by step, and each copy that is left.
8. A report, `docs/import-v2-unit-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code, without tests, docs, `build-aux` and the benchmark-only files;
   - a plain list of what is not done or not checked.

## Order

Steps 1, 2, 3 and 4, in that order. Step 2 comes before step 3, so that the members are added to one record, not to the two tuples. Each commit builds, and passes the tests, the matrix and the invariants. The camera check runs at least after step 2, after the envelope-and-read commit of step 3, and at the end.

## Decisions that are the owner's, not yours

Decided already (2026-12-03):

- The members of a unit are a list, master first.
- The measure: one type for each step, no fact copied except into the decision's input.
- The bytes have one owner, `FileFacts`, with the hashes filled in by the reader.
- A main-thread difference at P8 that is within the noise, with the same files/s, is acceptable: report it, and do not chase it.

Still the owner's:

- **Any change to what the import gives**: a name, a mode, a row, a thumbnail, or what the report says for a file. This round is not meant to change any of them. If one changes, stop, find out why, and ask.
- **A lower files/s at P8**, or a rise of the main thread's time at P8 that the runs show to be real.
- **A type that is not in the design's end table**, or a change to a type that the design leaves out (`BatchImportResult`, `CompletedImportObject`, `PhotoThumbnails`).
- **A unit of more than two members** (a sidecar, the video of a live photo): not in this round.
- **Anything outward** except a normal push of `joe/import-v2-unit` to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- The questions that the owners round left open: the B3 `DISK_FAILURE` abort, the special case of a download's report name, and the camera page's pairing of a selected subset.
- The pair's date when the RAW file has no readable EXIF date (the owner's idea for later, owners report).
- The reports, `BatchImportResult`, `CompletedImportObject` and the queues of `BatchImport`.
- The thumbnails by one path.

## How to work

- **Build and test:** `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from the worktree.
- **Equivalence:** `build-aux/bench/equiv-matrix.sh --baseline unit-base NAME [CASE...]` and `--invariants NAME`, with `THUMBNAIL_TOLERANCE=8` and `TMPDIR` set to a folder of yours. To see every difference of a case, keep both runs with `run.sh --keep` and run `equiv.py` on them yourself.
- **Show the scale before asking:** if a check shows a change, look at it in every case of the matrix before asking about it. In the owners round, the folder rule was decided from one example, and the matrix then showed it on all 545 pairs of `rawjpeg600`.
- **The camera:** `BUILD_SH=build-aux/bench/build.sh docs/camera-repro/cam2-build.sh NAME REF cam2-import.patch`, then `docs/camera-repro/cam2-import.sh A B shotwell-bench-camera-pairs`. Alternate which build runs first.
- **Speed:** `p8.sh` with `SEED=1 PAD=1 MONITOR=1`, 10 runs interleaved (see `docs/import-measurements/README.md`). Give the medians, the runs, the load, and a test of the difference (Mann-Whitney, or a permutation test of the medians).
- **The type registration check:** a class with no base class that a thread is the first to use must be registered on the main thread (`TypeRegistration`). A -Dbenchmark build stops the process at a late registration. Run one import with the build before the matrix: in the owners round, item 6's build stopped at its first import.
- **Shared resources:** benchmarks share the lock `/tmp/shotwell-bench.lock`. The Docker VM's disk is shared: keep what a run writes small, and delete what you keep, by its literal path. Do not stop containers that are not yours. If the host sleeps, the Docker VM sleeps with it: a run that seems stuck may have been paused.
- **Claims and comments:** a claim is measured, read from the code, or a guess, and says which. Comments describe the code as it is; the history goes in the commit message.
- **Identity:** commits use the identity set in the repository. GitHub is `jbylund`; never `gh auth switch`.
