# Handoff: import against the size of the library (state of 2026-12-01)

For whoever continues this. The tiered list has its own running notes, `tiered-list-notes.md`, and a goal, `tiered-list-goal.md`. The log with every table is `library-size-profile-notes.md` (import against library size); start-up time against library size has its own running notes, `startup-time-notes.md`; how to build a test library is `../.agents.d/populating-libraries.md`; profiling is `../.agents.d/profiling.md`. This file says where things are and what to do next.

## The goal

The import of the new pipeline (`joe/import-v2`, draft fork PR 64) should be as fast on a library of 1,000,000 photos as on an empty one. Measured with small files (3,000 JPEGs of 357x233, 27 KB), where the main thread, not decoding, is the limit: 1,769 files/s at 0 photos, now 1,285 to 1,540 at 1,000,000 depending on the sorted list (below).

## Where the loss was, and what has been done

| Cause | Measured | State |
|---|---|---|
| Sidebar: one `Gtk.TreeRowReference` per entry, the model updates all of them on each insert | main-thread callbacks 5.26 s to 1.89 s at 500,000 photos; 786 to 1,435 files/s | **done**: `joe/sidebar-iters`, draft PR 66 (standalone, from upstream master) and the same commit on `joe/import-v2`. Not yet checked in a window (selection, drag and drop, rename, reorder) |
| Sorted list rewritten from the first insertion point at each flush (reference counted) | 12% of the main thread at 1,000,000 photos; flush 0.73 s growing to 1.18 s | **built, not merged**: `TieredList` as the store of `SortedList`. +10% to +15% files/s at 1,000,000 photos, flat flush (0.9 s); but 5% to 7% slower at 0 photos |
| SQLite inserts and updates (B-tree and `UNIQUE` index on the filename of 1,000,000 rows) | +7 samples of the main thread (6.1% to 9.1%), of which key compares +9 (about 2%); the kernel calls (+22) are not shown to be SQLite | **not looked at**; a hash index is not justified by this |
| Comparator calls of the sorted list search (log n, each reads the exposure time) | about +14 samples | not looked at; inherent unless the key is cached |
| Allocator trimming on the large heap (`heap_trim`, `madvise`) | about +6 samples | not looked at |
| Start-up of the application (window, sidebar, pages built from the library) | 8.6 s at 500,000 photos, 18.3 s at 1,000,000 (headless) | **not an import cost; not looked at**; its own profile is worth doing |

## Builds (names in the benchmark `builds` volume) and branches

| Build | Source | What it is |
|---|---|---|
| `up-base50284cf0` | upstream master 50284cf0 + benchmark hooks | upstream |
| `v2base` | the base of v2 | the old import |
| `v2g`, `v2c` | `joe/import-v2` before the sidebar commit | v2 as in PR 64 before the change |
| `v2sb` | `joe/import-v2` with the sidebar commit | **the control of every sorted-list experiment** |
| `v2tl` | `joe/import-v2-tiered` | `TieredList`, leaves of 16 items first, 3 tiers |
| `v2tl7` | `joe/import-v2-tiered7` | same, leaves of 128 items first |
| `v2hy` | `joe/import-v2-hybrid` | array to 32,768 items, tiered above; **not worth keeping** |
| `up-sb` | `joe/sidebar-iters` + benchmark hooks | upstream with the sidebar change |

Not built: `joe/import-v2-tiers2` (2 tiers, leaves of 512: seq's "one level of buckets") and `joe/import-v2-tiers1` (1 tier: one circular array). Local branches only (not pushed) except `joe/sidebar-iters` and `joe/import-v2`; the worktrees are siblings of the main checkout (`shotwell-tl`, `shotwell-tl7`, `shotwell-tl-t1`, `shotwell-tl-t2`, `shotwell-sidebar`, `shotwell-v2sb`). `joe/import-v2-hybrid` has a unit test across the storage switch that was written and never built.

## How to measure (all of it is in the repository)

- Build: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh [--test] NAME PATH-OR-REF` (a path builds the working tree as it is).
- Run, one library per run, sizes in the last argument, seeded (`SEED=1`) so no fill import is needed:
  `docker run --rm -e SEED=1 -e PAD=1 -e MONITOR=1 -e TEST_N=3000 -v shotwell-bench-builds:/builds -v shotwell-bench-corpus:/corpus:ro -v shotwell-bench-work:/work -v <checkout>/build-aux/bench:/bench:ro -v <checkout>/docs/import-measurements:/scenario:ro -v <out>:/out shotwell-bench:p8 bash /scenario/p8.sh BUILD /out/NAME "0 500000 1000000"`
- Read `NAME.testNNNNNN.json`: files per second is `imported_files / wall_s`; `main_thread_callbacks_s`; `counters.main_flush_ready_sources` (the sorted-list work is inside it).
- Profile: image `shotwell-bench:p8dbg` (the benchmark image plus the debug packages of GLib, GTK and SQLite; the Dockerfile has the same on `joe/library-sync`), `-e PERF_TEST=1 -e PERF_MODE=dwarf -e PERF_SCOPE=main`, `--privileged`. **Cut the profile to the import window** (`import_start_s` and `wall_s` of the JSON from the first sample time; `perf report --time A,B` with six decimals): a profile of the whole process is mostly start-up at large sizes.
- Interleave builds, 3 runs at least, rotate the order. The noise is about 2%; one 3,000 file run is ramp-up and tail.

## What is known about the tiered list, and what is not

- Wired in by replacing `Gee.ArrayList<G> list` with `TieredList<G>` and calling `insert_many(positions, items)` in `add_sorted_batch`; 18 of 18 unit tests pass.
- At 1,000,000 photos: control 1,325 to 1,340; tiered(16) 1,445 to 1,470; tiered(128) 1,541; hybrid 1,420.
- At 0 photos: control 1,733 to 1,749; tiered(16) 1,650 to 1,664; tiered(128) 1,609. Bigger leaves made 0 photos worse. **The cause is not found**: the list code is about 1.4% of the samples there.
- seq (`Thermadiag/seq`, tiered_vector.md) uses one level of buckets of about sqrt(n) items (a power of two, 64 at the start), insert moves the shorter half and carries one item to the next bucket; mettienne/tiered-vector uses fixed compile-time tiers with leaves of 512. Neither has a flat mode for small sizes and neither gives timings. The Goodrich and Kloss paper could not be read (a scan).

## Next, in this order

1. **Tiers 1, 2, 3** at 0 and 1,000,000 photos, 3 rounds, control `v2sb` (about 70 minutes, machine on power and quiet). Decide the tier count from get cost against insert cost. Then decide whether the small-size cost matters (it is 5% to 7% at 0 photos and the library of most users is under 50,000 photos, where the control and the tiered list are level).
2. Profile the **SQLite cost** at 1,000,000 photos (is it the `UNIQUE` index on the filename? the page cache? a transaction per flush?) and the **start-up** time.
3. Update PR 64's table with the sorted-list result when step 1 is decided; PR 62 (the tiered list) is stacked on PR 61 and nothing uses it yet.
4. Open: a test of the sidebar tree in a window before PR 66 leaves draft.

## Caveats of the numbers

Seeded libraries are 13% to 50% off a really filled one depending on the property (file sizes: 4,096 against 8,192 distinct sizes doubled the cost; a filled library has one date for 60% of the photos and is too easy); the seed has no thumbnail files. The test photos have scattered dates, so each 3,000 photo import creates about 1,000 events, more than a trip does. Small files: do not read these as JPEG throughput (about 600 files/s for real photos).
