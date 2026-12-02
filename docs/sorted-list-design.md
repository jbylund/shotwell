# SortedList: faster removal, and a tiered vector underneath

Status: design only, nothing implemented. Written 2026-12-01 to pick the work up later.

Related: fork PR #60 (`joe/gitlab/sorted-list-merge-add`, worktree `~/scratch/shotwell-sortadd`) made batch add cheap. This note covers the other half (removal) and a possible change of the backing store.

## Where the cost is today

`SortedList<G>` wraps a `Gee.ArrayList<G>` ([src/SortedList.vala](../src/SortedList.vala)). The only big user is `DataSet` ([src/core/DataSet.vala](../src/core/DataSet.vala)), which backs every `ViewCollection` (the Photos page has 60k to 100k items).

| Operation | Cost now |
|---|---|
| `get_at(i)` | O(1) |
| `add` (one item) | binary search + memmove of the tail |
| `add_all` (batch) | after #60: sort the new items, gallop to the places, insert from the back or rewrite once |
| `remove(item)`, `DataSet.remove()` | `Gee.ArrayList.remove`: linear `index_of` with the equality function, then memmove |
| `remove_all(items)` | same, once per item (O(n·m)) |
| `index_of` / `locate(item, false)` | binary search by the comparator (already cheap) |
| `resort_item` | `locate(item, true)` is a linear scan, then insert + remove_at |

The memmove of 100k pointers (about 800 KB) is 15 to 40 µs and depends on the position. #60 measured up to 1.1 ms for 75 inserts at the front of a 100k list.

## Part 1: replace the linear scan with the bisection search

This is small, independent of everything below, and a candidate for upstream (GNOME/shotwell).

### Why it is valid for DataSet

`DataSet.comparator_wrapper` breaks ties with the order-added ordinal ([DataSet.vala:47-60](../src/core/DataSet.vala#L47-L60)), so the comparator is a total order over the objects in the set. A binary search for an object therefore lands on exactly that object, with no scan through an equal run. `DataSet.index_of` already relies on this through `locate(object, false)`.

### Change

```
remove(item):
    if cmp == null:                     // DataSet starts with cmp == null until a comparator is set
        return list.remove(item)        // unchanged
    idx = binary_search(item, direct_equal)
    if idx < 0:
        idx = linear locate(item)       // key may have changed since insert (an "altered" item)
    if idx < 0:
        return false
    list.remove_at(idx)
    return true
```

Points to check or test:

- **`cmp == null`:** `DataSet.list` is constructed with no comparator. Until `resort()` sets one, removal has to stay linear (or the list is in insertion order and the item is found by ordinal; not worth it).
- **Altered items:** if an item's sort key changed after it was inserted and before it is removed, the bisection misses or lands elsewhere. The linear fallback keeps the old behaviour; the only cost is that the miss case is now O(log n) + O(n) instead of O(n). `binary_search` must verify with `equal_func`, as it does now, and not return a different object that compares equal.
- **Possible latent bug in `binary_search`:** it starts with `max = list.size` (exclusive) and then does `max = mid - 1` (inclusive). Searching for an item greater than every item can reach `list.get(size)`. Write a test for the bound before relying on it: empty list, one item, target below the first, above the last, between two items, and equal-comparing items.
- **`remove_all`:** see Part 2; for the upstream PR it is enough to loop over the new `remove()` instead of Gee's `remove_all`.
- **Test:** compare against a reference (`Gee.ArrayList.remove` on a copy) for removals at the front, back, middle, missing items, and altered items, with and without ties in the user comparator.

### Expected gain

Removal goes from O(n) comparisons of the equality function (a pointer compare, cheap but 100k of them, and cache-unfriendly) to about 17 comparator calls. The memmove stays. Measure first with the Photos-page comparator on 100k items (the harness from #60 can be reused).

## Part 2: batch removal (mirror of #60)

`remove_all(items)` with m items:

- **Few items:** locate each by bisection, sort the indices, remove from the back so earlier indices stay valid.
- **Many items:** put the victims in a hash set and compact the list in one pass, O(n) however large m is.
- **Choosing between them:** cost model `m · (log n + average tail move)` against `n` rewritten with reference counting. Reuse `REWRITE_COST_PER_MOVE` from #60 (a memmove costs about 128 times less per item than a rewrite that takes a reference).

DataSet's own `hash_set` already answers "is it in here" in O(1); only the position is expensive.

## Part 3: tiered vector as the backing store

Paper: Bille, Christiansen, Ettienne, Gørtz, "Fast Dynamic Arrays", ESA 2017, arXiv:1711.00275. An engineered tiered vector (Goodrich and Kloss) with more than two tiers.

### Structure

- Fixed height of `l` tiers (3 is the practical choice), width `w ≈ n^(1/l)` at every node, powers of two so index math is shifts and masks.
- A leaf holds its elements in a circular buffer of size `w`. An internal node holds only an offset `off(v)`, and its sequence is the circular shift by `off(v)` of its children's concatenation. Capacity of a node is `w^(height+1)`.
- `get(i)`: at each internal node `i' = (i + off) mod cap`, descend into child `i' / cap(child)` with index `i' mod cap(child)`; at the leaf read `elems[(i + off) mod w]`. That is `l` hops.
- `insert(i, e)` shifts the range `[i, end)` right by one. Fully covered middle children only get `off - 1` (O(1) each); the element that falls off the end of one child becomes the first element of the next. Only the two boundary children recurse. `delete(i)` is the same operation inverted.

### Bounds and measurements (paper, 10^8 ints, i7-4770)

- Access: Θ(l), about 34 ns against 22 ns for `std::vector`.
- Insert and delete: O(2^l · n^(1/l)), position independent. Random insert 1.8 µs against 21,675 µs for a vector.
- Extra space: Θ(n^(1-1/l)) for the pointer-based layouts.
- Not stated in the paper: whether insert/delete are worst-case or amortized (global rebuilding is used to keep `w = Θ(n^ε)`).
- The paper's own caveats: one CPU, one compiler, and the vector insert numbers were from 10^4 operations rather than 10^6.

### What it changes for Shotwell

- **Insert and remove at any position** cost a few hundred ns at 100k items instead of up to 40 µs. This removes the position-dependent cost left in #60 (the 1.1 ms front-insert case).
- **#60's rewrite-versus-insert heuristic mostly goes away:** inserting moves about `l` boundary elements, not the tail. The "rewrite once" branch and `REWRITE_COST_PER_MOVE` can be deleted for single inserts. The batch path may still win for very large batches.
- **`get_at` gets slightly slower** (3 hops against one load). Only worth it if the view code does not call `get_at` in a tight loop; check `ViewCollection` iteration and `DataSet.get_at` callers first.
- **Gee interface:** `iterator()`, `foreach`, `read_only_view`, `to_array`, `copy` all delegate to the `ArrayList` today. A tiered store needs its own iterator and read-only view (moderate work), or an adapter that exposes it as `Gee.List<G>`.
- **Reference counting:** Gee's `ArrayList` of owned references takes a reference on each element written. The circular-buffer moves should be raw pointer moves (like Gee's memmove-based insert), not `set()`, so the store needs to handle `G` ownership itself in Vala (use `G*` storage with explicit ref/unref at insert/remove only).

### Other ways to find an element (not recommended yet)

- A hash map from object to leaf, so the index is the leaf's rank (walk up `l` levels) plus the offset within the leaf. The cost is a map update for every element that crosses a leaf boundary on insert, so it trades slower inserts for faster removal. Only consider if profiling shows the comparator calls in the bisection dominate.
- A caller-supplied index hint (many removals start from a view that already knows the position). Needs a survey of the callers.

## Order of work

1. Part 1 as its own small branch off `mainline` (the upstream candidate), with the `binary_search` bound test. Measure on the Photos-page comparator at 100k.
2. Part 2 on top of the #60 branch, since it shares the cost model and test harness.
3. Part 3 as a standalone `TieredList<G>` first (`get`, `insert`, `remove_at`, `size`, fixed 3 tiers, power-of-two widths) with a micro benchmark against `Gee.ArrayList` at 1k to 1M items for random, front and back inserts and removes, and for `get`. Swap it into `SortedList` only if it wins in the 60k to 100k range and the Gee interface work is acceptable.

The memmove at 100k items is only 15 to 40 µs, so at that size Part 3 may not matter outside the batch-insert case. The benchmark decides it, and it has to include 1M (see below).

## Scale: design for 1M+ items, not only 100k

The author's own Photos page has 100k items, but some users will have 1M or more. Everything above that is linear in n grows ten times, and tiered vectors grow far less:

| Operation | 100k | 1M (estimate, to be measured) | Growth |
|---|---|---|---|
| Linear `index_of` in `remove()` | 100k pointer compares | 1M pointer compares, cache-unfriendly | 10x |
| Bisection | about 17 comparator calls | about 20 comparator calls | about 1.2x |
| Memmove for one insert or remove (8 bytes per item, half the list on average) | 15 to 40 µs | 150 to 400 µs, up to about 1 ms at the front | 10x |
| Tiered vector insert or remove (`w ≈ n^(1/3)`: about 46 at 100k, about 100 at 1M) | well under 1 µs | about 1 µs | about 2x |

Consequences for the plan:

- **Part 1 matters more, not less:** the linear scan is the term that grows with the library, and the bisection removes it. Measure at 100k and 1M.
- **Part 3 stops being marginal:** a single removal at the front of a 1M list costs hundreds of microseconds in the memmove, and a batch of 75 inserts at the front costs tens of milliseconds even with #60's galloping. Removing a selection of 10k photos is 10k memmoves of up to 8 MB each unless the compaction path (Part 2) is taken.
- **Part 2's crossover moves:** with a larger n the single-pass compaction wins for fewer victims. The crossover must be measured at both sizes rather than taken from #60's constants, which were measured up to 100k.
- **Part 3 benchmark sizes:** 10k, 100k, 1M and 4M items, for `get`, random insert, front insert, back insert and remove. At 4M, check that 3 tiers is still right (`w` of about 160) or whether a fourth tier pays.
- **Memory:** the paper's lazy layout adds Θ(n^(2/3)) extra space, which is small. The implicit layout allocates Θ(n) up front. Prefer the lazy layout so an empty library costs nothing.
- **`get_at` cost:** three hops against one load matters more when the view scrolls through 1M items. Check `ViewCollection` and `DataSet.get_at` callers for tight loops, and measure `get` on a 1M list, where cache misses already dominate the flat array and the gap should shrink.
- **Test data:** the existing 60k-photo library profile (from the page-switch work) is too small to show this. Use a synthetic 1M-item `DataSet` with the Photos-page comparator.

## Status 2026-12-01

Part 1 is fork PR #61 (https://github.com/jbylund/shotwell/pull/61, `joe/gitlab/sorted-list-bisect-remove`, worktree `../shotwell-sortrm`): bisection `remove()` and the `binary_search` bounds fix. One removal at 10k, 100k and 1M items: 17x, 64x and 184x faster (3.2, 7.8 and 82 us).

Part 3 is built and pushed: draft fork PR #62 (https://github.com/jbylund/shotwell/pull/62, base `joe/gitlab/sorted-list-bisect-remove`), `joe/sorted-list/tiered-vector` (worktree `../shotwell-tiered`, based on the #61 branch), three commits.

- `src/TieredList.vala`: three tiers, width 16 to start (4096 items), doubling when full, lazily allocated nodes, items moved as raw pointers (a slot holds nothing or exactly one reference). It is a `Gee.AbstractList`, so `read_only_view`, `to_array`, `add_all`, `remove_all`, `retain_all`, iterators and `slice` work.
- Reading (ns per item, 10k to 1M items): `get(i)` in order and `foreach` are the same as Gee.ArrayList (6 to 8 ns); a random `get` is 0.25 us on Gee and 0.29 us on the tiered list at 1M items (about 15% slower, 3% at 100k, 1% at 4M), an append 0.040 against 0.055 us.
- Single operations (microseconds, 1M items, Gee.ArrayList against tiered): get 0.25 / 0.29, random insert 76 / 2.1, front insert 150 / 0.07, random remove 76 / 2.5, front remove 156 / 0.22, append 0.04 / 0.055. At 4M items random insert is 308 / 3.6.
- Batches: a range moves by k places for the same cost as by one (covered nodes change their offset by k and swap k items). `insert_all_at` / `remove_range` do a run in one descent. `insert_many(positions, items)` and `remove_indexes(indexes)` go run by run from the back. Above 1/64 of the list they take every item out and rebuild the tree. 1M items: insert 75 scattered 5.5 ms / 0.25 ms, remove about 20,000 scattered 1450 ms / 5 ms, a run of 10,000 735 ms / 2.5 ms.
- Initial width: measured at 1k to 1M items, the smallest width that holds the list is always the fastest (10k items: width 32 0.25 us per insert, 64 0.34 us). Starting wide would only slow small lists, and growth is a rebuild at 4k, 32k, 262k and 2M items, so the default stays 16 and the list grows on demand.
- `TieredList` could take a size hint to build the right width at once; not needed so far.

Not done:

- The swap into `SortedList` (needs the batch add of #60 reworked: with these operations the galloping search finds positions and `insert_many` does the moving, the `REWRITE_COST_PER_MOVE` choice goes away; `remove()` and `remove_all()` use `remove_indexes`).
- A comparison with the real Photos-page comparator and `DataSet` (get_at in view code, iteration).
- Shrinking after many removals; nodes that have been emptied stay until `clear()`.
- A batch that descends once with different shift amounts per region (a real multi-shift). The run-by-run version already costs about 1.3 us per item at 1M for scattered inserts; consider only if profiling shows it matters.
- The REBUILD_RATIO of 64 was set from one set of runs (insert crossover about n/125, remove about n/60); re-measure with the real comparator.

### Part 1 with the Photos-page comparator (2026-12-01, on power)

`docs/sort-profile/removebench.vala` + `run-removebench.sh WORKTREE OUTDIR`: upstream's `SortedList` against the one of #61 (container, `shotwell-bench:p8`, valac -O2), comparator of the exposure time sort of the Photos page (DateTime compare, filename tiebreak, `DataSet` wrapper; about one photo in ten shares the second of the one before). Microseconds per removed item, median of 5 runs (3 at 1M); `remove_all` is of a batch of k scattered photos.

| Photos | remove one: old / new | speedup | remove_all, k = 100: old / new | speedup |
|---|---|---|---|---|
| 1,000 | 2.15 / 0.41 | 5x | 2.20 / 0.42 | 5x |
| 10,000 | 17.7 / 1.15 | 15x | 22.6 / 1.10 | 21x |
| 100,000 | 218 / 8.3 | 26x | 213 / 8.2 | 26x |
| 1,000,000 | 2,219 / 71 | 31x | 2,163 / 74 | 29x |

The integer-key figures of the PR text (17x, 64x, 184x) are larger because that comparator is much cheaper, so the scan is a larger part of the old cost and the 17 comparator calls a smaller part of the new one. With the real comparator the new cost is about 17 comparisons of about 0.4 us plus the memmove. `remove_all` is a loop of `remove()` and costs the same per item; a batch removal in the tiered list (`remove_indexes`) is where that changes.

### #60 on upstream master (2026-12-01, on power, other containers idle)

`p8.sh` (PAD=1, MONITOR=0), 3,000 JPEG import into 0 and 100,000 photos, upstream master `50284cf0` + bench harness, with and without #60 (`add60-e8171fa5` / `up-base50284cf0` in the builds volume), three runs each taken alternately. 0 photos: 380 files/s (363 to 386) against 368 (346 to 589), no change. 100,000 photos: 229 files/s (201 to 262) against 345 (310 to 352), 1.5x; main thread 5.61 ms per file against 1.60 (1.27 and 1.23 with 0 photos). 100,000 against 0 photos: -40% on upstream, -6% with #60. Posted as a comment on fork PR #60, which also has the updated description. Driver: `run-ab.sh` in the session scratchpad (not saved); the commands are `build.sh --overlay joe/bench NAME REF` and `docker run -e PAD=1 -e MONITOR=0 ... p8.sh BUILD OUT "0 100000"`.

### Where the time of "Remove From Library" goes (2026-12-01)

Profile (perf, frame pointers, 999 Hz) of removing 3,000 photos from a library of 60,200 in the whole app (driver: `SHOTWELL_BENCH_REMOVE`, temporary local branch `tmp/bench-remove-driver`; the kept 60k library of `run.6TRj8A`, restored from a hardlink copy before each run, takes 20 s per run): 57% of the samples of the removal are under `g_signal_handlers_disconnect_matched` and 29% under `g_closure_invalidate`, 14% anything else. Cause: every `Thumbnail` connects two handlers to the singleton `Tag.global` and disconnects them in its destructor, and GLib scans all handlers of the object for each disconnect (60,000 thumbnails, 120,000 handlers). `SortedList.remove()` is not visible in the profile.

Fix (fork PR #65, branch `joe/gitlab/thumbnail-tag-handlers`, one commit, +26/-3 in `src/Thumbnail.vala`): connect only while exposed. 3,000 photos: 14.8, 15.8, 15.3 s before, 2.3, 2.7, 2.6 s after; 20 single removals 189 to 241 ms before, 30 to 35 ms after. With the fix in, #61 shows in the whole app: 1.76, 1.60, 1.46, 1.78 s without it and 0.97, 0.98, 0.95, 1.03 s with it (same batch of runs, interleaved). Before the fix, #61 made no measurable difference (12.6 to 14.7 s against 13.7 to 15.5 s). So #61 has a visible effect only on top of #65. A hub handler (one connection to `Tag.global`, a hash set of exposed thumbnails) is described in a comment on #65.

## Next steps

Pushed: `origin/joe/sorted-list/tiered-vector` (3 commits on top of the #61 branch), draft fork PR #62 (https://github.com/jbylund/shotwell/pull/62), stacked on #61, nothing uses it yet.

1. Land #61 (bisection `remove()`), the upstream candidate. Rebase the tiered branch when it merges. #60 and #61 both add `test/SortedList-Test.vala` and a `test/meson.build` entry, so whichever goes second needs a trivial conflict resolution.
2. Swap `TieredList` into `SortedList` (new branch off the tiered branch, or off #60 once the tiered branch is rebased onto it):
   - replace `Gee.ArrayList<G> list` with `TieredList<G>`; `read_only_view`, `to_array`, `copy` and the iterators then come from the `Gee.AbstractList` base;
   - `add_sorted_batch`: keep the sort of the new items and the galloping search for the positions (from #60), then call `insert_many(positions, items)` instead of inserting from the back or rewriting; delete `REWRITE_COST_PER_MOVE`; keep `MERGE_SORT_RATIO` only if the measurements still want a merge sort for a batch much bigger than the list (`insert_many` already rebuilds above 1/64 of the list);
   - `remove_all`: find the index of each item by bisection (as in #61), sort the indexes, call `remove_indexes`; items that are not where the comparator puts them go through the scan as now;
   - `resort_item`: `remove_at` + `insert` are now cheap, no change of logic needed;
   - add a size hint to the `TieredList` constructor only if the rebuilds on growth show up in a profile.
3. Add `src/TieredList.vala` to `src/meson.build` (the unit test already builds it).
4. Measure on the real thing before going further: a synthetic 1M-item `DataSet` with the Photos-page comparator (import flush of 75, selection delete of 10k, `get_at` in a scroll loop, page switch). Compare `joe/composite` with and without the swap. Re-measure `REBUILD_RATIO` (64) with the real comparator.
5. Decide where it goes: the tiered list is a larger change than #60 and #61, so it is a fork-only/composite candidate first; for upstream it needs the measurements from step 4 and probably a note to the maintainers on the added code (about 700 lines with the iterator and batch operations).
6. Reads of a window: `foreach()` now goes through the leaves (10.4 to 6.3 ns per item at 10k, level with Gee). An iterator that remembers its leaf was tried and did not help (7.4 against 7.6 ns): taking and dropping the item's reference costs most of the 7 ns, so the descent is not the cost. A `get_range(start, length)` would be the same loop as `foreach()`; add it only if the view code reads windows. Lesson: a run of positions ends at the end of every node on the way down, not only the leaf (the first version got that wrong and a differential test found it).
7. Smaller things, when they matter: shrink the tree after many removals (nodes that were emptied stay until `clear()`); a size hint for the constructor; a real multi-shift for scattered batches (about 1.3 us per item at 1M now).
