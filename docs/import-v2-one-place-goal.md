# Goal: one flow, one place — the read slot, the settings, the camera's pairs and the hand-over

This goal is for the engineer (or agent) who does the next round of work on the v2 import. It is the whole goal: run it with `/goal docs/import-v2-one-place-goal.md` and no other prompt. Read it first. It says what the work is, what "done" means for each step, the order, the checks, and the decisions that are not yours. The background:

- `import-v2-split-report.md`: the round before this one, its checks, and what it left.
- `import-v2-next-round.md`: the candidates that this goal takes up.
- `import-pipeline-design.md`: the design notes, with their "As built" notes.
- The comment at the top of `src/import/ImportPipeline.vala`: how one file goes through the import, and what bounds its memory.

## The goal, in one paragraph

The split round gave each job of the import its own class. This round finishes "one flow, one place" in four spots where one job is still done in more than one place or more than once:

- the reader gives back its read slot by hand on three ways out;
- the workers read the library's settings for every file;
- a camera's RAW+JPEG pairs are found twice, by the page and by the listing;
- the list of imported photos waiting for the hand-over has no bound.

**What an import gives does not change**: no name, mode, row, thumbnail, report, signal or progress that an observer sees. The one exception is in step 2: a setting changed during an import takes effect at the next import. The owner decided this (below).

**The principle (the owner's):** where two paths do one job, they go through the same code; code that a library already has is not written again; fewer lines should follow from that, and are not the aim.

## Where it starts

- Branch `joe/import-v2-one-place`, worktree `~/scratch/shotwell-one-place`, made from `joe/import-v2-split` at 1554435d. Its first commit is this goal. Keep each later commit to one step.
- The baseline build is `onep-base`, from the goal's commit, built with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`. Run `build.sh --test` on it and write the result in the report before any change. The camera and hide-check builds of the base are `cam-onep-base` and `camh-onep-base`, with `docs/camera-repro/cam2-stage-counts.patch`.
- Count the measures of "What is there now" on the baseline, and write them in the report. The report gives them again at the end.

## What is there now (read at 1554435d, 2026-12-06)

| What | Now | How to count it |
|---|---|---|
| Places the read slot is given back | 3, all in `ImportPipeline.read()` (`read_slots.release(1)`), with two `catch` blocks that do the same thing | read |
| Settings read by a worker for each unit | `LibraryFiles.claim_unit()` and `folder_for()` call `AppDirs.get_baked_import_dir()` (the library folder, `get_directory_pattern()` and, if it is empty, `get_directory_pattern_custom()`) and `convert_basename()` (`get_use_lowercase_filenames()`, once for each member). `LibraryImportStages` calls them from the workers (`LibraryImportStages.vala:371, 511, 529-530`). The default RAW developer is already read once, when the import starts (`LibraryImportStages.vala:253`) | `grep -n "Config.Facade" src/LibraryFiles.vala src/AppDirs.vala`, and the callers |
| Times a camera's RAW+JPEG pairs are found | 2. The page finds them (`ImportPage.auto_match_raw_jpeg()`, with `ImportList.find_pairs()`) to show one item for each pair, and then makes a job for each member (`ImportPage.vala:1488-1491`: "the import pairs them again, by the same rule"). The listing finds them again on the jobs' paths (`ImportList.pair_files()`) | read |
| Bound on the hand-over list | none. `ImportHandOver.list` holds each imported source, its job, its preview pixbuf and its made files until `tick()` reports it, in at most 10 ms (`TICK_BUDGET_MSEC`) a tick, and `flush()` puts it into the collections (`FLUSH_COUNT` = 10). The committer adds to it for every outcome that `pipeline.deliver()` hands it, with no wait | read; step 4 counts it |

## The steps

### 1. The reader gives back its read slot in one place

`ImportPipeline.read()` becomes one `try` with one `catch`, which calls `give_up()`, and a `finally`, which gives back the read slot. The work slot is not changed: it is taken in `read()` and given back once, in `work()`, on another thread. `import-v2-next-round.md` item 1 has the sketch and the facts:

- the order changes on the error paths, which doesn't matter, because `ReorderBuffer.put()` does not block;
- the stage counters' `leave()` calls move into the same `finally` where they can, and `most_working` must keep its meaning.

Done when: `read_slots.release` appears once in `read()` (read); `/import-pipeline/cancel-waiting` and the pipeline's tests pass; the fast checks pass (see "Checks").

### 2. The library's settings read once, when the import starts

The settings that name a file in the library (the library folder, the directory pattern and its custom form, and lowercase names) are read once on the main thread, when the import starts. They are held in one value (for example `LibraryNaming`), which goes to the stages as the default RAW developer goes now. `LibraryFiles.claim_unit()`, `folder_for()` and `convert_basename()` take that value instead of reading `Config.Facade`.

Other callers of these functions outside the import keep their behaviour. The simplest form: they make the value from the settings when they are called. Say in the report which callers there are.

Done when: no function that a worker of the import calls reads `Config.Facade` (read; list the functions in the report); the fast checks pass.

### 3. A camera's pairs are found once

The page's pairs are the import's. When the page makes the jobs of a RAW item that has a JPEG, the RAW job carries its JPEG's job. The listing makes the paired request from the job's own answer and runs `find_pairs()` only on the files that it lists itself (a folder, files given by path). The form is one new virtual method of `BatchImportJob` with a default of null (for example `get_paired_job()`; the owner allowed it).

- The benchmark's lazy jobs (`LazyCopyJob`, `SHOTWELL_BENCHMARK_LAZY_JOBS=1`) are downloads too. They must give their pairs in the same way, or the lazy matrix cases of pairs change. They make their pairs with `ImportList.find_pairs()`, once, when they are made.
- The pairs do not change: the page already pairs with the same function, on the same paths. If you find a case where the two differ, it is the owner's decision, and the report says what it is.

Done when: `find_pairs()` runs once per camera import (read, and measured with a bench counter or a debug line in a camera run); the pairs of `s1-n99-pairs` (plain and lazy) and of the camera check are the base's; the fast checks and the camera check pass.

### 4. The hand-over list has a bound

First measure, then bound:

- Add to `ImportStageCounts` the most sources held in the hand-over list at once, and the most preview bytes they hold. Give the numbers on the base for P8, `real3k`, `rawjpeg600` (plain and lazy) and the camera check.
- If the most held is more than a few ticks' worth (for example more than 4 × `FLUSH_COUNT`), add the bound. The committer takes no more outcomes from the pipeline while the list holds more than K sources not yet reported. The pipeline's window then holds the files back, as it does when the committer is slow, so no new queue is needed. Choose K from the numbers and say why.
- If the most held is small in every case, do not add the bound. Write the numbers in the report and stop the step there: this is an owner decision.

Done when: the counter is in the benchmark's result; either the bound is built (the most held is at most K in every case, and P8 is not slower) or the step stops at the numbers; the fast checks, the observers' record and the hide check pass.

### 5. Comments, design notes and what is left

The new and moved code keeps the import at most 0.18 comment lines per code line, and 0.35 in a file (`build-aux/bench/comment-density.py --import`). The design notes and the head comments of `ImportPipeline.vala` and `ImportHandOver.vala` say what the code does. Count the measures of "What is there now" again. Write the report, `docs/import-v2-one-place-report.md`.

## Checks

These are the check rules the owner agreed on 2026-12-06. Each check runs against `onep-base`, at `THUMBNAIL_TOLERANCE=8`, with the scratchpad scripts of the split round.

- **A commit that changes only comments or docs gets no checks.** `build-aux/bench/comments-only.py <parent>` proves that it changes no code. Its build and `meson test` still run if it is the head.
- **At each step, the fast checks:** `meson test`; the default matrix cases; the crash checks.
- **The camera check** (6 runs with the order alternated, and 2 self runs) runs only at a step that changes the camera path or the pipeline. Here those are steps 1 and 3, and step 4 if the bound is built.
- **The hide check** (thumbs, mixed and pairs cards) runs only at a step that changes the library index, the hand-over into the collections, or the camera page's duplicates. Here that is step 4, and step 3 if the page's code changes beyond making the jobs.
- **The observers' record** runs at a step that changes reports, signals or the hand-over. Here that is step 4.
- **At the head, the full set:** the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, `formats-bad`, `formats-good` and `large-video` (plain and lazy), `videos` (plain and lazy), the 20 invariant cases, the crash checks, the bug runs, the observers' record, the camera check, the hide check, and the streamed checks (`SHOTWELL_LARGE_FILE_MB=1`: the matrix cases that import photos, and what each bench set imports).
- **If the head fails a check that a step did not run,** find the step by running that check on each step's build, and say so in the report.
- **Against `own-base` at the end:** the same 15 SAME and 8 DIFFERENT as at the end of the split round.

The report says which build each row is of.

## Definition of done for the whole round

1. Steps 1 to 5 are done, or stopped at an owner decision and said so (step 4 can stop at its numbers).
2. `meson test` passes, with the new tests.
3. Every check above passes where it runs, or its differences are the ones decided.
4. Not slower:
   - P8 at the end: 10 runs interleaved with the base, medians, each run started under the load gate (the 1-minute load under 5), with the load reported.
   - Then `real3k`, `raw600`, `rawjpeg600` and the lazy cases: 3 runs each, 8 for any case that is lower in 3, and 16 for `rawjpeg600` if it is still lower in 8. The median of `rawjpeg600` swings by about ±15% between runs, so give its mean as well, and a rank test for any case run 8 times or more.
   - If P8 is slower, find the step by building each step.
5. The structure is the measure: the read slot given back in one place; no setting read by a worker of the import; a camera's pairs found once; the hand-over list bounded, or its numbers given. The report gives the lines of product code (code, comment and blank lines, without tests, docs, `build-aux` and the benchmark-only code) against `onep-base`, and says why if the code lines rose.
6. A report, `docs/import-v2-one-place-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code and the comment density;
   - a plain list of what is not done or not checked.

## Order

Steps 1 to 5, in that order: the two small changes first, then the camera, then the hand-over, which needs its numbers before its design.

## Decisions that are the owner's, not yours

Decided already (the earlier rounds):
- No index of the library outlives an import. The camera page asks once per refresh, at most 5 a second.
- The two pacers of the main thread, the page's refresh limit, and the camera page's preview loader stay as they are.
- The duplicate rule is the hash alone. A later copy of a file that failed is a "File error".
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable.
- Files above 512 MB are streamed. Every write of the import fails with the `FileError` of its errno.
- The RAW developer is chosen once, in the worker.
- A commit that changes only comments or docs gets no checks (2026-12-05).

Decided for this round (2026-12-06):
- The four items: the read slot, the settings, the camera's pairs, the hand-over bound.
- A setting that names files in the library (the folder, the pattern, lowercase names) changed during an import takes effect at the next import: every file of one import is named by the same settings (step 2).
- `BatchImportJob` may get one new virtual method with a default (for example `get_paired_job()`, returning null) for step 3. The existing jobs are unchanged; the report names it.
- The check rules of "Checks": fast checks at each step, the full set at the head, and the camera, hide and observer checks only where their paths change.

Still the owner's during the round:
- **Any other change to what the import gives.**
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob` beyond the one method of step 3, or what a signal reports.
- **Whether to add the bound of step 4** if its numbers are small, and **a rise of the main thread's time at P8 or a lower files/s** that the runs show to be real.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- Disk I/O on the main thread (`has_master_file()`, `ImportManifest.add_result()`) and the main thread's time in `real3k`: a speed round of their own.
- The photo and video duplicate checks in another order; the fixed 2 GB budget; P15 (a known file is not read again).
- XXH3 in place of MD5 (fork-only, separate).

## How to work

As in the split round (`import-v2-split-goal.md`, "How to work"), and:
- Run the streamed matrix (`SHOTWELL_LARGE_FILE_MB=1`) at the head.
- Subagents run on Sonnet (`model: "sonnet"`).
