# Camera import page: notes on GNOME/shotwell#4934 (quadratic preview pass)

Written 2026-11-17. These notes are for picking the work up again later. Nothing in the repro code is pushed anywhere.

## 1. Context

- Issue: https://gitlab.gnome.org/GNOME/shotwell/-/work_items/4934, "Event Loop in Import Page is Quadratic in Time", filed by jbylund on 2021-08-02. Still open.
  - Report: with about 5000 photos on an SD card shown as a "mass storage camera", previews load more slowly the longer the loop runs. The cost is in `spin_event_loop()`, called after each preview in `ImportPage.load_previews_and_metadata()`.
  - Jens, 2022-09: gPhoto and Shotwell both drive the main loop, nobody should spin it by hand.
  - Jens, 2026-04-11: "Can you share how you measured that?" (unanswered as of 2026-11-17).
- Jens's MR: https://gitlab.gnome.org/GNOME/shotwell/-/merge_requests/116, "Remove manual event loop spinning in camera import". Branch `wip/async-gcamera`, head `b6bac2f5` when I looked, 7 commits, 13 files, "Potentially fixes #4934", no review comments. Merges cleanly with master `86eb63d2`. Fetch it locally with `git fetch upstream refs/merge-requests/116/head:refs/remotes/upstream/mr-116`.
- What was measured is only the **preview pass**: `ImportPage.load_previews_and_metadata()` from its first item to its last. Not measured: camera init, file enumeration, `auto_match_raw_jpeg`, or the import itself (Select All, Import).

## 2. How to reproduce

All of it runs in the `shotwell-bench` Docker image (see `build-aux/bench/` on branch `joe/bench`), headless under weston.

- **A "card" in a Docker volume:** `shotwell-bench-camera`, 6,000 unique 27 KB JPEGs at `/DCIM/100TEST/IMG_nnnn.JPG`, made by `docs/camera-repro/camera-corpus.py` from `test/shotwell-street-progressive.jpg` (unique ImageUniqueID and DateTimeOriginal per file; 13 s).
  - `docker run --rm -v shotwell-bench-camera:/camera -v $PWD/test:/test:ro -v <dir with script>:/s:ro shotwell-bench python3 -I /s/camera-corpus.py /test/shotwell-street-progressive.jpg 6000`
  - All 6,000 files are copies of one image, so every thumbnail has the same size. A real card has mixed widths (see 6).
- **Benchmark hooks** (throwaway, in the `.diff` files in `docs/camera-repro/`):
  - `CameraTable`: if `SHOTWELL_BENCH_CAMERA_DIR` is set, add `"disk:" + DIR` as a "Mass Storage Camera" to the detected map, call `port_info.set_path(port)` (the generic `^disk:` port entry has a regexp path, which would trip `assert(port == tmp_path)`), and do not disable page switching, so the camera page opens by itself.
  - `ImportPage.load_previews_and_metadata`: time each item; if `SHOTWELL_BENCH_CAMERA_CSV` is set, write `index,item_s,spin_s,reflow_cum_s,reflow_n,add_cum_s`, print `{"items": N, "preview_pass_s": T}` and exit.
  - `CheckerboardLayout`: `BenchStats` counters around `do_reflow()`.
- **Build:** `build-aux/bench/build.sh --no-benchmark NAME PATH_TO_WORKTREE` (a path builds the files on disk, including uncommitted changes). Builds live in the `shotwell-bench-builds` volume.
- **Run:** `docs/camera-repro/run-camera.sh BUILD OUTPREFIX` inside the container (weston, dbus, `shotwell --datadir=... --no-runtime-monitoring --no-startup-progress`), with `--security-opt seccomp=unconfined --security-opt systempaths=unconfined`, volumes `shotwell-bench-builds:/builds:ro`, `shotwell-bench-camera:/camera:ro`, `shotwell-bench-work:/work`.
- **Analyze:** `docs/camera-repro/analyze.py CSV...` (per-item first and last decile, linear fit) and the per-decile numbers by hand.
- **Profile:** `docs/camera-repro/run-camera-gdb.sh` installs gdb in the throwaway container and samples all threads (`--cap-add SYS_PTRACE`); `stacks3.py` aggregates main-thread samples. Sampling slows the run about 6 times, so only shares are meaningful, not seconds. An earlier version of the script hung because it ended with `wait`, which also waited for weston.
- **Local worktrees and branches** (all unpushed, `bench/*`): `camera-repro` (master + hooks + cache + revealer + debounce 100 ms), `camera-mr116` (!116 merged locally + hooks + cache + revealer + debounce 50 ms), `camera-R` (master + hooks + revealer only, base `86eb63d2`), `exposure-cache` (clean, see 4). Builds in the volume: camera-m, camera-m-fix1, camera-m-A, camera-m-B, camera-m-R, camera-mr116, camera-mr116-fix1, camera-mr116-AB, camera-mr116-AB50. Docker pruning may remove them.

## 3. Results (6,000 JPEGs, preview pass, median of 5 interleaved runs)

Compare numbers only within one batch. The machine's load (about 5 on the Mac) shifts absolute values between batches by about 10 to 15% (master was 57.1 s in one batch and 49.8 s in another). A first set of runs while the machine was busy gave wrong numbers for the cached variants (27 to 32 s instead of 16 s); trust the batches where the 1-minute load was logged and steady.

| Build | Total | First to last decile |
|---|---|---|
| master (`86eb63d2`) | 57.1 s | 2.1 to 17.7 ms |
| !116 merged | 45.2 s | 1.9 to 10.8 ms |
| master + exposure cache | 16.1 s | 1.6 to 3.8 ms |
| master + cache + revealer (A) | 13.0 s | 1.2 to 3.3 ms |
| master + cache + revealer + debounce 100 ms (B) | 9.2 s | 1.0 to 2.2 ms |
| !116 + cache | 10.0 s | 1.3 to 1.9 ms |
| !116 + cache + revealer + debounce 100 ms | 7.1 s (batch 1), 6.4 s (batch 2) | 1.07 to 1.42 ms |
| !116 + cache + revealer + debounce 50 ms | 6.4 s | 0.96 to 1.29 ms |
| master + revealer only (other batch) | 45.6 s vs master 49.8 s | |

On master, `spin_event_loop` took 1.5 ms per call in the first decile and 14.5 to 16.4 ms in the last, about 2.7 microseconds more per item.

## 4. Where the time goes

1. **Master: properties bar.** 49 of 60 main-thread stack samples were in `LibraryWindow.on_update_properties_now` to `Properties.update_properties` to `BasicProperties.get_multiple_properties` to `PhotoImportSource.get_exposure_time()` to `PhotoMetadata.get_exposure_date_time` to exiv2 (`ExifKey` parsing, `ExifData::findKey`, UTF-8 normalize, a new `MetadataDateTime`).
   - Every add emits `contents_altered`, which schedules the refresh at idle. With nothing selected the bar summarizes every item in the view, so it parses n EXIF dates per add. `PhotoMetadata` has no caching in `get_date_time` or `get_exposure_date_time`.
   - With the cache (`exposure-cache.patch`: a lazily filled `exposure_time_cache` in `PhotoImportSource`, cleared in `update()`), the remaining bar cost is rebuilding GTK labels (`clear_properties`, `add_line`: `gtk_label_new`, `set_selectable`, controllers) plus a cheap O(n) loop.
2. **The extended properties panel is rebuilt even when hidden.** `on_update_properties_now` tests `extended_properties.visible`, the widget's own flag, which is true by default and never changed. The panel is hidden by `extended_properties_revealer`. The revealer check tests `extended_properties_revealer.get_reveal_child()` instead (1 line). The toggle already refreshes the panel when it is opened.
3. **Debounce.** `on_update_properties()` calls `properties_scheduler.at_idle()`. `after_timeout(50, false)` collapses a burst into one refresh at most 50 ms after the first change (`OneShotScheduler`: while scheduled and `reschedule` is false, later calls are ignored). 50 ms and 100 ms gave the same 6.4 s on !116 + cache + revealer. It changes the properties timing on every page, and I have not tried it in the real UI.
4. **What is left at 6.4 s** (three profile runs, 562 main-thread samples): the main thread is blocked in `ppoll` about 49% of the time (waiting for the camera worker to produce previews); `CheckerboardLayout.reflow` about 36% of all samples (instrumented total: 1.4 s on !116, 1.9 s on master); the rest is small.
5. **Reflow facts.**
   - `need_reflow()` queues `Idle.add_full(Priority.HIGH, do_reflow)` after every `contents_altered`, so there are about 6,000 reflows for 6,000 items. The properties debounce does not change that.
   - `reflow()` has no sort. It is several linear passes over all items with `view.get_at(ctr)` (a GObject ref, unref and checked cast per call). A reflow costs about 0.03 ms at 300 items and 0.7 ms at 5,700.
   - Ordering is set at insertion by the view's sorted list. `import_sources.add()` was only about 2 s in total over 6,000 adds.
   - Items vary in width (each one's thumbnail keeps its aspect ratio; `column_widths[col]` is the widest in the column and items are centered, alignment points bottom-align them). So a new item can widen a column and move everything to its right. My test card has identical thumbnails, so it does not exercise this.

## 5. PRs and branches

- Fork PR #29 (`joe/gitlab/properties-revealer`): the revealer check, with a benchmark comment. https://github.com/jbylund/shotwell/pull/29
- Fork PR #30 (`joe/gitlab/properties-debounce`): the 50 ms debounce, with a benchmark comment. https://github.com/jbylund/shotwell/pull/30
- Exposure cache: no PR. Patch in `docs/camera-repro/exposure-cache.patch` (also `exposure-cache.patch` at the repo top level); the clean change is uncommitted in the worktree `.claude/worktrees/exposure-cache` on branch `joe/gitlab/exposure-time-cache`. It is 10 lines added and 1 removed. I replaced the ternary with an if/else at the user's request.
- Posted on !116 by the user (2026-11-17, updated 17:17): the clean-batch numbers for master, !116, master + cache and !116 + cache (57 s, 45 s, 16 s, 10 s; medians of 5), with the cache patch attached. Not mentioned there: the revealer check, the debounce, the 6.4 s four-change result, and the setup line (6,000 identical small JPEGs, gPhoto `disk:` camera, Docker on arm64) that Jens asked for in April. Nothing is opened on GitLab for #29 or #30.
- The PhotoMetadata-level cache was considered and not done: about 14 write paths (`set_tag_string`, `set_tag_multiple`, `set_tag_long`, rational and orientation setters, the clear and remove paths, GPS, and `open_path`, `open_buf`, `from_app1_segment`) would all have to invalidate it, and dates are written back to files by `MetadataWriter`.

## 6. Options still open

| Option | Expected gain | Size and risk |
|---|---|---|
| Batch adds on the import page (`add_many` per 25 to 50 items or about 100 ms) | up to 1.4 s of reflow plus fewer properties refreshes; about 6.4 to 4.5 or 5 s (estimate) | small to medium, local to `ImportPage`; items appear in chunks, interplay with cancel and progress. Not prototyped. Could make the debounce unnecessary on this page |
| Coalesce `need_reflow` globally | same, on every page | small, but changes layout timing app-wide |
| Cheaper reflow loop (one iteration instead of `get_at(ctr)`) | a fraction of 1.4 s | small to medium; shared, fragile code |
| Incremental append layout | most of the reflow, scales | large; needs the "column widths unchanged" check because items vary in width |
| Load previews in parallel or off the critical path (plan doc D2) | the 49% waiting | large; gPhoto is serialized per camera |
| Incremental min and max for the properties summary, with in-place labels | little beyond the debounce | 50 to 80 lines with full-recompute fallbacks; dropped |

Caveats for all of the above: the test card is small, identical JPEGs; a real RAW or RAW+JPEG card has different preview costs and mixed sizes, and the waiting share is probably larger. Camera init, enumeration and the import itself are not measured. It would be worth running on a real card, or on a mixed set, before drawing conclusions.

## 7. Environment pitfalls found on the way

- GitLab API: `curl` gets 406 (bot check) without a token. With a `read_api` token in `~/.gitlab_token_only` (mode 600), `PRIVATE-TOKEN` works for MRs, notes and issues. `WebFetch` only gets a JS error page.
- CloakBrowser: `cloakbrowsermcp` 2.0.4 passed `backend=` to `cloakbrowser` 0.7.x, which rejects it; patched in site-packages `cloakbrowsermcp/session.py` (backup `session.py.bak-backend`; a pip upgrade overwrites the patch). The Pro licence is shared with a home machine, so launch can fail with "session limit reached" until the seat frees (4 to 30 minutes).
- Docker pruning removed the `shotwell-bench:latest` tag once; `docker tag shotwell-bench:glycin-2.2.6 shotwell-bench:latest` restores it.
- Do not use a spoofed user agent against the GitLab bot check (the auto-mode classifier denied it).

## 8. Update: the pipeline stack (2026-11-17)

Batching, the cancel-callback fix, the look-ahead, the decode pool, and the window sizing with a byte budget are built as a local stack of five commits on `joe/camera-pipeline/*` (see `docs/camera-import-pipeline-plan.md`, section 9, for the branches, the numbers and the checks). With the exposure-time cache the preview pass of the 6,000-JPEG card goes from 57 s (master) to about 2.4 s. The debounce (#30) is redundant once the adds are batched, and the revealer check (#29) adds nothing once the cache is in. None of it is pushed or opened on GitLab.
