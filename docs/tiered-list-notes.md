# TieredList: running notes (started 2026-12-01)

The list that holds the items of a `SortedList`: a tiered vector, so that inserting or removing anywhere costs about the same instead of moving everything after the item. This is the working file for whoever optimises it. Older material: `sorted-list-design.md` (Part 3, the design and the first micro-benchmarks). Application results: `library-size-profile-notes.md` ("The sorted list on a tiered list"). Overview of the surrounding work: `library-size-handoff.md`.

## What it is (read from `src/TieredList.vala`)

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

## Open: things to try (D), roughly in order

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

`joe/sorted-list/tiered-vector` (PR 62, pushed, stacked on PR 61): the list alone, nothing uses it. `joe/import-v2-tiered`: wired into `SortedList` on top of `joe/import-v2`. `joe/import-v2-tiered7`: leaves of 128 first. `joe/import-v2-hybrid`: array up to 32,768 items, tiered above (not worth keeping). `joe/import-v2-tiers1`, `joe/import-v2-tiers2`: prepared, not built.
