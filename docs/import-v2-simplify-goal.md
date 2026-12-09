# Goal: make the v2 import simpler to reason about

For the engineer (or agent) who does this round of work on the v2 import. Read this first. It says what the work is, what "done" means for each part, the order, and the decisions that are not yours. The background is the review on fork PR #70 ("Ways to reduce the architectural complexity of the v2 import"), `import-v2-report.md` (where v2 stands, its structure rules and what is not met) and `import-pipeline-design.md` (the properties P1 to P18 and, in section 7, what an import must not change).

## The goal, in one paragraph

The logic of the v2 import is simpler than upstream's: one data flow, one record per file, and an outcome for every file in file order. Its machinery is more complex than it needs to be: a concurrency layer of its own next to Shotwell's `Workers`/`BackgroundJob`, a hand-off thread with a mutex between the pipeline and the main loop, a rule about type registration that applies to the whole process and that nothing enforces, exceptions to "bytes in, analysis out", and more tuning knobs than measurements support. This round removes that machinery or makes it enforceable, **without changing what an import does or making it slower**. Line count is not the measure. The measure is the checks in "Definition of done": the threads and locks that are gone, the rules that a test enforces, the exceptions that are removed, and the reads that are no longer done.

## Where it starts

- Branch `joe/import-v2-simplify`, worktree `~/scratch/shotwell-simplify`, made from `joe/composite-v2` at `a2caf844` (fork PR #70, the branch the owner runs). The import code is the code of #64. The changes of this round touch the import, the camera job and the readers, so that they can later be put onto `joe/import-v2` for #64 as well. Keep each commit to one item, so that it can be moved alone.
- Baseline build: `simp-base` in the volume `shotwell-bench-builds` (this branch before any change; built with `shotwell-bench:p8`, `meson test` 21 of 21 passed on 2026-12-02).

## The items

Each item has what to change and what "done" means. "Done" is a check (a grep, a test, a count or a run), not an argument.

### 1. The pipeline gives its outcomes to the main loop itself

Now: `BatchImport.start_import()` starts an `import-collect` thread. The thread takes the outcomes with `take_outcome()` and puts them in `pending_outcomes` under `pending_mutex`/`pending_cond`. It keeps at most `MAX_PENDING_OUTCOMES` and adds an `Idle` source that `drain_outcomes()` empties for up to `OUTCOME_TICK_BUDGET_MSEC` at a time.

Change: `ImportPipeline` gives its outcomes on a `MainContext`, through a source that it adds when the next outcome in order is available. The bound on the outcomes that wait is the window of the `ReorderBuffer` (the workers block in `put()`), not a second list. `take_outcome()` stays for the tests and for callers that block.

Done when:
- `BatchImport.vala` has no `Thread`, `Mutex`, `Cond` or `AtomicInt` (grep: 0), and `collect_outcomes`, `pending_outcomes` and `MAX_PENDING_OUTCOMES` are deleted.
- The pipeline's test executable has a test that the outcomes come on the main context in file order, and a test that a slow consumer holds at most the window.
- The main thread's time per file (the benchmark's main-thread counters) is not higher on `real3k` and on the P8 case at 100,000 photos.

### 2. The type registration rule is enforced

Now: `TypeRegistration.register_types_used_by_threads()` registers 27 classes at the start of `main()` (commit `a2caf844`), because two threads that register a class with no base class at the same moment can get the same type id and hang. If a new class breaks the rule, the result is an intermittent hang, not an error.

Change: one of these two. Prefer the first if it is small.
- (a) A check that fails when a class with no base class is registered on a thread that is not the main thread, during an import or start-up. It runs in every matrix case and in the invariants cases. A `-Dbenchmark` build or a test-only hook is acceptable; the check must not cost anything in a normal build.
- (b) Remove the reason for the rule: the classes that threads use are not fundamental types (they derive from `Object`, or are `[Compact]` where that is safe), and a test shows that a thread can use them first.

Done when:
- Removing one entry from the list (or adding a new fundamental class used by a worker) makes the check or test fail. Show this once and write it down.
- The equivalence matrix and the invariants run with the check on and pass.

### 3. The other readers of a photo use the bytes path

Now: the import reads a photo from its bytes (`FileFacts`, `PhotoAnalyzer`). Re-import (`Photo.update` and its callers), the regeneration of thumbnails, and the metadata writer still read through the sniffers and readers on the file. So the sniffers have a file mode and a bytes mode.

Change: each of these reads through `BufferedFileReader`/`FileFacts` and an analyzer (or the same function the analyzer uses), or the reason it cannot is written down. If no caller of the file mode of the sniffers is left, delete it.

Done when:
- For each of re-import, thumbnail regeneration and the metadata writer: it uses the bytes path, or the reason is in the final report.
- The callers of the file mode of the sniffers are listed (grep), and the mode is deleted if the list is empty.
- New tests, because the import's matrix does not cover these paths: for re-import and for regeneration, the rows and the thumbnails are the same as from `simp-base` (the `equiv.py` comparison on a library that both builds re-import or regenerate). For the metadata writer, the bytes written into the file are the same as from `simp-base`.

This is the largest item and it reaches outside the import. Do it after items 1, 2, 4, 5, 7 and 8. Before you start it, write down how big it is (the call sites and the tests needed). If it is more than a few days of work, stop and ask the owner whether it goes on this branch or on its own.

### 4. No exceptions to "bytes in, analysis out"

Now: two cases do not follow the rule.
- The analyzer reads the camera JPEG of a RAW+JPEG pair from disk through `BufferedFileReader`, instead of receiving bytes that the pipeline's readers read.
- A video is made ready by `VideoReader.prepare_for_import()` inside `write()`. The video is read twice: once for its hash, then by the metadata helper.

Change: the pair's JPEG comes through the readers as bytes (the item carries the associated path; the reader reads both and the `ByteBudget` counts both). Videos get an analyzer that works from what the reader has, or the reason that GStreamer cannot work from those bytes is written down, with a measurement of the second read.

Done when:
- `PhotoAnalyzer.vala` and the stages' `analyze()` open no file (grep for `BufferedFileReader`, `File.new_for_path`, `read(`, `open`: 0 in the analyzer).
- `rchar` of the process for `rawjpeg600` is not higher than at `simp-base` (report both).
- Videos: read once, or the second read is measured and its reason is in the report.

### 5. Only the tuning knobs that measurements support

Now: the read threads (`SHOTWELL_HASH_THREADS`, 4), the workers (`SHOTWELL_IMPORT_WORKERS`, CPUs × 3/2), the byte budget (`SHOTWELL_HASH_AHEAD_MB`, 2 GB), `MAX_PENDING_OUTCOMES` (256), `OUTCOME_TICK_BUDGET_MSEC` (10) and the window and queue sizes inside the pipeline are set separately.

Change: for each, keep it with the measurement that supports it, derive it from another, or delete it. After item 1, `MAX_PENDING_OUTCOMES` has no reason to exist. The environment overrides are for the benchmark and the matrix. Read them only in `-Dbenchmark` builds, unless you write down a reason to keep one in a normal build.

Done when: each knob that remains has a line in the final report with its value, the reason for it, and the measurement. The matrix's thread cases (1/1 and 8/32) still pass.

### 6. The concurrency model is written down

Change: one comment block at the top of `ImportPipeline.vala`. It says which thread owns what (dispatcher, readers, workers, the main context), what may run on a worker, what `write()` may touch and what it must undo, how cancel works, and how the pipeline differs from `Workers`/`BackgroundJob`. Bring section 5 of `import-pipeline-design.md` in line with what exists, or mark it as out of date and point to the comment.

Done when: the comment describes the code as it is after items 1 to 8 (write it last), and a reviewer who has not seen the pipeline can answer from it alone: "may `write()` call into the library?" and "what happens to a file that is written and then refused?".

### 7. Only items that need the ordered step get it

Now: `start_import()` wraps every request as `ImportItem.lazy(request.prepare)`, so the dispatcher calls `prepare()` one at a time, in order, for every file. Only a camera needs that, because it can give one file at a time. For a folder import, `FileImportJob.prepare()` returns the file that it already has.

Change: a request whose file is already there becomes a plain `ImportItem` with its path. Only a job that has to make its file (the camera, the benchmark's `LazyCopyJob`) becomes a lazy item. The pipeline's contract says that lazy items are prepared in order on the dispatcher and that plain items are not. A source that can prepare in parallel can be added later without a change to the pipeline: say in the item 6 comment how that would be done.

Done when: a folder import makes no lazy items (a counter or a log line in the benchmark build), and the `SHOTWELL_BENCHMARK_LAZY_JOBS=1` cases of the matrix pass. Speed is not expected to change: report it, but it is not the reason for the item.

### 8. A camera file is downloaded into memory

Now: `CameraImportJob.prepare()` downloads each file with `save_image()` into a file in the library (`CameraFile.create_from_fd`), and a reader of the pipeline then reads that file back. A camera import writes each byte and reads it again, which breaks "each byte once" (the read usually comes from the page cache, but not always).

Change: `prepare()` downloads into memory with `GPhoto.load_file_into_buffer()` (it already does that for the previews), for the file and for its associated file. The item carries the bytes; the reader does not read them, and the `ByteBudget` counts them (take the hold before the download, from the size that the camera listing gives). The worker writes the copy into the library from the bytes, as it does for a folder import, inside the `LibraryMonitor` blacklist that `prepare()` now puts around the download. Change `LazyCopyJob` the same way, so that the matrix's stand-in is still like the camera.

Done when:
- The `SHOTWELL_BENCHMARK_LAZY_JOBS=1` cases pass, and their `rchar` is the size of the source files once (report it against `simp-base`).
- A real camera import runs on the gPhoto `disk:` camera in the bench container (`docs/camera-repro/`; the hooks are a patch, `cam2-hooks-b4963d49.patch`, that has to be brought onto this branch first). The library is the same as from `simp-base` (`equiv.py`), and the import is not slower. If the hooks cannot be brought over in reasonable time, say so: the camera then stays unchecked except through the stand-in.
- A cancel during the download leaves no partial file (the invariants check).

## Definition of done for the whole round

1. Every item above is done, or stopped at an owner decision and said so.
2. `meson test` passes (`build.sh --test`), with the new tests of items 1, 2, 3 and 8.
3. `equiv-matrix.sh --baseline simp-base NAME` says SAME for every default case, and `equiv-matrix.sh --invariants NAME` passes. Use the same thumbnail tolerance as before (`THUMBNAIL_TOLERANCE=8`). Do not widen it.
4. Not slower: `real3k`, `raw600` and `rawjpeg600` interleaved with `simp-base`, 3 runs or more, medians, on a machine whose load you report (`docker ps` first). A change that is slower by more than the noise is not kept unless the owner agrees.
5. The structure rules of `import-v2-report.md` are re-checked. Rule 4 ("`BatchImport.vala` is the commit and the reports", not met because of the collector thread) is met after item 1.
6. A final report in `docs/import-v2-simplify-report.md`: for each item, what changed, the check that shows it, and the numbers. Give the net lines of non-test code for the record (`git diff --shortstat a2caf844..HEAD -- src vapi`); they are not a gate.

## Order

2 first, so that every later step runs with the check on. Then 1, 7, 8, 4 and 5. Then 3, after the size check in its section. Then 6. One item per commit (or a short series per item), each building, passing the tests and passing the matrix.

## Seen while writing this, and not in the goal

- After the commit, thumbnails are still written by a `ThumbnailWriterJob` on `Workers`, with completion and cancel callbacks on the main thread. The reason is that the file name of a thumbnail comes from the photo's id, which the row gets on the main thread. The listing runs as an `ImportListJob` on `feeder_workers`. So the import uses both concurrency models. Writing the thumbnails in `write()` would need the id before the commit, or a name that does not depend on it. Write down what it would take, but do not do it in this round without asking.

## Decisions that are the owner's, not yours

Any change to the pixels of a thumbnail beyond the tolerance, and any change to what is written into the user's files (item 3's metadata writer especially). Whether item 3 stays on this branch if it turns out large. Anything outward except a normal push of `joe/import-v2-simplify` to the fork `origin`: no force-push, and no pull request, issue or comment until the owner says so. Ask; do not decide.

## How to work

- Build and test: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from the worktree.
- Equivalence: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/equiv-matrix.sh --baseline simp-base NAME [CASE...]`, and `--invariants NAME`.
- Speed and library size: `docs/import-measurements/README.md` (the interleaved A/B pattern) and `.agents.d/populating-libraries.md` (seed the library for P8, do not fill it with imports). Benchmarks share the lock `/tmp/shotwell-bench.lock`.
- Another session may work in other worktrees of this repository, and the main checkout has changes that are not yours: work only in `~/scratch/shotwell-simplify`, stage files by name, and do not stop containers that are not yours.
- A claim is measured, read from the code, or a guess, and says which. Comments describe the code as it is; the history goes in the commit message. Commits are made with the identity already set in the repo; GitHub is `jbylund`; never `gh auth switch`.
