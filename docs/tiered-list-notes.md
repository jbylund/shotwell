# TieredList: running notes (started 2026-12-01)

The list that holds the items of a `SortedList`: a tiered vector, so that inserting or removing anywhere costs about the same instead of moving everything after the item. This is the working file for whoever optimises it. Older material: `sorted-list-design.md` (Part 3, the design and the first micro-benchmarks). Application results: `library-size-profile-notes.md` ("The sorted list on a tiered list"). Overview of the surrounding work: `library-size-handoff.md`.

## Report (2026-12-02): `joe/tiered-list/optimise`

For the owner, and for goal B (the application check). The branch is `joe/sorted-list/tiered-vector` (PR 62) plus 13 commits, `dd2561e6` .. `ad792ea9`, each building and passing `test/TieredList-Test.vala`; only `src/TieredList.vala` and its test changed. The benchmark and these notes are on `joe/composite-tooling` (`docs/sort-profile/`).

**What the list is now** (read from the code): a `Gee.AbstractList<G>`, one circular array up to 65,536 items, a tree of two levels up to 2^20 items and of three above, leaves and nodes as wide and growing together (`FLAT_BITS 16`, `SHORT_BITS 20`, `TIERS 3`, `LEAF_BITS 0`, `START_BITS 4`, `REBUILD_RATIO 64`; `with_layout()` takes any of them for tests). The leaves under a node of height 1 are one block of that node, with their offsets in an array of the node. Moves inside a leaf are memory moves; a batch into a list of one leaf moves every item once; the shifts of a run allocate nothing; a rebuild reuses the nodes; items become owned pointers by `(owned)`. `index_of` and `foreach` go through the leaves, the iterator keeps its leaf until the list changes (a stamp). New public functions: `upper_bound(item, cmp, low)` and `insert_sorted(batch, cmp)`, with `TieredListCompare` (`SortedList`'s `Comparator` goes in as it is; checked with valac 0.56).

**The definition of done, item by item** (final numbers: `results/tb-final`, 7 rounds, load 2.5 to 4.3, the head built twice as `final` and `final2`; time against `Gee.ArrayList`):

1. Benchmark: `docs/sort-profile/run-tieredbench.sh` (with `tieredbench.vala`, `tieredbench-suite.vala.in`, `summarize-tieredbench.py`), one command; all N and operations of the goal, plus the iterator and `index_of`; medians of 7 interleaved runs with the spread; checksums compared. Done.
2. Numbers recorded here with the load and the noise: the same build twice differs by a median of 0.8% to 1.3% over all cells (90th percentile 3.4% to 5.3%), on the real workload by 0.1% to 3.6% (`tb-final`: 0.2% to 2.8% for `insert_sorted`). Done.
3. Small lists, the real workload, N up to 50,000: a batch of 200 into 0, 1,000, 10,000, 50,000 items 1.01, 0.23, 0.096, 0.037 with `insert_sorted` (1.01, 0.77, 0.32, 0.10 with `SortedList`'s own search and `insert_many`); growing to 1,000, 10,000, 50,000 items 0.31, 0.14, 0.054 (0.87, 0.45, 0.16). The only cell above 1.00 is the batch into an empty list, 200 appends: 1.008 and 1.010 (1.011 and 1.049 through `add()` from outside, a cell where the two identical builds differed by 3.6%). Met.
4. Large lists: a batch into 100,000, 1,000,000, 4,000,000 items 0.055, 0.031, 0.008 with `insert_sorted` (18, 32 and 125 times faster; 0.091, 0.045, 0.013 without the helpers); `get` at random at 1,000,000 items 0.95 to 1.04; `get` in order 0.98 to 1.04 and `foreach` 0.99 to 1.04 at every size. Met.
5. The cause of the small-size cost: in the benchmark, the allocation of a new tree at every rebuild and the three-level descent (each taken out alone puts growing to 1,000 items under the array; `tb-small`). The benchmark does **not** show a cost of the size the application showed (5.7 ms a flush against a batch that costs 30 to 60 us): that cost is somewhere else. Lead (read from the code, not measured in the application): linear scans of lists without a comparator (`DataSet`'s `SortedList`: `remove`, `locate`), through `index_of` (was 4 to 5 times the array, now 0.5) and `get` (was up to 1.3 at random, now 0.95 to 1.15 up to 2^20 items and 1.22 at 4,000,000). Goal B will tell.
6. Tiers and widths: one table, one winner per size range (the section "Packed leaves, tiers and widths"). Done, with one judgement call: one leaf could go to 2^17 for a faster batch at 100,000 items (0.063 against 0.092) at the price of single inserts as slow as the array's.
7. Helpers, in the order of the goal: `upper_bound` kept (-28% to -61%), the cursor not kept (0% to 3%), `insert_sorted` kept (-20% to -36% up to 50,000 items, 0% to -5% above), the cached key not done (the owner's decision).
8. Still a drop-in: a `Gee.AbstractList<G>`; `test/TieredList-Test.vala` passes (14 tests: new ones for every layout, `upper_bound` and `insert_sorted`, differential against `Gee.ArrayList`, with small widths, repeated keys and reference counts); the application's tests pass in the benchmark image (`build-aux/bench/build.sh --test --overlay 58b8ff83 tiered-optimise joe/tiered-list/optimise` with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`, from the harness worktree: 6 of 6, `tiered-list` and `sorted-list` among them).
9. This report.

**Not done, and why**: wiring into `SortedList` (goal B; it would use `insert_sorted` for `add_sorted_batch` and could use `upper_bound` for its other searches); the cached key (the owner's); `insert(size, item)` is still 1.3 to 1.5 times the array (`add()` is level; sending one to the other made it slower); shrinking after many removals; `remove_indexes` at 1,000,000 items is 0.019 with two levels against 0.006 with three (both far under the array). **Surprises**: steps c2 to c6 were slower than the baseline at 1,000,000 items (below); the cell `get` at random at 1,000,000 items moves between runs with the state of the machine (the same old build 1.21 in one run and 1.52 in another), so three levels are on the edge of the 1.2 there, which is why two levels go up to 2^20.

**To rerun** (each takes the bench lock; 20 to 45 minutes for 7 rounds of all sizes):

```
# the final numbers: the list as it was, and the branch with and without insert_sorted
docs/sort-profile/run-tieredbench.sh /tmp/tb-final base=joe/sorted-list/tiered-vector "final=joe/tiered-list/optimise,modes=base+fused"
# a layout: constants replaced in a candidate
docs/sort-profile/run-tieredbench.sh /tmp/tb-x a=joe/tiered-list/optimise b=joe/tiered-list/optimise,FLAT_BITS=17 c=joe/tiered-list/optimise,SHORT_BITS=0
# fewer sizes or operations
SIZES="1000 1000000" RUNS=3 BENCH_GROUPS=batch,get docs/sort-profile/run-tieredbench.sh /tmp/tb-y ...
```

## What it was (`joe/sorted-list/tiered-vector`, read from the code)

- A `Gee.AbstractList<G>`, so it is a drop-in for `Gee.ArrayList<G>`. A tree of fixed height `TIERS` (3), every node has `2^width_bits` children (a leaf: that many items). The width starts at `width_bits = 4` (16 items per leaf, 4,096 items in all) and grows by one bit by **rebuilding** when the list is full (at 4k, 32k, 262k, 2M items).
- Every node is a circular array with an `offset`: position 0 of the node is in slot `offset`. Insert and remove shift **the shorter side** (the head if `index < count / 2`), by changing the offset of each child that is covered completely and moving one item across each boundary.
- Items are moved as raw pointers: a slot holds nothing or exactly one reference. `acquire`/`release` turn an item into an owned pointer and back through a one-item `scratch` array.
- Nodes are allocated when first used and are not freed until `clear()`.
- Batch operations: `insert_all_at`, `remove_range`, `insert_many(positions, items)`, `remove_indexes(indexes)`; above 1/64 of the list (`REBUILD_RATIO`) they rebuild the whole tree instead.
- Tests: `test/TieredList-Test.vala` (differential against a reference list, other element types, small widths via `with_width_bits`).

## Measured

**Micro (from the design doc; 1M items, microseconds, `Gee.ArrayList` / tiered):** get 0.25 / 0.29 (random), random insert 76 / 2.1, front insert 150 / 0.07, random remove 76 / 2.5, front remove 156 / 0.22, append 0.04 / 0.055. `get` in order and `foreach` level with Gee (6 to 8 ns per item). At 4M items random insert 308 / 3.6. The smallest width that holds the list is always the fastest (10k items: width 32 0.25 us per insert, 64 0.34 us), so starting wide only slows small lists.

**In the application** (3,000 small JPEGs imported, library monitor on, seeded libraries, medians of 3 interleaved runs; files per second; control is the array):

| Photos | Control | Tiered, 16-item leaves | Tiered, 128-item leaves | Hybrid (array to 32,768 items, tiered above) |
|---:|---:|---:|---:|---:|
| 0 | 1,733 to 1,749 | 1,650 to 1,664 | 1,609 | 1,716 |
| 100,000 | 1,598 | 1,594 | not run | 1,588 |
| 500,000 | 1,422 | 1,521 | not run | not run |
| 1,000,000 | 1,325 to 1,340 | 1,445 to 1,470 | 1,541 | 1,420 |

- The flush of an import (`flush_ready_sources`, which holds the sorted-list work) is flat with the tiered list (0.85 to 1.0 s from 0 to 1,000,000 photos) and grows from 0.73 s to 1.18 s with the array.
- At 0 photos the tiered list is **5% to 7% slower** than the array; the noise is about 2%. The profile at 0 photos puts all list code at about 1.4% of the samples and does not show where the rest is. Bigger leaves made 0 photos worse (flush 0.73 s array, 0.81 s 16-item leaves, 0.88 s 128-item leaves), as the micro-benchmark said they would.
- At 1,000,000 photos the sorted list was 12% of the main thread (13.6% under any `sorted_list` frame, 7% of that reference counting) before the change and about 1.2% after.

## The micro-benchmark (tieredbench, 2026-12-01)

`docs/sort-profile/tieredbench.vala` with `tieredbench-suite.vala.in`, run by `run-tieredbench.sh` and summarised by `summarize-tieredbench.py`; nothing of Shotwell. The element is a `GObject` with an integer key read through a method call; the comparator is held as `SortedList` holds it (an unowned delegate). For each N in 0, 1,000, 10,000, 50,000, 100,000, 1,000,000 and 4,000,000:

- `grow_batch` (N up to 100,000): the list grows from 0 to N by sorted batches of 200 items with keys at random; microseconds per batch.
- `batch`: at steady state, a sorted batch of 200 at random places into a list of N, 14 to 14,000 times (about 0.4 s timed per run); then `remove_indexes`, the same batch out again. The array does what `SortedList.add_sorted_batch` of `joe/import-v2` does (the search through `get()`, then insert from the back or rewrite from the first place, `REWRITE_COST_PER_MOVE` 128); the tiered list what `joe/import-v2-tiered` does (the same search, then `insert_many`). The sort of the batch itself is the same for both and is not timed. For the array, `remove_indexes` is the cheaper of removing from the back and closing the gaps in one pass.
- `get_seq`, `get_rand` (4,000,000 probes), `foreach`, `iterator` (`foreach (x in list)`): nanoseconds per item.
- `insert_*`, `remove_*` at the front, the middle and the back: chunks of 1,000 (100 above 100,000) in, then out; nanoseconds per item.
- `index_of` of an item at random (what `SortedList.remove(item)` and `contains` use, and what `DataSet` does for every remove: its `SortedList` has no comparator).

Each run is one process for one list and one N; 7 rounds, every round all sizes and all lists in an order that turns by one from round to round; the image is `shotwell-bench:p8`; every build and round holds `/tmp/shotwell-bench.lock` (macOS has no `flock(1)`, so the script takes the same `flock(2)` lock through Python). The cells are medians of the 7 runs. A checksum of the list after the batches has to be the same for every list. Raw data, summaries and the variants: `docs/sort-profile/results/tb-*`.

**Noise** (measured): the same build twice in one run (`base`, `base2`): the medians of a cell differ by 1.3% (median over all cells), 5.3% (90th percentile); on the real workload at N up to 50,000 by 0.5% to 1.7% (`tb-small`). The spread of the 7 runs within a cell is 5% to 15%. Machine: 18 cores, load average 1.4 to 3.5 during the runs (the docker VM, an editor and a call); no run was visibly disturbed.

### The list as it was (`tb-baseline`, `joe/sorted-list/tiered-vector` 089c769f), against `Gee.ArrayList`

| N | grow | batch | remove_indexes | get_seq | get_rand | foreach | iterator | insert/remove back | index_of |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | | 2.18 | 0.94 | | | | | | |
| 1,000 | 1.06 | 0.94 | 0.70 | 1.07 | 1.05 | 1.01 | 1.05 | 1.6 / 1.5 | 3.9 |
| 10,000 | 0.68 | 0.58 | 0.38 | 1.01 | 1.10 | 1.01 | 1.02 | 1.7 / 1.6 | 4.1 |
| 50,000 | 0.42 | 0.25 | 0.17 | 1.06 | 1.24 | 1.03 | 1.02 | 1.6 / 1.6 | 4.2 |
| 100,000 | 0.26 | 0.14 | 0.09 | 1.00 | 1.24 | 1.01 | 1.04 | 1.6 / 1.6 | 4.1 |
| 1,000,000 | | 0.044 | 0.015 | 1.02 | 1.21 | 1.00 | 1.01 | 1.0 / 2.0 | 4.2 |
| 4,000,000 | | 0.018 | 0.007 | 1.03 | 1.19 | 1.00 | 1.02 | 1.0 / 2.0 | 4.6 |

(Time against the array's; below 1 is faster.) The array's batch costs 32 us at 1,000, 1.5 ms at 100,000, 57 ms at 4,000,000; the tiered list's 30 us, 0.21 ms, 1.0 ms. So on the real workload the list was already faster from 1,000 items on; it was slower **only growing from 0 to 1,000** (6% to 10%) and for a batch into an empty list (2.2 times: 200 appends). Appending is 1.6 times slower than the array (26 ns against 16), `index_of` 4 times.

### The small-size cost (item 5): one candidate taken out at a time (`tb-small`)

Each candidate is the list with one thing changed (variants in `results/tb-small/variants/`): `norebuild` (`REBUILD_RATIO = 0`, never rebuild for a batch), `flat` (`TIERS = 1`: one circular array, so no three-level `get`; but its inserts move up to half the list with a loop), `noscratch` (an item becomes an owned pointer by `(owned)`, not through the one-item `scratch` array), `reuse` (a rebuild puts the items back into the nodes that are there instead of allocating a new tree). Against the array (base: 1.058 for growing to 1,000, the same build again 1.071):

| | grow 1,000 | grow 10,000 | batch 1,000 | remove_indexes 1,000 | get_rand 50,000 | remove at the back |
|---|---:|---:|---:|---:|---:|---:|
| base | 1.058 | 0.667 | 0.920 | 0.690 | 1.263 | 1.66 |
| norebuild | 1.938 | 1.065 | 1.805 | 2.928 | 1.244 | 1.69 |
| flat | 0.948 | 0.539 | 0.811 | 0.452 | 1.019 | 1.49 |
| noscratch | 1.062 | 0.695 | 0.927 | 0.600 | 1.263 | 1.12 |
| reuse | 0.977 | 0.526 | 0.813 | 0.414 | 1.265 | 1.72 |

Measured: (1) the rebuild is not the cost, it is what makes a small list fast: without it growing to 1,000 is 1.9 times the array. (2) The cost of growing a small list is the **allocation of a new tree on every rebuild** (`reuse` takes 8 points of the 6% off) and the **three-level descent** (`flat` takes 11 points off); either one alone brings it under the array. (3) The `scratch` array costs a reference taken and dropped on every item that comes out (remove at the back 33 ns to 22, `remove_indexes` of an empty list 3.2 us to 2.0); it does not change the batch. (4) `index_of` is 2.5 to 6 times the array in every candidate: it goes through `get()`, three levels and a reference for each item.

**The benchmark does not show a cost of the size the application showed.** At 0 photos the application's flush was 80 ms slower over 14 flushes, 5.7 ms a flush; the batch itself into a list of up to 3,000 items costs about 30 to 60 us on either list, and the whole difference between the lists on it is a few microseconds. So the 5% to 7% in the application is not in the batch path. Read from the code: `DataSet` keeps a `SortedList` with no comparator, so `DataSet.remove` and `index_of` (`locate`) scan the list, through `TieredList.index_of` (4 to 6 times slower than the array here) or through `SortedList.locate`'s own loop of `get()` (1.05 to 1.26 times); a few hundred such scans of a few thousand items in a flush would be milliseconds. **Guess, not measured in the application**: the cost is in linear scans of lists that are not sorted. Making `index_of` and `get` as fast as the array's is in the steps below; whether it is enough is for the application run (goal B).

### The steps (`tb-steps`, branch `joe/tiered-list/optimise`, one commit each)

All against `Gee.ArrayList` in one interleaved run of 7 rounds; c1 with the old layout, c2 to c8 with `FLAT_BITS = 14` (one leaf up to 16,384 items, a three-tier tree above, leaves and nodes growing together), c8f0/c8f12/c8f16 the last step with `FLAT_BITS` 0, 12 and 16. Checksums the same for all.

| Step (commit) | What it changes | The cells it moves (before -> after) |
|---|---|---|
| c1 `dd2561e6` | layout: height, leaf width, node width; one leaf when small (off by default) | same tree: get at 1,000 1.05 -> 1.18, growing to 1,000 1.06 -> 1.13 (a cost of the general descent, gone once small lists are one leaf) |
| c2 `9822f97b` | `memmove` in the leaves (and `FLAT_BITS 14` from here) | grow 1,000 1.13 -> 0.93; batch 1,000 0.99 -> 0.80; get 1,000 1.18 -> 1.01; insert in the middle at 1,000 1.43 -> 1.04, at 10,000 0.41 -> 1.03 (one leaf moves up to half the list, as the array does; the tree does not) |
| c3 `1258afde` | a batch into one leaf in one pass | batch 10,000 0.42 -> 0.33; `remove_indexes` 10,000 0.20 -> 0.05 |
| c4 `938dd3ed` | no `scratch` array | remove at the back 1.63 -> 0.99; `remove_indexes` of an empty list 0.91 -> 0.55 |
| c5 `34a4e22a` | rebuild into the nodes that are there | grow 1,000 0.95 -> 0.91 (in the tree layout 1.06 -> 0.98, `tb-small`) |
| c6 `76a6c72d` | insert and remove at the back without a shift | within the noise on most cells |
| c7 `bb2ad19c` | shifts of a run without allocating | batch 50,000 0.26 -> 0.17, 1,000,000 0.057 -> 0.038, 4,000,000 0.020 -> 0.015; `remove_indexes` 1,000,000 0.027 -> 0.009 |
| c8 `a497a410` | `index_of` through the leaves; the iterator keeps its leaf | `index_of` about 5 -> 0.5 at every size; iterator within 5% before and after |

After c8 (with `FLAT_BITS 14`): the real workload is faster than the array at every size from 1,000 on (grow 0.91 at 1,000, 0.44 at 10,000, 0.28 at 50,000, 0.18 at 100,000; batch 0.76, 0.33, 0.18, 0.10, 0.038, 0.016), `get` in order, `foreach` and the iterator within 5% everywhere. Not yet met: a batch into an empty list (200 appends) **1.54** times the array (append 1.4 times: 22 ns against 16), and **`get` at random in the tree 1.3 to 1.6 times** the array from 50,000 items on (1.47 at 1,000,000 in this run; the same build measured 1.21 in `tb-baseline` and 1.52 here, so this cell depends on what else is in the caches: the array stayed at 70 ns, the tiered list went from 85 to 108).

Why `get` at random costs more (read from the code): every level of the tree is two dependent loads, the `Node` object and then its array, and the leaf is a `Node` of its own; a random `get` in a large list misses in the cache on the leaf's `Node`, its slots and the item, the array only on its slot and the item. c9 (below) keeps the leaves under a node of height 1 in one block of that node, with their offsets in an array of the node, so a leaf is not an object.

### Packed leaves, tiers and widths (item 6; `tb-tiers`, `tb-tune`)

`tb-tiers` (5 rounds, N from 50,000; c8 against c9, which keeps the leaves under a node of height 1 in one block of it, commit `f3751655`): with three tiers c9 takes `get` at random from 1.38 to 1.06 of the array at 1,000,000 items and from 1.61 to 1.17 at 4,000,000, and the batch from 0.039 to 0.033 at 1,000,000. In the same run: leaves fixed at 128 items (`LEAF_BITS 7`) better at 100,000 (batch 0.084 against 0.096) and worse at 4,000,000 (insert in the middle 0.007 against 0.004); two tiers with leaves fixed at 512 bad above 1,000,000 (batch 0.046 at 4,000,000, insert in the middle 0.14); `REBUILD_RATIO 256` the same as 64 within the noise (with one leaf up to 16,384 items a batch of 200 is never 1/64 of a tree).

`tb-tune` (7 rounds, all sizes): c9, c10 (append without `insert()`, commit `2eb3c4eb`) and c11 (two levels up to `2^SHORT_BITS`, commit `35c64dbe`) with `FLAT_BITS` 12, 14, 16 and `SHORT_BITS` 0 (three levels), 20, 30 (two levels always). c10 takes a batch into an empty list from 1.53 to 0.99 of the array. Against the array:

| N | layout | batch | `remove_indexes` | grow | get_rand | get_seq | insert middle | the other layouts |
|---:|---|---:|---:|---:|---:|---:|---:|---|
| 0 | one leaf | 0.99 | 0.55 | | | | | all the same |
| 1,000 | one leaf | 0.77 | 0.24 | 0.91 | 1.03 | 1.00 | 1.03 | all the same |
| 10,000 | one leaf | 0.32 | 0.04 | 0.45 | 1.01 | 1.00 | 1.00 | `FLAT_BITS 12` (a tree): batch 0.37, insert 0.34 |
| 50,000 | one leaf (`FLAT_BITS 16`) | 0.10 | 0.014 | 0.16 | 1.03 | 0.99 | 1.00 | tree of two: batch 0.15, get_rand 1.10 to 1.12, insert 0.12; of three: 0.15, 1.27, 0.10 |
| 100,000 | two levels | 0.091 | 0.038 | 0.12 | 1.11 | 1.01 | 0.070 | three levels: 0.094, get_rand 1.30, insert 0.061 |
| 1,000,000 | two levels (`SHORT_BITS 20`) | 0.043 | 0.019 | | 1.05 | 1.00 | 0.050 | three levels: batch 0.032, get_rand 1.22, insert 0.008 |
| 4,000,000 | three levels | 0.013 | 0.003 | | 1.20 | 1.01 | 0.004 | two levels: 0.023, get_rand 1.03, insert 0.038 |

**The winners** (commit `35c64dbe`): one leaf up to 2^16 items (`FLAT_BITS 16`), a tree of two levels up to 2^20 (`SHORT_BITS 20`), of three (`TIERS 3`) above; leaves and nodes as wide and growing together (`LEAF_BITS 0`); `REBUILD_RATIO 64`; `START_BITS 4` (16 items; 6 and 8 are measured in `tb-helpers`). The reasons: one leaf is the fastest real workload and `get` up to 65,536 items and is never slower than the array (a single insert in the middle costs what the array's does, 3.5 us at 50,000, against 0.4 us for a tree); two levels are what keeps `get` at random at 1,000,000 under 1.2 times the array (1.05; three levels measured 1.06 in `tb-tiers` and 1.22 here, so three levels are on the edge of the goal); above 2^20 three levels win the real workload (0.013 against 0.023) and the single inserts (1.1 us against 10.8 us). `get_rand` with three levels at 4,000,000 is 1.20, which the goal does not bound. `insert(size, item)` (not `add`) stays 1.3 to 1.4 times the array; a variant that sends it to `add()` is in `tb-helpers`.

### Helpers that use the structure (item 7; `tb-helpers`)

One build with all three (`upper_bound`, `upper_bounds`, `insert_sorted`) and the layout of `35c64dbe`; the benchmark's modes: `base` (the search of `SortedList` through `get()`, then `insert_many`), `ub` (`upper_bound(item, cmp, low)` for each item, then `insert_many`), `cursor` (`upper_bounds(batch, cmp)`: the same, with the search path kept from one item to the next), `fused` (`insert_sorted(batch, cmp)`). Against the array, and each against the one before:

| N | base | ub | cursor | fused |
|---:|---:|---:|---:|---:|
| 1,000 | 0.776 | 0.355 (-54%) | 0.349 (-2%) | 0.227 (-36% against ub) |
| 10,000 | 0.332 | 0.129 (-61%) | 0.125 (-3%) | 0.098 (-24%) |
| 50,000 | 0.099 | 0.045 (-55%) | 0.044 (-2%) | 0.036 (-20%) |
| 100,000 | 0.092 | 0.059 (-36%) | 0.058 (-2%) | 0.056 (-5%) |
| 1,000,000 | 0.043 | 0.031 (-28%) | 0.031 (0%) | 0.031 (0%) |
| 4,000,000 | 0.013 | 0.008 (-38%) | 0.008 (0%) | 0.008 (0%) |
| grow to 1,000 | 0.904 | 0.510 | 0.495 | 0.319 |

Kept: `upper_bound` (`62785891`) and `insert_sorted` (`ad792ea9`, which keeps the search path for the whole batch inside). Not kept: `upper_bounds`, the cursor as a function of its own (0% to 3%). Not done: the cached integer key per slot (the owner's decision; with the search now 28% to 61% cheaper it is a smaller share of the batch than it was). In the same run: `START_BITS` 6 and 8 the same as 4 within 1% everywhere (kept 4); `insert(size, item)` sent to `add()` slower (1.5 to 1.8 against 1.3 to 1.6; not kept); one leaf up to 2^17 (`flat17`): at 100,000 items a batch 0.063 against 0.092 and `get` at random 1.07 against 1.12, but an insert in the middle 1.00 of the array against 0.070 (7 us against 0.5). **Not kept, a judgement and the owner's to change**: above 65,536 items one leaf makes every single insert and remove cost what it costs in the array, which is what the tiered list is there to avoid; the batch is already 11 times faster than the array with the tree.

### A surprise: steps c2 to c6 were slower than the baseline at 1,000,000 items

In `tb-steps` the real workload at 1,000,000 items was 0.054 to 0.057 of the array for c2 to c6 against 0.042 for the list as it was (and `remove_indexes` 0.027 against 0.015); c7 (no allocation in the shifts of a run) took it to 0.038, below the baseline, and every later step is lower still (0.031 at the end). This is one of the stop conditions of the goal; it was seen only when the whole run was read, after the commits were made, and the stack as a whole is not slower. Not investigated: the only change of c2 in a tree is the memory moves inside a leaf (`move_slots`), so the guess is the call and the loop over the parts for moves of a few slots, against an inline loop.

## Open: things to try (D), roughly in order (as written before the optimisation; 1 to 3 are done above)

1. **Find the small-size cost.** A micro-benchmark that repeats the real shape: a sorted batch of about 200 items at random positions into a list of N items, N from 0 to 4,000,000, GObject items, with reference-count operations counted. The gap at N under 50,000 is real and unexplained; candidates are the rebuild on almost every flush while the list is under 12,800 items (a batch of 200 is more than 1/64 of the list), the three-level `get`, the one-item `scratch` indirection of `acquire`/`release`, and allocation.
2. **Tiers 1, 2 and 3.** `TIERS` is a constant and the code is written for any height; leaf widths of 4,096 (1 tier, one circular array), 512 (2 tiers, seq's one level of buckets) and 128 or 16 (3 tiers). Worktrees `joe/import-v2-tiers1` and `joe/import-v2-tiers2` (not built) have the constants changed. A flat mode inside the list for small sizes is the alternative to a hybrid in `SortedList`.
3. **Helpers that use the structure** (the sorted list searches from outside today: each probe is `get(i)`, three levels, a reference taken and dropped, two comparator calls):
   - a tree-aware `upper_bound(item, cmp)`: bisect the root's children by the first item of each, then the next level, then the leaf; no repeated descent, no reference traffic;
   - a cursor that remembers its leaf, for a sorted batch whose next position is at or after the last (the galloping search, at the leaf level);
   - a fused `insert_sorted(batch, cmp)` that finds each position with the cursor and inserts as it goes, with no positions array and no copy of the batch into a `Gee.ArrayList`;
   - last, a cached integer sort key per leaf slot, so that a probe is a memory read; the catch is a key that goes stale when an item's exposure time changes without the list being told.
   Expectation: search and batch placement are about 2% to 4% of the main thread at 1,000,000 photos (`sorted_list_add_sorted_batch` 11 and `data_collection_real_add_many` 18 of 473 samples), so a few percent in the application at most.
4. Other: shrinking the tree after many removals (emptied nodes stay), a size hint for the constructor, a `get_range(start, length)` only if the views read windows, `foreach` that is as fast as the array (it is level at 6 to 8 ns per item now).

## References

- seq `tiered_vector` (Thermadiag/seq, `docs/tiered_vector.md`): one level of buckets of about sqrt(n) items, a power of two, 64 at the start (less for large elements), recomputed as the vector grows, each bucket a circular buffer; a middle insert moves at most half a bucket and carries one item to the next bucket; `for_each` offered as faster than iterators; no timings and no flat mode for small sizes.
- mettienne/tiered-vector (`include/templated_tiered.h`): tiers fixed at compile time (the README suggests four, leaves of 512), per-node offsets, leaf shifts as `memmove` in at most two segments, shorter side moved, lazy allocation; "not intended for production use"; about half the access speed of a flat vector at 10^8 elements; no timings at smaller sizes.
- Bille, Christiansen, Ettienne, Gortz, "Fast Dynamic Arrays", ESA 2017 (arXiv:1711.00275): the engineered tiered vector of the design; the paper was not read for this file.
- Goodrich and Kloss, "Tiered Vectors" (cs.brown.edu): a scan with no text layer, not read.

## Branches (local unless noted; see the handoff)

`joe/tiered-list/optimise` (worktree `../shotwell-tlopt`): the list optimised, 13 commits on `joe/sorted-list/tiered-vector`, nothing uses it; no pull request.

`joe/sorted-list/tiered-vector` (PR 62, pushed, stacked on PR 61): the list alone, nothing uses it. `joe/import-v2-tiered`: wired into `SortedList` on top of `joe/import-v2`. `joe/import-v2-tiered7`: leaves of 128 first. `joe/import-v2-hybrid`: array up to 32,768 items, tiered above (not worth keeping). `joe/import-v2-tiers1`, `joe/import-v2-tiers2`: prepared, not built.
