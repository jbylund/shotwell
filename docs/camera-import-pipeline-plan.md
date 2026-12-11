# Plan: a staged pipeline for the camera import preview pass

Status: steps 1 to 5 are built and measured; the branches are pushed to the fork (origin), with no PRs and nothing on GitLab, 2026-11-17. Ported onto upstream b4963d49 and re-checked on 2026-11-27: see section 13 (it also adds steps 06 to 08, local only). See section 9 for what was built and the results. Background and measurements are in `docs/camera-import-4934-notes.md` (read that first); this document is the design and the order of work. It is about the preview pass of the camera import page (`ImportPage.load_previews_and_metadata`), the part GNOME/shotwell#4934 is about. The import itself (copying files into the library) is out of scope here; see section 12 of `docs/import-performance-plan.md`.

## 1. Goal

Keep the bottleneck resource busy all the time, and keep everything else off its critical path. For the preview pass, the resources are:

1. the camera or card (gPhoto, serialized per camera),
2. the CPU cores (EXIF parse, MD5, JPEG decode),
3. the GTK main thread (adding items, layout, properties bar).

Today these take turns: the main thread awaits a camera job, then adds the item, then starts the next job (see 2). A pipeline lets all three run at once, so the pass takes about as long as its slowest stage, not the sum of the three.

## 2. Where we start (measured, 6,000 identical 27 KB JPEGs, Docker on arm64, median of 5)

| Build | Preview pass |
|---|---|
| master | 57 s |
| Jens's MR !116 (async camera jobs) | 45 s |
| !116 + exposure-time cache | 10 s |
| !116 + cache + revealer check + 50 ms debounce | 6.4 s |

What the 6.4 s consists of (sampling, so rough): the main thread is idle in `ppoll`, waiting for the camera worker, about 49% of the time (about 3 s); `CheckerboardLayout.reflow` is about 36% (instrumented: 1.4 s, with about 6,000 reflows); the rest is small.

The floor for this card is about 2.8 s of single-thread CPU work (read 0.05 s, EXIF parse 0.95 s, JPEG decode 1.9 s for 6,000 files, from a bare C loop with gexiv2 and libjpeg). So the load path is already near its serial floor. What is left is overlap (this plan) and the UI side.

In !116, `load_previews_and_metadata` is a strict ping-pong. For each item it awaits `load_metadata`, then `load_preview` (then the associated JPEG's metadata for a RAW+JPEG pair), then calls `import_sources.add()`. Each `load_*` is a job on `ImportPage.camera_workers`, which is `new Workers(1, false)`: one thread. On that thread the job does the gPhoto fetch, and also `PhotoMetadata.read_from_app1_segment`, the MD5 of the preview bytes, and `Pixbuf.from_stream_at_scale`. So the worker and the main thread never work at the same time.

## 3. Design

Stages, each with an inbox and an outbox. A work item is one `ImportSource` (a RAW+JPEG pair is one item, because the JPEG's metadata is read together with it).

| Stage | Threads | Input | Work | Output |
|---|---|---|---|---|
| A. Fetch | 1 per camera | the file list | gPhoto: EXIF bytes and preview bytes for one file (and the associated JPEG's EXIF for a pair) | raw bytes |
| B. Decode | N, about cores minus 1 | raw bytes | EXIF parse into `PhotoMetadata`, MD5 of the preview, `Pixbuf` decode and scale | a finished item: metadata, preview, MD5 |
| C. Present | the main thread | finished items | add to `import_sources` in batches, update the progress bar | a populated view |

Rules:

- **Bounded queues, backpressure.** A to B and B to C are bounded in item count and in bytes in flight. A full queue blocks the stage before it. This keeps memory flat when the fetch is faster than the decode, and keeps the main thread from being flooded.
- **Batching at C.** C drains its inbox on a timer (every 50 to 100 ms) or when 25 items are ready, and adds them with one `add_many`. This gives one `contents_altered` per batch, so one reflow and one properties refresh, instead of one per item.
- **Ordering.** Results can arrive out of order. The view sorts by its own comparator, so completion order is fine. The progress bar counts finished items.
- **Cancellation.** One `Cancellable` goes through all three stages. Cancel clears the queues and the existing "show all or none" behaviour of `refresh_camera` stays.
- **Errors.** A failed item still produces an outbox entry (no preview, maybe no metadata) so the counts finish. The warnings stay as they are.
- **gPhoto context.** Stage A owns the camera and its `GPhoto.Context`. Stages B and C never touch gPhoto.
- **Reuse.** Use the existing `Workers` and `BackgroundJob` classes first (completion callbacks already run on the main thread). A general "stage" helper is a later decision, if the same shape is wanted for the folder import's `PrepareFilesJob`.

## 4. Steps (each is its own MR, measured separately)

1. **Batch adds at C** (smallest, no threading change). Collect finished items and call `add_many` per batch. Expected: reflows and properties refreshes drop from about 6,000 to a few hundred; about 1.4 s less on the test card, so about 6.4 to 4.5 or 5 s (estimate). Also test whether the properties debounce is still needed on this page.
2. **Look-ahead at A.** Start the loads for the next K items (K about 8 to 16) before awaiting the current one, so the camera worker never waits for the main thread. Optionally merge the metadata and preview jobs into one job per item (fewer hand-offs).
3. **Decode pool at B.** Split `LoadMetadata` and `LoadPreview` so the camera thread only fetches. EXIF parse, MD5 and decode run in an N-thread pool.
4. **Instrumentation** (with each step): per-stage busy time and queue depth in the benchmark hooks, so utilization of A, B and C can be read from a run, not guessed.

Independent of these, and based on master, not on the pipeline: the exposure-time cache (patch ready), the revealer check (fork PR #29) and the properties debounce (fork PR #30). The pipeline does not depend on them, and they make its measurements cleaner if they are in first.

## 5. Expected effect, and what it does not fix

- Test card (6,000 small JPEGs in the page cache): the pass should approach max(A, B divided by N, C). A is about 0.1 to 0.3 s, B about 0.3 s with 10 threads, C about 1 s before batching and much less after. So about 1 to 1.5 s is plausible, against 6.4 s now. This is a guess until step 3 is measured.
- Real card: the fetch dominates. A RAW preview is about 1 to 3 MB (estimate); at 90 MB/s that is about 20 ms per file, against 0.5 ms to decode. So the wall time is the read time, and the pipeline's job is to keep the card's reads queued so the CPU never makes it wait. Decode parallelism (step 3) then changes CPU use and responsiveness more than the wait. Real-card measurement comes first, before step 3 is worth its complexity.
- Not covered: camera init, enumeration, `auto_match_raw_jpeg` (its `import_list.remove()` is O(n) per pair), and the import itself.

## 6. Risks

- Thread safety: one `GPhoto.Context` per fetch thread, one `PhotoMetadata` per item, glycin decode off the main thread (the folder import already does this).
- Memory: bounded queues in bytes; a 3 MB preview times a queue of 64 is about 200 MB, so choose the bound with that in mind.
- Out-of-order completion changes when items appear on screen; check it with the "hide imported" filter and the search filter.
- Any change to the view's `contents_altered` rate touches every consumer of it (`LibraryWindow` properties, `CheckerboardLayout`, `ImportPage.on_view_changed`).

## 7. Which branch to start from

The pipeline rewrites the loop and the camera jobs that !116 (Jens, open since October, branch `wip/async-gcamera`) already changes from synchronous gPhoto calls plus `spin_event_loop` into async jobs. So:

| Base | What it means |
|---|---|
| master | Master still has synchronous gPhoto calls and `spin_event_loop`. Building the pipeline there means redoing !116's async work, and the two would conflict on the same functions. Not recommended |
| !116 merged onto master (recommended for steps 1 to 3) | Build on top of his branch, as a stack: a base branch `joe/camera-pipeline/00-mr116` (a local merge of master and `upstream/mr-116`, which merges cleanly), then `01-batch-adds`, `02-look-ahead`, `03-decode-pool`. Rebase the stack when !116 changes or lands. Fork PRs are stacked like the import-perf stack |
| Wait for !116 to merge | Safest for conflicts but stalls the work for an unknown time. Mitigate by doing step 1 first, which is small and rebases easily |

Small independent changes (cache, revealer, debounce) go on master as their own branches, as they do now.

Before building on !116, ask Jens in the MR or in #4934:
- is the async design in !116 stable, or likely to change (it is a branch named `wip/...`)?
- would he accept the stage design above in follow-up MRs, and does he prefer batching in `ImportPage` or a change in the view collection?
- does he want the `properties_scheduler` debounce (a 50 ms, 4-line change that affects every page)?

## 8. Open questions

- What is a good batch size or interval at C (25 items, or 50 to 100 ms)? Measure it.
- Should stage B's pool be shared with the folder import's workers, or separate?
- Does the `disk:` driver allow a second concurrent file read from another thread? If so, stage A could use more than one thread for card-like media (not for USB cameras).
- Real-card numbers: RAW+JPEG pairs with mixed widths, on a real UHS-I and UHS-II reader.

## 9. What was built (2026-11-17), local only

The stack is based on a local merge of master and !116 (`upstream/mr-116`, head `7faf4a00` after Jens rebased it on 2026-11-17 15:44). The order differs from the steps in section 4: the cancel fix had to come before the look-ahead.

| Branch | Commit | What | Size |
|---|---|---|---|
| `joe/camera-pipeline/00-mr116` | `89b891ac` | local merge of master and !116 (base) | merge |
| `01-batch-adds` | `9122f319` | collect finished items, `add_many` per 25 items or 100 ms | +19 / -1 |
| `02-cancel-callback` | `be6e1201` | set and clear the cancel callback of the shared `GPhoto.Context` in `CameraJob.execute()` on the worker thread, instead of from the main thread when the job is queued (`execute()` became `do_execute()` in the 9 jobs) | +20 / -13 |
| `03-look-ahead` | `da438a92` | `load_item()` reads one item; the loop keeps up to 8 items queued on the camera worker | +126 / -66 |
| `04-decode-pool` | `87c54500` | the camera jobs only fetch; `ParseMetadata` and `DecodePreview` (EXIF parse, MD5, pixbuf decode) run on a pool of `thread_per_cpu_minus_one()` threads | +85 / -7 |
| `05-window-and-byte-budget` | `bcd65cfc` | window = 2 x decode threads, clamped to 8..32; new `ByteBudget` (64 MB) makes the camera worker wait after a fetch while too many fetched bytes are unprocessed; `test/testByteBudget.vala` | +60 / -10, 2 new files |

The branches, all on `origin` (jbylund/shotwell), each stacked on the one before it:

- `joe/camera-pipeline/00-mr116`
- `joe/camera-pipeline/01-batch-adds`
- `joe/camera-pipeline/02-cancel-callback`
- `joe/camera-pipeline/03-look-ahead`
- `joe/camera-pipeline/04-decode-pool`
- `joe/camera-pipeline/05-window-and-byte-budget`

The exposure-time cache, the revealer check and the properties debounce are separate and not part of this stack (the debounce turned out to be redundant with step 1 on this page).

### Results (6,000 identical 27 KB JPEGs, preview pass, medians of 5)

Compare only within a batch: the Mac was busy in the later batches (load 10 to 30), so absolute numbers are inflated.

| Build | Preview pass |
|---|---|
| master | 57 s |
| !116 | 40 to 45 s |
| !116 + cache | 9 to 10 s |
| step 1 (batching) + cache | 5.0 s |
| step 3 (look-ahead) + cache | 3.6 s (quiet batch), 4.4 s (loaded batch) |
| step 4 (pool, window 8) + cache | 3.0 s (loaded batch) |
| step 5 (pool, window 32, budget) + cache | 2.4 s (2.0 to 3.4, loaded batch) |

Without the exposure cache the same builds take 9.0 s (step 1), 7.0 s (step 3), 8.1 s (step 4): the properties bar re-parses EXIF for every item on the main thread, which dominates until the cache is in. Per item, step 5 + cache costs about 0.4 ms (0.39 to 0.40 ms first to last decile), below the single-thread floor of 0.47 ms per file.

The pair card (99 shots: 124 items, RAW + JPEG, slow fallback path): 2.6 s before the pool, 1.5 s with step 4, 0.8 s with step 5.

### Checks done (headless, Docker, arm64)

- A dump of every item on the page (name, exposure time, preview size, MD5, metadata, associated JPEG) is byte-identical between the !116 control and steps 3, 4 and 5, on the JPEG card and on the pair card.
- A scripted cancel (after 500 items on the JPEG card, 40 on the pair card) leaves 0 items, `busy` false, exit 0 and no new warnings, for the control and for steps 3, 4 and 5 (also with tiny budgets).
- The budget binds and does not deadlock: with a budget of 1 byte the JPEG card runs one item at a time (peak 3,430 bytes) and finishes; with 1 MB on the pair card the peak is 3.9 MB (one oversized item). With the default 64 MB, the peaks were 110 KB (JPEGs) and 27 MB (pair card).
- The unit tests pass on the clean branches (5 with `byte-budget`).
- Not checked: the real UI (filters, the real cancel button, items appearing in groups), a real card, or the byte cost of the RAW fallback path: `GPhoto.get_fallback_metadata` loads a whole file on the camera thread and its parsed object stays with the item. It is not counted by the budget.

### Benchmark tooling for this stack

Not committed; in `docs/camera-repro/` and the `bench/camera-pipeline-hooks*` worktrees: the timing CSV, the page dump, the scripted cancel, the look-ahead and budget overrides. The scripts that apply them are in the scratchpad (`apply_hooks.py`, `apply_dump.py`, `apply_cancel.py`, `apply_lookahead.py`, `apply_cache.py`).

## 10. What is not done yet (2026-11-17)

Gaps in the stack of section 9, in the order I would take them:

1. **Flush timer in stage C.** The batch is flushed only when an item finishes. If the camera stalls with fewer than 25 finished items waiting, they stay hidden until the next item arrives. A short timer would show them.
2. **Per-stage instrumentation.** Busy time and queue depth for the camera thread, the decode pool and the main thread, so that utilization can be read from a run. Only the per-item timing, the reflow counts and the byte-budget peak exist.
3. **The real UI.** Filters (hide imported, search), the real cancel button, and items appearing in groups were not looked at, only a headless dump and a scripted cancel.
4. **Real cards and a quiet machine.** All timings are from a small identical-JPEG card in the page cache, and most were taken while the Mac was busy (load 10 to 30). The decode pool will matter less on a real card, where the fetch dominates.
5. **Memory of the RAW fallback path.** `GPhoto.get_fallback_metadata` loads a whole file on the camera thread, and the parsed object stays with the item. The byte budget does not count it.
6. **Merging the metadata and the preview job per item** (fewer hand-offs), and **adding in completion order** (a slow item at the head of the window now holds up the faster ones behind it). Both are untried.
7. **A standalone fix, outside this stack: `auto_match_raw_jpeg`.** It removes each paired JPEG with `import_list.remove()`, which scans from the start of the `ArrayList` and shifts the rest, once per pair: O(files x pairs). It runs on the main thread before the first preview, so the window is frozen while it runs. Measured in isolation (`docs/camera-repro/pairscale.vala`: the current function copied unchanged, with the same Gee list and filename splitting, against a single pass that marks consumed JPEGs and rebuilds the list once; one run per size, repeated runs at 6,000 pairs vary by about 10%):

   | Pairs (files) | Current | Single pass |
   |---|---|---|
   | 3,000 (6,000) | 29 ms | 1.5 ms |
   | 6,000 (12,000) | 103 ms | 2.6 ms |
   | 12,000 (24,000) | 422 ms | 5.2 ms |
   | 24,000 (48,000) | 2.1 s | 9.6 ms |
   | 96,000 (192,000) | 31 s | 57 ms |

   Time quadruples when the size doubles. At a realistic 6,000 pairs this is about 0.1 s, so the gain is real but small; it matters for very large cards. The two give identical results on sorted listings (RAW first, JPEG first, with unpaired files). On shuffled inputs (`docs/camera-repro/pairbench.vala`, 29 of 2,000 random lists) the single pass finds pairs the current code misses: after the previous JPEG of a pair is removed, the list shifts and the loop skips the next element, so a RAW file directly after another RAW can be missed. I first judged this rare because gPhoto usually lists files in sorted order. That was wrong for mixed listings: on the real 99-shot pair card (Olympus, Nikon and Canon files in one folder), the current code leaves 25 of the 99 shots unpaired. All 25 are Canon `.CR2` files that follow a JPEG-first Nikon or Olympus pair, which is the skipped element. A card from a single body does not trigger it. The pair card is a worst case: its names interleave four bodies (`c00001_Olympus`, `c00002_Nikon`, ...). The driver lists files in name order (checked on the pair card), so on a real card each body's files stay together, and the bug costs at most one pair per boundary between a JPEG-first group (RAW extensions that sort after JPG: NEF, ORF, RAF, RW2, PEF, SRW, X3F) and a RAW-first group (ARW, CR2, CR3, CRW, DNG). Files from different brands usually sit in different folders (DCF folder names carry a brand suffix; from general knowledge, not checked), so a mix inside one folder needs same-brand bodies that write both orders (for example Pentax PEF and DNG) or a generic mass-storage volume; folder boundaries can also produce it. A first version of the benchmark gave about 1 ms for the current code because Vala's `double.min(a, f())` evaluates `f()` twice; the second call ran on an already paired list.
   **Map versions (2026-11-17).** Two ways to pair by (folder, name before the extension) in a hash map, so that the order of the list does not matter (`docs/camera-repro/pairhash.vala`, `pairbucket.vala`): *add/remove* (index the first JPEG of every key, then each RAW file takes the JPEG of its key out of the map) and *buckets* (partition every file by key, then a small `pair_bucket()` function decides per key: the first RAW file takes the first JPEG). They give identical results, including on shuffled lists with repeated names. Both are linear. At 6,000 pairs (12,000 files): current 110 ms, single pass 1.3 to 2.9 ms, add/remove 2.7 to 5.4 ms, buckets 6.1 ms. Unlike the adjacency versions, a map version does not pair `100CANON/IMG_0001.JPG` with `101CANON/IMG_0001.CR2` (the same stem in two folders); the key must contain the folder (`get_fulldir()`), and a file whose `get_fulldir()` is null stays unpaired. The map versions also pair same-folder files with the same name that are not neighbours, which is a behaviour change. Leaning to the hash map (buckets for a testable rule, add/remove for the smallest code); not decided, not implemented.
   **Options compared (`docs/camera-repro/pairtable.vala`, median of 101, 51 and 11 runs; RAW-first listing; the JPEG-first and the mixed listings are within 30% of these):**

   | Option | Lines of code | 100 files | 1,000 files | 10,000 files | Order-independent | Folder-safe |
   |---|---|---|---|---|---|---|
   | current (`remove()` per pair) | 31 | 14 us | 664 us | 57.6 ms | no | no |
   | single pass (`bool[]` + rebuild) | 42 | 11 us | 100 us | 1.1 ms | no | no |
   | hash map, add/remove | 36 (about 40 with a key helper) | 20 us | 186 us | 2.0 ms | yes | yes |
   | hash map, buckets (`pair_bucket()`) | 42 (22 + 6 + 14) | 48 us | 444 us | 4.9 ms | yes | yes |

   **On a 2 TB card (2026-11-17).** OM-1 files (Imaging Resource samples: ORF 17.4 to 21.8 MB, mean 19.1 MB; OM Digital Solutions, for the OM-1 Mark II with the same 20 MP sensor: ORF 22.4 MB, JPEG Large Fine 9.2 MB) put 55,000 to 83,000 RAW+JPEG pairs on 2 TB (about 63,000 to 71,000 typically; about 14,000 for handheld high-res shots). The current `auto_match_raw_jpeg`, extrapolated from the measured 7.5 s at 48,000 pairs and 31 s at 96,000 pairs (quadratic), would freeze the window for about 11 s at 56,000 pairs, 14 s at 63,000, 17 s at 71,000 and 24 s at 83,000 pairs, before the first preview. These are fitted values, not measured.

   **Map variants in final form (`docs/camera-repro/pairfinal.vala`, `pairfinal2.vala`).** A (add/remove) and B (buckets, with `pair_up()` choosing the first RAW file and the first JPEG in list order) behave identically on 15 cases. C (`Gee.HashMultiMap`, already used in `Tag.vala` and `Photo.vala`) replaces the get-or-create-list code with `by_name.set(key, photo)`, but a multimap keeps the values of a key in a set, with no order, so its rule has to be independent of the order: the RAW file and the JPEG with the smallest name. C differs from B in 2 of 15 cases, exactly the duplicate-name cases (`.ORF` and `.DNG` with one JPEG: DNG wins instead of ORF; `.JPG` and `.JPEG` with one RAW: JPEG wins instead of JPG). At 10,000 files, median: A 2.6 ms, B 5.3 ms, C 9.3 ms (current: 58 ms).

   **Implemented as a draft fork PR (2026-11-17):** fork PR #31, https://github.com/jbylund/shotwell/pull/31, branch `joe/gitlab/pair-raw-jpeg-by-name` (commit `c404ccff`, 87 lines added and 36 removed in `ImportPage.vala`), based on master and independent of the pipeline stack. It uses the buckets variant (`Gee.HashMap` of lists, a separate `pair_up()` with the strict one-RAW-one-JPEG rule, the key is the folder and the name, one rebuild pass to remove the paired JPEGs). On the real pair card the page goes from 124 items (74 pairs) to 99 items (99 pairs), with the 74 old pairs identical. No unit test in the tree; the checks are in the PR comment. The measured removal costs behind the single rebuild pass (`remove_all` is as slow as removing one by one; the rebuild takes 0.15 ms at 5,000 items) are in the same comment's reasoning.

8. **Open questions:** whether the `disk:` driver allows more than one concurrent fetch, the best batch size and interval, and whether Jens is happy for this to build on !116.

## 11. Next candidates, measured or estimated (2026-11-17)

Baseline: the final stack (steps 1 to 5, exposure cache, revealer check #29), 6,000 JPEGs, medians of 7 interleaved runs (the Mac was busy for the first rounds, load 20 down to 9; differences under about 0.05 s are noise). Whole refresh 2.53 s: camera init and listing 0.45 s, pairing 8 ms, preview pass 2.07 s.

| Change | Lines changed | Result | Seconds per line |
|---|---|---|---|
| revealer check (#29), already in the baseline | 1 | 2.15 s to 2.06 s (5 runs), about -0.09 s | about 0.09 |
| look-ahead in the listing loop (`enumerate_files`: one awaited `GetFileInfo` job per file) | about 35 (estimate, not built) | the loop takes 0.35 s of the 0.45 s; at most about 0.3 s could be hidden (estimate) | up to about 0.009 |
| progress bar once per batch, not per item | 7 | -0.017 s (2.073 to 2.056 s), within noise | about 0.002 |
| properties debounce 50 ms (#30) | 5 | +0.021 s (2.073 to 2.094 s), no gain | about 0 |
| merge the metadata and the preview job into one camera job per item | about 40 (estimate, not built) | not measured; hypothesis | unknown |

The gdb profile showed the main thread working in 127 of 131 samples, with the properties bar the largest share (39% of the busy main-thread samples), yet removing that work (debounce) or the per-item progress updates changed nothing. So the main thread is not the limiting path, and the profile (the sampling slows the run about 6 times) overstated it. The likely limit is the camera worker, which runs two jobs per item with a main-thread hand-off after each (12,000 jobs for 6,000 items); that is a hypothesis, not tested.

### Measured: merged camera job and listing look-ahead (2026-11-17)

Prototypes in the instrumented build, on the final stack + revealer check (`docs/camera-repro/proto-merge-job.diff`, `proto-enum-lookahead.diff`; not committed). Medians of 7 interleaved runs, load before runs about 7 to 8; page dumps identical to the references on both cards, scripted cancel clean.

| Card | Baseline total | + merged job | + listing look-ahead | + both |
|---|---|---|---|---|
| 6,000 JPEGs | 2.54 s | 2.19 s | 2.23 s | 1.93 s (-24%) |
| 6,000 RAW+JPEG pairs (12,000 files) | 4.64 s | 4.19 s | 3.79 s | 3.55 s (-23%) |

Init and listing: 0.46 s to 0.18 s (JPEGs), 1.50 s to 0.91 s (pairs), from the look-ahead. Preview pass: 2.08 s to 1.74 s (JPEGs), 3.13 s to 2.64 s (pairs), mostly from the merged job. Lines changed: merged job 139 (134 added, 5 removed), listing look-ahead 67 (55 added, 12 removed), so about 0.0024 to 0.0032 s per line for the merge and 0.005 to 0.013 s per line for the look-ahead. The estimates before building were 40 and 35 lines. The merge confirms the hypothesis that the hand-off after each of the two camera jobs per item limits the preview pass. Shortcuts in the prototypes: the merged job copies logic instead of refactoring, associated-JPEG metadata is still a separate job, videos use the old path, and the listing look-ahead does not cancel in-flight jobs.

### Where the camera thread's time goes after the merge (2026-11-17)

With the merged job and the listing look-ahead, the camera thread is busy 97% of the preview pass (1.69 s of 1.75 s, 282 us per item, 6,000 jobs); the decode pool is busy 1.16 s in total over 17 threads. So batching the camera requests (N items per job) would only remove hand-offs that are already hidden, and a blocking `ByteBudget.acquire()` inside a batch could wait on bytes held by the same batch (the decode jobs start only when the batch returns).

Split of one run (6,000 JPEGs; instrumented build; `LoadMetadata` and `LoadPreview` timers): EXIF request through gPhoto 0.30 s (50 us each, always succeeds); preview request through gPhoto 0.39 s (64 us each, fails 6,000 of 6,000 times); fallback after the failed preview 1.09 s (182 us each, 59% of the camera thread). For a `disk:` port `GPhoto.get_fallback_metadata` calls `camera.get_storageinfo()` and then reads the file straight from its path with exiv2 (`PhotoMetadata.read_from_file`) and extracts the preview, so it needs no camera and runs on the camera thread anyway. On the 99-shot pair card the EXIF request fails for every RAW file and the fallback costs about 0.94 ms per RAW file (page cache). Candidates, none built: (1) move the fallback's file read and parse to the decode pool, working out the path once; (2) skip the gPhoto preview request for `disk:` ports; (3) read mass-storage files directly with no camera thread (plan D3). Caveat: the test JPEGs have no EXIF thumbnail, so the failing preview request may be specific to this data; check with real card files before building.

## 12. The whole sequence, end to end (2026-11-17)

The hook (`apply_e2e.py` in the scratchpad; local build only) imports everything once the refresh is done and reports the phases; the card is read by the real code on a `disk:` camera in the headless container (18 CPUs, load 10 to 19 in the first rounds, medians of 5 unless noted).

| Phase | 6,000 unique real JPEGs (3 GB) | 99 real RAW+JPEG shots (2.7 GB) |
|---|---|---|
| camera init and listing | 0.18 s | 0.01 s |
| pairing | 8 ms | 0.3 ms |
| preview pass | 1.7 to 2.0 s | 0.11 to 0.25 s |
| import, camera stack only | 17.7 s (15.1 to 18.1) | 16.7 s (16.6 to 17.0) |
| import, + folder-import stack 04 to 08 | 15.3 s (14.7 to 15.7) | 4.8 s (4.6 to 4.8) |
| total with both stacks | 17.2 s | 4.9 s |

Where the import goes (one run, with timers; the serial feeder thread and the workers):
- JPEGs, 15.0 s wall: feeder 9 s of work (copy 1.8 s, prepare 6.8 s of which MD5 5.5 s, waiting for the main thread 0.4 s); workers 187 s busy over 6,000 jobs, 31 ms each, about 11 s over 17 workers. Worker-bound.
- RAW+JPEG, 5.0 s wall: feeder copy 0.6 s, prepare 4.2 s of which MD5 4.0 s; workers 13 s over 99 jobs. Feeder-bound, by MD5.

The 5,000-plus unique-file card needed a trailer on every copy (`printf ... >>`), because the import rejects files with the same MD5 as duplicates (the first card, with 66 copies of 91 files, imported 91 photos).


## 13. Ported onto upstream b4963d49 and re-checked (2026-11-27)

Jens's rewrite (async camera, `run_op` closures in `DiscoveredCamera`, exposure-time cache) is upstream. Steps 01 to 05 were ported onto `b4963d49` (steps 01 and 03 unchanged; 02, 04, 05 reworked for the closures) and pushed to the fork. This section is the check of that port. Everything ran in the Docker bench image on the Mac (arm64, 18 CPUs, headless weston, `disk:` pretend camera). The Mac was not quiet: load average 3.8 to 6.5 during the final timings (about 5 from other work; a load of 18 right after builds in one earlier batch). Runs are interleaved, so every build sees the same noise.

### Tooling (all in `docs/camera-repro/`, nothing committed to the stack)

| File | What |
|---|---|
| `cam2-hooks-b4963d49.patch` | CameraTable `disk:` pretend camera; per-phase timing; dump of every item on the page; scripted cancel after N items; report JSON. Ends the process with `Posix._exit(0)` (see the abort below) |
| `cam2-ui-b4963d49.patch` | view count over time, window screenshots through `weston-screenshooter`, search filter, hide-imported toggle, press of the real Cancel button |
| `cam2-listing-cancel-b4963d49.patch`, `cam2-exit-delay-b4963d49.patch` | cancel during the listing; delay the exit so jobs still in flight after a cancel can log |
| `cam2-knobs-step05.patch`, `cam2-probe-step03.patch` | byte-budget and look-ahead overrides plus the budget peak; probe that polls the gPhoto cancel state from inside an op |
| `cam2-build.sh`, `cam2-run.sh`, `run-camera2.sh` | build REF + patches in a detached worktree; one headless run |
| `cam2-behavior.sh`, `cam2-behavior2.sh`, `cam2-warnings.sh`, `cam2-ui.sh`, `cam2-timing.sh`, `cam2-timing-summary.py` | the matrices below |
| `results-2026-11-27/` | the raw summaries, timing tables, UI texts and two screenshots |

Cards: A = 6,000 identical 27 KB JPEGs (no EXIF preview, so no decode work); R = 6,000 unique real JPEGs, 3 GB (previews present); P = the real 99-shot RAW+JPEG pair card (124 items with the master pairing; only the 25 unpaired CR2 items have a preview); M = 60 JPEGs, 15 dummy video files (.MOV, .MP4) and 6 RAW+JPEG pairs.

### Behavior (page dump = name, folder, size, mtime, format, exposure time, preview size and pixel MD5, preview MD5, make, model, orientation, ISO, dimensions, exposure, aperture, focal length, preview count, associated JPEG)

| Check | Result |
|---|---|
| Page dump byte-identical to the control (upstream b4963d49) | **Pass**: steps 1, 3, 4, 5 and the later steps 7, 8, on A, R, P (and M for the later steps) |
| Scripted cancel after 500 items (A, R), 40 (P), 30 (M) | **Pass** for the control and every step: 0 items, busy false, cancelled true, exit 0 |
| Cancel during the listing (100 ms on A and R, 8 ms on P, 5 ms on M) | **Pass** for the control and steps 5, 7, 8: same outcome |
| Byte budget of 1 byte, and of 1 MB (steps 5 and 8) | **Pass**: no deadlock, dump identical, one item at a time (peak 3,430 bytes on A, 50 KB on R; one oversized item, 3.85 MB, on P) |
| Step 02 (cancel callback on the worker thread) | **Confirmed.** Probe: the 2,000th preview fetch cancels the refresh, then polls the context's cancel callback from inside the op for 500 ms. With step 02: CANCEL seen at once, 0 of 1,562 polls lost it again. Without step 02 (steps 1 + 3 only): CANCEL never seen in 500 ms (1,581 polls). The "in-flight" fetch here is a probe in the op, not a long transfer: the `disk:` driver finishes a fetch in microseconds |

Findings:

1. **An abort that was the benchmark hook, not the stack.** First run of the cancel on P with step 5 gave exit 134 (`Assertion 'ts != tiffTreeTable_.end()' failed` in Exiv2) in 2 of 12 runs (control, step 3, step 4: 0 of 12). The hook ended the process with `exit()` while pool threads were still parsing RAW EXIF; `exit()` destroys Exiv2's static tables. With `_exit()`: 0 of 30 for step 5 and 0 of 30 for step 4. The app itself never calls `exit()` there. Worth knowing: quitting Shotwell while the decode pool is parsing has the same shape.
2. **Warnings after a cancel (real, fixed in a new commit).** Shotwell writes `warning()` to its log file, not to stderr; my first matrix only looked at stderr. With the log: a normal run has the same warnings as the control in every build (one run each of P with the merged job and P with the listing look-ahead lacked a `DirectoryMonitor` startup warning about the missing Pictures folder; that warning is a race in the empty headless library and is not from the camera code). After a cancel, the control logs 1 item's `Unable to fetch metadata/preview ... Camera operation cancelled by user` (the item in flight). Steps 3 to 5 log that for every item in the look-ahead window: A: 15 lines at step 3, 37 at step 5; P: 64 lines at step 5. Not a new kind of warning, but noise, and a cancel is not an error. Commit `06-quiet-cancel` does not log `IOError.CANCELLED` there. With it the stack logs none (the control keeps its one).
3. The 5-step timing numbers of section 9 do not change with the port (below).

### Timings (preview pass, median of 7 interleaved runs; R: 5)

Control = upstream b4963d49, which already has the exposure-time cache.

| Card | control | step 1 | step 3 | step 4 | step 5 |
|---|---|---|---|---|---|
| A, 6,000 small JPEGs | 9.19 s | 5.18 s | 3.74 s | 2.46 s | **1.98 s** |
| R, 6,000 real JPEGs | 11.54 s | 7.30 s | 5.35 s | 2.63 s | **1.86 s** |
| P, 99-shot pair card | 2.66 s | 2.64 s | 2.53 s | 1.33 s | **0.54 s** |

Section 9 had 2.4 s for step 5 on A (and 9 to 10 s for "!116 + cache"): the port reproduces it (9.2 s and 2.0 s). Step 5 is 4.6 times faster than the control on A, 6.2 times on R, 4.9 times on P.

### Merged camera job and listing look-ahead: the prototypes held, now committed (local only)

Both prototypes of section 11 were re-implemented for the closure design and measured on the new base (dump and cancel identical). Medians, step 5 against the same plus the change:

| Card | step 5 total | + merged job (prototype) | + listing look-ahead (prototype) | committed 07 | committed 08 |
|---|---|---|---|---|---|
| A | 2.58 s | 2.25 s | 1.96 s | 2.32 s | 2.01 s |
| R | 2.59 s | 2.35 s | 2.08 s | 2.48 s | 2.28 s |
| P | 0.55 s | 0.49 s | 0.49 s | 0.51 s | 0.50 s |

(The prototype columns are from one run set and the committed columns from a later one; compare within a column. Preview pass only, medians: A 2.03 to 1.74 s, R 1.88 to 1.75 s, P 0.53 to 0.49 s with the merged job; init and listing 0.47 to 0.18 s with the look-ahead on A and R, nothing on P.) Gain on total time (prototype columns): A -13% from the merge, a further -13% from the listing, -24% together; R -9%, -11%, -20%; P -11% from the merge (nothing from the listing, 15 ms of listing). In the committed columns R's merged-job gain is small against its spread (preview pass min..max 1.64 to 2.01 s against 1.84 to 2.19 s for step 5), so treat R's merge gain as 5 to 10%.

New local branches (not pushed), each built and tested with `build.sh --test --no-benchmark` (5 tests pass), and re-checked with the dump, cancel, listing-cancel and byte-budget matrices above:

| Branch | Commit | What |
|---|---|---|
| `joe/camera-pipeline/06-quiet-cancel` | `4672b304` | no warning for `IOError.CANCELLED` (6 lines) |
| `joe/camera-pipeline/07-merged-job` | `73711a89` | `load_metadata()` and `load_preview()` become one `load_item()`: one camera job (EXIF, preview and the JPEG's EXIF), one decode job. The byte budget is now taken once per item, after the last fetch (taking it per part can wait for bytes that this same item holds). Videos skip the EXIF read as before. After a cancel every part reports cancelled |
| `joe/camera-pipeline/08-listing-look-ahead` | `a8f450dc` | up to 32 `get_file_info` requests queued ahead in `enumerate_files()`; a name that cannot be read stops the listing after the files before it |

Order: 06 was inserted after 05 so that 07 and 08 sit on a branch that does not log cancels. Branches 01 to 05 are unchanged and still match what is on origin.

### UI, as far as a headless session goes (builds with the UI hooks; A and P)

- Items appear in batches: the control adds one or two at a time (5,601 view changes in 9.8 s on A); steps 1 to 5 add 25 at a time (239 changes; up to 50 between two samples at step 5 and later), 5.4 s (step 1) down to 1.7 s (step 8).
- Search filter (`img_01` on A, `canon` on P) after the load: 100 of 6,000 and 74 of 124 in every build; cleared: back to all. Hide-imported toggled on and off: no change (the library is empty, so nothing is imported). Select-all is sensitive after the load. The real Cancel button (`button.activate()`) after 500 (A) and 40 (P) items: visible and sensitive while busy; the refresh ends cancelled with 0 items and busy false in every build.
- Screenshots of the whole output (weston debug screenshooter): `results-2026-11-27/shot-A-q8-mid.png` (batches arriving, progress bar, Cancel, properties box) and `shot-A-q8-button-before-cancel.png`.

### Not verified

- A real card or camera. Nothing here uses USB/MTP/PTP; the `disk:` driver is instant, so gPhoto transfer cancellation and the benefit of the look-ahead on a slow card are not tested. Step 02 was tested with a probe, not a long transfer.
- Interactive UI: a human clicking, scrolling and selecting during a load. The hide-imported filter was only toggled with nothing imported; it was not checked against really imported items. The screenshots are the last committed frame, taken while the main loop was blocked, so the "end" and "search" shots can show the progress bar of the frame before.
- Videos with real content: M has dummy video files (item counts and warnings equal the control), so the video preview decode is not exercised.
- Memory of the RAW fallback path (`get_fallback_metadata` loads a whole file on the camera thread and its object stays with the item) is still not counted by the budget.
- x86; a quiet machine (the load was 4 to 6 throughout); GTK UI responsiveness (only the view-count timeline).
- The behavior matrix in `results-2026-11-27/behavior-steps1-5.txt` compares warnings from stderr only; the log-file comparison is `warnings-cancel.txt` (steps 1, 3, 4, 5 and the three new steps).
