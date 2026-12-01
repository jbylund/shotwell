# Evidence for fork PRs #13 and #14 on upstream master b4963d49 (2026-11-27)

Question: can #13 (`joe/import-perf/04-develop-without-photo`, 0cd47d81, "Let RAW development run without a Photo") and #14 (`joe/import-perf/05-develop-in-worker`, ba08b1cf, "Develop RAW files in the import worker") be proposed upstream, on top of the current master? Both were rebased onto `b4963d49` on 2026-11-27 (no conflicts).

Summary:

| Check | #13 | #14 |
|---|---|---|
| `meson test` (Docker) | pass (5 of 5; includes its own `raw-developer-test`, 7 cases) | pass (5 of 5) |
| Import of the 99-shot set, default developer CAMERA / EMBEDDED: rows, library files, thumbnails identical to master | **pass** (0 differences, both developers) | **fail**: 3 thumbnails differ (one RAW+JPEG pair, first photo); see finding 1 |
| Same, default developer SHOTWELL | **pass** (only the known libraw RAF non-determinism, same as two master runs) | **fail**: the RAF non-determinism plus 84 pair thumbnails differ (28 of 36 pairs); see finding 1 |
| Worker develops with a different developer than the main thread | not applicable | **mostly pass**: no files left behind when the worker made SHOTWELL developments; 18 `_DNG_embedded.jpg` files stay when the default is SHOTWELL and the worker made EMBEDDED/CAMERA ones; see finding 2 |
| Cancel at several points | not applicable | **pass** by the invariants below, with a pre-existing leak that master has too; see finding 3 |
| Timing against current master | **not measured** (the Mac never became quiet) | **not measured**; single indicative runs only |

## Findings

1. **#14 changes the final thumbnails of RAW+JPEG pairs, so "thumbnails are unchanged / byte-identical" in its description is not true.** Two independent writers produce the thumbnails of a pair and the last write wins: `ThumbnailWriterJob` writes the thumbnails that the import worker made from the RAW file's embedded preview (`prepare_for_import()`), and `LibraryPhoto.generate_thumbnails()` (a `OneShotScheduler`, `Priority.LOW` idle, [Photo.vala](../../src/Photo.vala) `generate_thumbnails`) regenerates them from the current development after the camera JPEG is attached and after `set_raw_developer()`. Master always has the same winner (the camera JPEG with CAMERA and EMBEDDED, the SHOTWELL development with SHOTWELL): identical in all 6 CAMERA runs of master (2 in the matrix, 4 repeats), in both EMBEDDED runs, and in both SHOTWELL runs except for the RAF files. #14 moves work into the worker, which changes when the writer job runs, and the other writer wins:
   - CAMERA default: the first pair (`c00001_Olympus_E-M1MarkIII.ORF`) has the RAW embedded thumbnail (sha256 8b059659, 34,816 bytes at 512 px) instead of the camera JPEG one (e62f9e9f, 37,562 bytes) in 4 of 5 runs of #14 (the matrix run and 4 repeats; repeat 2 matched) and in the one EMBEDDED run of #14, so 5 of 6 runs; in 0 of 7 CAMERA runs of master or #13 (6 + 1) and 0 of 3 EMBEDDED runs of master or #13. Only c00001 differs; the other 35 pairs match.
   - SHOTWELL default: 28 of 36 pairs (Olympus ORF, Nikon NEF, Canon CR2) have a different thumbnail than master. Master's pair thumbnail is made from the SHOTWELL development (for example Canon c00003, 512 px: 82,351 bytes, d5cc8fbc); #14's is another image (95,465 bytes, ded1dae0). `library_photo_generate_thumbnails` is called 36 times in both builds, so the work is done, only the order of the writes differs. I did not identify the third source with certainty (the RAW embedded preview is the likely one).
   - This is the race that #19 (`08-pair-thumbnails-in-worker`, thumbnails of a pair made once in the worker, `notify=false` for the attached JPEG) removes. It exists in master, where the outcome only happens to be stable. Options for #14: say so in the description (the pair thumbnail may be made from the embedded preview instead of the JPEG until #19), or order the writes.
   - Non-pair photos are identical in every mode.
2. **Leftover development files when the worker's developer differs from the main thread's** (hook `SHOTWELL_BENCH_WORKER_DEVELOPER`, not in any branch). Default CAMERA or EMBEDDED with a SHOTWELL worker: the library has the same 198 files as master, the worker's SHOTWELL developments are deleted (pass; only finding 1's pair thumbnails differ). Default SHOTWELL with an EMBEDDED or CAMERA worker: 252 library files against 234 in master; the 18 extra files are `*_DNG_embedded.jpg` / `*_dng_embedded.jpg` (Apple iPhone 12 Pro and Google Pixel 7 Pro DNGs) that no database row refers to. This case only happens when the default developer is changed during the import or attaching the camera JPEG fails.
3. **Pre-existing in master: 18 unreferenced `*_DNG_embedded.jpg` files in every plain import with default CAMERA or EMBEDDED** (`orphan-baseline.txt`: master, #13 and #14 all have `orphan_files: 18`, same names; 0 with SHOTWELL). So finding 2's 18 files are the same leak, not a new one, and a cancelled import leaves the same kind of file in master. Worth its own issue; not caused by #13 or #14.
4. **Cancel**: with `SHOTWELL_BENCH_CANCEL_AFTER_MS` (bench-only hook), master and #14 were cancelled at 4, 5, 6, 7, 8 s (EMBEDDED) and 5, 8, 10, 15, 25, 40 s (SHOTWELL); cancels at 1.5 s and 3 s hit before the import had made any table and are not informative. In every run of #14: no photo row without its file, no development file without a database row (`dev_file_no_row`) except the same `_DNG_embedded` set master leaves, and in SHOTWELL mode 0 development files without a row (master: 0). Both builds leave copied master files without a row after a cancel (master 50 to 56 files at the earliest points, #14 24 to 42), and rows of developments whose photo row was not written: the same pattern in master, not new. Table in "Cancel results".

## Method

Builds (Docker bench image `shotwell-bench`, glycin 2.2.6, arm64, 18 CPUs, `build-aux/bench/build.sh --test --overlay joe/bench NAME REF`; the benchmark overlay is `joe/bench` 58b8ff83):

| Name | REF |
|---|---|
| `d-master` | `b4963d49` (upstream master) |
| `d-13` | `joe/import-perf/04-develop-without-photo` (0cd47d81) |
| `d-14` | `joe/import-perf/05-develop-in-worker` (ba08b1cf) |
| `d-14h` | #14 merged with `joe/bench` plus two bench-only hooks (local branch `tmp/d-hooks14`, not pushed): `SHOTWELL_BENCH_WORKER_DEVELOPER` makes the worker develop with another developer than the main thread's default; `SHOTWELL_BENCH_CANCEL_AFTER_MS` calls `BatchImport.user_halt()` after N ms |
| `d-masterh` | master merged with `joe/bench` plus the cancel hook (`tmp/d-hooksM`, not pushed) |

Equivalence: `equiv-matrix.sh` imports the default set `s1-n99` (99 shots, 135 files, 2.4 GB, 36 RAW+JPEG pairs; NEF, CR2, CR3, ORF, RAF, DNG, RW2, ARW; one preview under 1024 px and one TIFF preview among them) unthrottled with `--keep` and default developer CAMERA, EMBEDDED and SHOTWELL, for master (twice, to measure the non-determinism of one build), #13 and #14, then `equiv.py` compares rows (without ids and times), developments, events, tags, the bytes of every library file and every thumbnail. Results: `equiv-results/equiv.txt`, `summary.txt`, the run directories are kept in the `shotwell-bench-work` volume (`equiv-results/kept.txt`). Master against master in SHOTWELL mode differs in 27 items, all the 9 Fujifilm X-T3 RAF files (their SHOTWELL development, its backing row and library file; libraw's X-Trans demosaic is not deterministic), 0 in CAMERA and EMBEDDED. `thumbhash.py` prints the thumbnail hashes of one photo for several runs, `repeat/` is the 4 + 4 repeats of CAMERA runs for master and #14, `orphan-check.py` and `cancel-classify.py` check a kept run directory.

Commands (from the `bench-5-glycin` worktree; the builds first, for example `build-aux/bench/build.sh --test --overlay joe/bench d-14 joe/import-perf/05-develop-in-worker`):

```
docs/pr13-pr14-evidence/equiv-matrix.sh docs/pr13-pr14-evidence/equiv-results
docs/pr13-pr14-evidence/hook-tests.sh   docs/pr13-pr14-evidence/hook-results
docs/pr13-pr14-evidence/timing-matrix.sh docs/pr13-pr14-evidence/timing-results   # waits until the Mac is quiet
python3 -I docs/pr13-pr14-evidence/timing-summary.py docs/pr13-pr14-evidence/timing-results/json
```

`run-env.sh` is a generated copy of `build-aux/bench/run.sh` with an `--env NAME=VALUE` option (`make-run-env.py`), used for the hooks. The scripts need bash 3.2 (macOS).

### Equivalence results

| Default developer | master vs master (2 runs) | master vs #13 | master vs #14 |
|---|---|---|---|
| CAMERA | 0 differences | 0 | 3 (thumbnails of c00001, 128/360/512 px) |
| EMBEDDED | 0 | 0 | 3 (same photo) |
| SHOTWELL | 27 (9 RAF x 3) | 25 (RAF only) | 111 (RAF 27 + 84 thumbnails of 28 pairs) |

All three runs also have identical counts (99 photos, 81 backing rows with CAMERA and EMBEDDED, 135 with SHOTWELL; library files 198/198/234). `nondeterministic` (the primary photo of an event) differs between any two runs of one build and is not counted.

### Wrong developer in the worker (d-14h, default developer / worker developer, compared with master's run of the default developer)

| Default / worker | library files (master / #14) | Differences |
|---|---|---|
| CAMERA / SHOTWELL | 198 / 198 | 38 pair thumbnails (finding 1), nothing else |
| EMBEDDED / SHOTWELL | 198 / 198 | 39 pair thumbnails, nothing else |
| SHOTWELL / EMBEDDED | 234 / 252 | RAF non-determinism, 18 extra `_DNG_embedded.jpg` files |
| SHOTWELL / CAMERA | 234 / 252 | same |

`hook-results/wrongdev-equiv.txt` has the output, `hook-results/orphan.txt` the orphan check.

### Cancel results (kept run directories, `cancel-classify.py`; `dev_file_no_row` = development files that no BackingPhotoTable row refers to)

EMBEDDED default (baseline leak: the `_DNG_embedded` files, finding 3):

| Cancel at | master photos / backing / dev_file_no_row | #14 photos / backing / dev_file_no_row |
|---|---|---|
| 4 s | 0 / 28 / 6 | 5 / 17 / 14 |
| 5 s | 32 / 70 / 14 | 83 / 70 / 18 |
| 6 s | 24 / 59 / 12 | 84 / 70 / 18 |
| 7 s | 28 / 60 / 12 | 82 / 70 / 18 |
| 8 s | 84 / 70 / 14 | 99 / 81 / 18 (finished before the cancel) |

All the unreferenced development files are `*_DNG_embedded.jpg`, as in master. SHOTWELL default: `dev_file_no_row` is 0 for master and #14 at 5, 8, 10, 15, 25 and 40 s (master has 43 to 113 backing rows, 0 to 32 photo rows and 50 to 56 copied masters without a row at these points; #14 has finished all 99 photos by the 15 s cancel). No run has a photo row without its file.

## Timing: not measured

`timing-matrix.sh` waits for a quiet Mac (1-minute load average under 2.5 for 5 samples in a row, one per minute) and gives up after 75 minutes. The load stayed between 2.4 and 7 for the whole wait (the Docker VM process plus about ten idle containers of other projects, Firefox, Cursor), so no measurement was made, as agreed. `timing-results/wait.log` has the samples. To get the numbers, close the other containers or wait for a quiet period and run the matrix (about 15 minutes: unthrottled x3, 250 MB/s x2, 40 MB/s x2 per build, interleaved).

Indicative only (`indicative-table.md`): the single unthrottled runs of the equivalence matrix, under a load of about 3 to 7. Do not quote these as measurements.

| Developer | Build | Wall (s) | CPU (s) | Longest stall (s) | Stalls >20 ms total (s) | First photo (s) |
|---|---|---|---|---|---|---|
| CAMERA | master (2 runs) | 13.0, 12.9 | 21.4, 21.2 | 3.03, 2.74 | 7.10, 7.09 | 7.0, 7.1 |
| CAMERA | #13 | 13.0 | 22.2 | 2.80 | 7.27 | 7.2 |
| CAMERA | #14 | 9.7 | 22.7 | 2.49 | 4.08 | 4.2 |
| EMBEDDED | master (2 runs) | 13.2, 13.0 | 23.1, 23.5 | 2.83, 2.74 | 7.49, 7.22 | 7.4, 7.1 |
| EMBEDDED | #13 | 14.1 | 28.9 | 3.27 | 8.30 | 8.1 |
| EMBEDDED | #14 | 10.7 | 32.6 | 2.03 | 4.97 | 4.8 |
| SHOTWELL | master (2 runs) | 65.8, 73.1 | 147.5, 153.9 | 28.97, 34.61 | 60.06, 67.34 | 51.3, 58.8 |
| SHOTWELL | #13 | 65.7 | 141.2 | 31.66 | 59.94 | 49.9 |
| SHOTWELL | #14 | 17.6 | 173.4 | 2.47 | 10.19 | 8.9 |

Read with care, one run each under load: #13 looks neutral with CAMERA (13.0 s against 12.9 and 13.0 s) and SHOTWELL (65.7 s against 65.8 and 73.1 s), but its EMBEDDED run is 14.1 s and 28.9 s of CPU against 13.0 to 13.2 s and 23.1 to 23.5 s for master. One run cannot tell whether that is noise; the two master runs agree within 2 % on CPU, so it needs the repeat before #13 is called neutral. #14 is a clear win with the SHOTWELL developer (wall 66 to 73 s down to 17.6 s, longest stall 29 to 35 s down to 2.5 s, first photo 51 to 59 s down to 8.9 s) and with CAMERA and EMBEDDED (wall -25 % and -18 %, stalled main thread -42 % and -32 %, first photo about -40 %). CPU is not lower with #14 (22.7 against 21.2 to 21.4 s with CAMERA, 32.6 against 23.1 to 23.5 s with EMBEDDED, 173 against 148 to 154 s with SHOTWELL); the work moves to the workers. This matches the old table's "vs parent" column in sign (wall down, stalls down, CPU about equal or higher), but needs the proper repeat.

## Not verified

- Timings with medians and spread (above). No throttled run (250 MB/s, 40 MB/s) was made at all; the claim "no gain on a slow card" in the old table is untested on this base.
- The identical-output check used one corpus (`s1-n99`) and one run per build and developer; the per-format sets (`s1-n9-*`), the corrupt-JPEG set and `s1-n99-pairs` were not run.
- The third source of #14's SHOTWELL pair thumbnails (finding 1) is inferred, not proved (no trace of the writes).
- The cancel hook fires from a timer in the benchmark driver (`user_halt()`), not from the real Cancel button; early cancels (before the import has started) were not informative; a cancel while a worker is inside libraw was not targeted.
- No x86 run, no real camera card, no run with the GUI preferences changed during the import (the wrong-developer case is simulated with a hook).
- #15, #16 and #19 were not re-checked.
- Branch `tmp/d-hooks14`, `tmp/d-hooksM` and the temporary worktrees are local only; delete them with `git branch -D tmp/d-hooks14 tmp/d-hooksM` and `git worktree remove` when done.

## Replacement text for the PR descriptions (drafts, not applied)

### #13, Tests section (add before the `---` line, after the last paragraph)

> ### Tests
>
> `test/raw-developer/RawDeveloper-Test.vala` (7 cases, run by `meson test`) tests `RawDeveloper.develop()` with a stub for the master file's reader: EMBEDDED with a JPEG preview, with a preview that is not a JPEG and without a preview; SHOTWELL with success, with a metadata failure (the image is still returned) and with a decode failure; and CAMERA.
>
> The rest is a refactor, so I compared a headless import of 99 raw shots (135 files, 36 RAW+JPEG pairs; NEF, CR2, CR3, ORF, RAF, DNG, RW2, ARW) with this change against master (b4963d49), once for each default developer (CAMERA, EMBEDDED, SHOTWELL). The PhotoTable and BackingPhotoTable rows, the developments, the bytes of every library file and every thumbnail are identical, except for the SHOTWELL development of the Fujifilm RAF files, which differs between two imports with master too (libraw's X-Trans demosaic is not deterministic).

(The sentence "each default developer ... identical" holds for #13 alone: 0 differences with CAMERA and EMBEDDED, and 25 RAF-only differences with SHOTWELL against 27 for two runs of master.)

### #14, replace the "Tested with" paragraph of the description's last section and the Benchmark section

> Tested with a headless import of 99 raw shots (135 files, 36 RAW+JPEG pairs) against master, for each default developer. With CAMERA and EMBEDDED the rows, files and thumbnails are identical, with one exception: the thumbnails of a RAW+JPEG pair. A pair has two writers: the import worker's thumbnails (made from the RAW file's embedded preview) and `LibraryPhoto.generate_thumbnails()` (made from the current development after the camera JPEG is attached). Both write the same cache files and the last write wins. With master the outcome is always the same; with this change the worker's version wins for the first pair in most runs (CAMERA default), and for most pairs when the default is SHOTWELL, so those thumbnails come from the embedded preview instead of the camera JPEG or the SHOTWELL development. All other photos and all other files are identical. The SHOTWELL development of the RAF files differs between two runs of master too. A later change in this series (thumbnails of a pair made once, in the worker) removes the second writer.
>
> Also tested: a worker that develops with another developer than the default one (the main thread develops and deletes the worker's files; no file is left, except 18 DNG `_embedded.jpg` files that master also leaves behind for the default developers CAMERA and EMBEDDED), and cancelling at several points during the import (no photo without its file, no development file without a database row, other than those DNG files).

For the benchmark section, replace the table only after `timing-matrix.sh` has run on a quiet machine, with the same columns as the old table but with "master" = b4963d49 and without the "main" column of before !120 to !123:

> |  | master | this PR |
> |---|---|---|
> | Wall, no cap | ... | ... |
> | ... | | |

and say "Mean of 3 runs (no cap), 2 runs (250 MB/s) and 1 run... in Docker on an 18-CPU arm64 Mac" only if that is what was run. Until then the old table must not be quoted: its "main" column is from before !120 to !123 and its "vs main" figures include their gains. The single indicative runs above suggest, for CAMERA, a wall time of 9.7 s against 12.9 to 13.0 s and, for SHOTWELL, 17.6 s against 65.8 to 73.1 s, but they are one run each under load.
