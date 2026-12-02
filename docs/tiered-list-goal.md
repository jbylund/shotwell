# Goal: make the tiered list as fast as the array for small lists and far faster for large ones

For the engineer (or agent) who carries this out. Read this first. The list is `src/TieredList.vala`; the state of it, what has been measured and what is open is `tiered-list-notes.md`; the design and the first micro-benchmarks are `sorted-list-design.md` (Part 3); the surrounding work is `library-size-handoff.md`; how to profile and how to state a claim is `../.agents.d/profiling.md`.

## The goal, in one paragraph

`SortedList` keeps its items in a list. On an array, adding a batch of photos to a list of a million costs a rewrite of the list; on `TieredList` it does not, and the import of a large library is 10% to 15% faster at 1,000,000 photos. But on a small library `TieredList` is 5% to 7% **slower** than the array (measured in the application, noise about 2%; the cause is not found), and the list is searched from outside, one `get(i)` per probe. Make `TieredList` (1) never slower than `Gee.ArrayList` for the sizes most libraries have (under 50,000 items), (2) clearly faster above 100,000, and (3) searchable and fillable by a sorted batch through its own structure. **This is done with micro-benchmarks that need nothing of Shotwell**: a Vala program that builds lists of objects and times them. The application is checked once at the end, by someone else (goal B).

## Definition of done

Each line is checked by a command or a number, and the final report says which.

1. **A benchmark that runs in one command** and is in the repository (next to `docs/sort-profile/addbench.vala` and `run-addbench.sh`, which show the container and the way to run). It covers, for N in 0, 1,000, 10,000, 50,000, 100,000, 1,000,000 and 4,000,000: (a) **the real workload**: a sorted batch of about 200 items at random positions, inserted into a list of N items (the import does this about 14 times for 3,000 photos), both growing from 0 to N and at steady state; (b) `get` in order and at random; (c) `foreach`; (d) one insert and one remove at the front, the middle and the back; (e) `remove_indexes` of a batch. The element is a `GObject` with an integer key and a comparator that reads it through a method call, as `Thumbnail.exposure_time_ascending_comparator` does. It compares `Gee.ArrayList` (the reference), the current `TieredList` and each candidate, and prints the median of at least 7 runs, interleaved, with the spread.
2. **The numbers are recorded** in `tiered-list-notes.md` with the load of the machine and the noise of the benchmark (run the same build twice and say how far they differ).
3. **Small lists.** For N up to 50,000 on the real workload, the best candidate is within 2% of `Gee.ArrayList`, or the notes show why it cannot be (and what it costs instead).
4. **Large lists.** For N of 100,000 and more on the real workload, at least 2 times faster than `Gee.ArrayList`; `get` at random at 1,000,000 items not more than 1.2 times slower; `get` in order and `foreach` not more than 1.1 times slower.
5. **The cause of the small-size cost** is named with evidence (a candidate removed one at a time and measured), or the notes say that the benchmark does not show it, which would mean that the cost in the application is somewhere else.
6. **Tiers and widths are decided by numbers:** 1, 2 and 3 tiers (`TIERS` is a constant; the code is written for any height), the leaf and node widths, the start width, the rebuild ratio (`REBUILD_RATIO`), and a flat mode inside the list for small sizes if it helps. One table, one winner per size range.
7. **Helpers that use the structure**, each tried in this order and kept only if the benchmark shows 10% or more on the real workload: a tree-aware `upper_bound(item, cmp)`; a cursor that remembers its leaf for a sorted batch; a fused `insert_sorted(batch, cmp)`; last, a cached integer key per leaf slot (**owner's decision before it is kept**: a key goes stale if an item changes without the list being told).
8. **Still a drop-in:** a `Gee.AbstractList<G>`, `test/TieredList-Test.vala` passes, every new function has a differential test against a reference list (the existing ones show how, including small widths and other element types), and the unit tests of the whole application pass in the benchmark image (`build-aux/bench/build.sh --test`).
9. **Report** in `tiered-list-notes.md`: the table of item 6, what each helper gained, what was not done and why, the commands to rerun.

## The work, in this order

1. Build the benchmark (item 1) and measure the current list and the array. Nothing is changed before this is recorded.
2. Find the small-size cost (item 5): candidates are the rebuild on nearly every batch while the list is under 12,800 items, the three-level `get`, the one-item `scratch` array in `acquire`/`release`, and allocation. Remove one at a time.
3. Tiers, widths and flat mode (item 6).
4. The helpers (item 7), one commit each.
5. Report (item 9).

## Decisions that are the owner's, not yours

- A cached key (item 7), or any change that makes the list wrong when an item changes behind its back.
- A change of the order of items that compare equal (today a new item goes **after** equal items, as a stable sort would put it), or of what the public functions do.
- A change of `SortedList.vala` or any file other than `TieredList.vala`, its tests and the benchmark. Wiring into `SortedList` is goal B; the branch `joe/import-v2-tiered` shows how it is done.
- Anything outward that is not a normal push of your branch to the fork `origin`: **no pull request, issue or comment until the owner says so**; no force-push.

## How to work

- Start from `joe/sorted-list/tiered-vector` (the list alone; draft fork PR 62), in a worktree of your own, on a new branch `joe/tiered-list/optimise`. Look at `git status` before you start and before you commit, and do not touch changes that are not yours.
- **The machine is shared.** A benchmark has to run alone: take the lock around every benchmark run and every build, `flock /tmp/shotwell-bench.lock COMMAND`, and say in the notes if a run was disturbed. Run the benchmark in the container (`shotwell-bench:p8`), as `run-addbench.sh` does.
- One logical change per commit, each building and passing the tests; the message says what changed and what it measured. A comment in code describes the code as it is, with no history ("was", "used to").
- A claim is **measured**, **read from the code**, or a **guess**, and says which. Failures and surprises go in the notes the same day, with the numbers. Do not average away a run you do not understand: say what it was.
- Commits are as the personal identity already set in the repository (see `CLAUDE.local.md`); GitHub is `jbylund`; never `gh auth switch`. When you write PR or issue text (only when asked): one line per paragraph, no hard wrapping, no local paths or user names.

## Stop conditions

Stop and ask the owner when: a differential test fails and you cannot explain it from the code; a change makes the real workload at 1,000,000 items slower than the baseline you recorded; the benchmark disagrees with the application result in `tiered-list-notes.md` (the small-size cost is absent in the benchmark and present in the application) and you have run out of candidates; or you need to change a file outside the list in item 8's scope. The goal is a list that costs nothing on a small library and is far cheaper on a large one, with numbers that anyone can rerun.
