# Handoff: the owners round (paused 2026-12-03 17:45, resumed; updated after item 6's commit)

The goal is `docs/import-v2-owners-goal.md` (prompt: `docs/import-v2-owners-goal-prompt.md`). This file says where the work stopped and what to do next. `notes.md` here has the numbers, per item, for the report. The scripts here are copies of the ones that made them. They have the scratchpad of the session that wrote them hard-coded in them (`S=/private/tmp/claude-502/.../scratchpad`), so change `S` before you run them. `locked.py LOG CMD...` runs a command under the shared bench lock `/tmp/shotwell-bench.lock`.

## The branch

`joe/import-v2-owners` in `~/scratch/shotwell-owners`. `origin` is at `201fc72a` (item 3). Everything after it is local and not pushed:

| Commit | What | Checked |
|---|---|---|
| `5c9eb5a7` | item 2 | matrix, invariants (crash and camera checks: on the item 4 build) |
| `c52ec0f7` | bench: the `dupes` set | |
| `a43ecaac` | item 4 | everything (see notes) |
| `edb0bfcf` | bench: probe `MAIN_RAW_DEVELOPMENT_READ` | |
| `1bc33b7d` | item 5 | see below; its message is to be amended with the numbers |
| `9219bac1` | bench: `SHOTWELL_BENCHMARK_SET_DEVELOPER` | |
| `7ab85792` | bench: `make-collide-pairs-set.sh` (the set is made in the corpus volume) | |
| (this commit) | docs: this handoff | |

Push only after item 5's commit is final (the goal allows a normal push to `origin`; no force-push, no PR, issue or comment).

## Where it is now (latest)

- Item 5's open checks: the one-thread SHOTWELL cases are SAME, and P8 shows no difference (notes.md). Left: the invariants, `crash4.sh` and the camera check, queued in `i56-checks.sh` (scratchpad `own/`).
- Item 6: the owner kept the names (2026-12-03); committed as `a4101ca3` (built as `own-i6`). Left: the full matrix with modes, `collide-pairs`, the invariants, `crash4.sh` and the camera check, in the same queued job.
- After those: amend `1bc33b7d`'s message with the numbers (temporary branch + cherry-pick of everything above it), push, write the report.

## Item 5 (committed, checks mostly done)

Done: the full matrix against `own-base` (SAME except the decided `ambiguous` cases); the developers EMBEDDED (3 sets SAME) and SHOTWELL (`s1-n99-pairs` SAME); counters (main-thread reads 0 in all 9, before 545/99 per pair set; `regenerate_thumbnails` 0, before 0); the table test.

The SHOTWELL difference is explained: libraw's OpenMP decode of Fujifilm RAF files is not deterministic (notes.md). With `OMP_NUM_THREADS=1` it is.

Not yet done, or done but not read (these were queued when the session paused; their output, if any, is in the session's scratchpad `own/`, which may be gone):

1. `raw600` and `rawjpeg600` with `RAW_DEVELOPER=SHOTWELL,OMP_NUM_THREADS=1`, own-base against own-i5 (`i5-omp.sh`). Expect SAME.
2. Done after the pause began: the developer changed by hand (`i5-hand.sh`), `own-base-dev` (af74e689 + the hook) against `own-i5d` (item 5 + the hook): all 5 cases SAME (s1-n99-pairs set to SHOTWELL; SHOTWELL set to EMBEDDED; SHOTWELL set to CAMERA; raw600 EMBEDDED set to CAMERA; raw600 SHOTWELL set to EMBEDDED; one libraw thread, settle 8 s).
3. P8, 10 runs each, own-base against own-i5 (`p8.sh OUT own-base own-i5 10`).
4. The camera check of item 5: build `cam-own-i5` from `1bc33b7d` with `docs/camera-repro/cam2-build.sh` and run `cam-runs.sh cam-own-base cam-own-i5 6 2`. Watch for the thumbnail difference that one self-run of `cam-own-i4` showed (notes.md, item 4).
5. The invariants and `crash4.sh` on own-i5.
6. Then amend `1bc33b7d`'s message with the numbers (it is local, so `git commit --amend` on it means rebuilding the three commits above it: use a temporary branch and `cherry-pick`, not `rebase --update-refs`).

Behaviour changes of item 5 to put in the report (none is in what the import reports): the default developer is read once at the start of the import; a photo whose developer is CAMERA without a camera JPEG gets the EMBEDDED or SHOTWELL development when it is next fetched (before: nothing happened); a failed development leaves `row.developer` at the chosen developer in memory; the main thread develops only when the camera JPEG could not be attached, and that development is not in the journal.

## Item 6 (written, built as `own-i6`, NOT committed)

The working tree of `~/scratch/shotwell-owners` has it, uncommitted (6 files). A copy of the diff: `~/scratch/shotwell-owners-item6-wip.patch`.

- `LibraryFiles.write_unit()` and `UnitFile`: the one writer (names the unit, claims the names together, blacklists, writes, attributes, `| 0600`). `write_bytes()`, `write_download()`, `write_download_next_to()` are gone; `duplicate()` keeps only `LibraryPhoto.duplicate()`.
- `generate_unique_unit()` in `util/file.vala` claims a unit's names together.
- `LibraryImportStages.write_files()` builds the unit for a copy or a download.
- `create_backing_row_for_development()` lost its camera-name parameter.

**Seen after the pause began:** the build `own-i6` aborts at the first import ("The class LibraryFilesUnitFile is registered on a thread that is not the main thread"), so the first name listing (`names.sh`) has no own-i6 libraries and says nothing. The fix (`typeof(LibraryFiles.UnitFile)` in `TypeRegistration`) is in the working tree and the backup patch, not built yet: rebuild `own-i6` before anything else. The base side of that listing (own-base) is in notes.md; its 24 kept runs (listed in notes.md) were deleted.

**The owner's decision comes first.** Rebuild, then run `names.sh own-base own-i6` (collide-pairs, ambiguous, collide, each with and without lazy jobs, with 1 worker and with the default) and show the owner every name that changes, then ask whether to keep them. Expected changes: in `collide-pairs`, a pair whose RAW name or JPEG name is taken gets one number for both (`IMG_0002_1.CR2` + `IMG_0002_1.JPG`), and `c/IMG_0004.JPG` goes next to its RAW file (2024/08/10) instead of its own date folder (2024/08/08). Modes: downloads get `0600` added. Only if the owner keeps them: commit item 6, then the full matrix with modes, `collide`, the invariants, `crash4.sh`, and the camera check.

## After that

- The report `docs/import-v2-owners-report.md`: per item, what changed, the check, the numbers (notes.md); the measures of the goal's "What is there now", before and after (`measures.sh`, baseline numbers in notes.md); lines of product code; a not-done list; the questions for the owner (in notes.md: the B3 DISK_FAILURE abort, the special case of a download's report name, the camera subset pairing edge); the correction that there is no v1 pipeline (an earlier claim said B1 predates v2).
- Stretch items 7 and 8.
- Clean up kept runs in the work volume and scratch worktrees (`basedev`), by literal paths.
