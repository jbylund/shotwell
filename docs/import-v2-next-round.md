# Import v2: candidates for the next round

These items are queued from the split round (docs/import-v2-split-goal.md). None of them is agreed as a goal yet. Each one says whether its facts are read from the code, measured, or a guess.

## 1. The reader gives back its read slot in one place

Today `ImportPipeline.read()` gives back the read slot by hand on each of its three ways out: a read that fails, a cancel while it waits for a work slot, and the hand-over to the workers (`read_slots.release(1)`, three times; read from the code). It also has two `catch` blocks that do the same thing: give back the counts, give back the slot, `give_up(item, err)`. A future way out that forgets the release would leak a slot. Once 3N slots have leaked, the dispatcher waits for ever.

Change: put the reader's body in one `try`, with one `catch` and a `finally`:

```vala
private void read(owned ImportItem<S, A, W> item) {
    try {
        // read and hash the members, as now
        // the item keeps its read slot while it waits for a work slot
        take_slot(work_slots);
        push(workers, item);
    } catch (Error err) {
        give_up(item, err);
    } finally {
        read_slots.release(1);
    }
}
```

- **Order.** On the error paths the slot now goes back after `give_up()` instead of before. `give_up()` calls `ReorderBuffer.put()`, which does not block: only the dispatcher's window wait blocks. So the order does not matter (read from the code).
- **The stage counters** (`#if BENCHMARK || STAGE_COUNTS`): `leave(reading)` can move into the same `finally`. Today `leave(unread)` and `enter(working)` sit between the read and the work-slot wait. Check where they land when the two `try` blocks merge, and check that `most_working` still means the same thing.
- **The work slot stays as it is.** It is taken in `read()` on a reader thread and given back once, in `work()` on a worker thread. A `finally` cannot span two threads. A slot object that the item owns, with a destructor that gives the slot back, would work. But it would add a type to fix one release that has no second copy to forget.
- **Size:** about 5 to 10 fewer lines, counting the counters (a guess). The gain is that the rule holds by construction.
- **Checks:** the full per-step set, plus the cancel-while-waiting test (`/import-pipeline/cancel-waiting`) and P8. This change is in the pipeline, so the camera check applies too.

## 2. A unit test of the two listing paths

A listing that fails and a listing that is cancelled stay in BatchImport and have no unit test. The ImportCommit test covers the other ways a file ends up not imported. The matrix's SKIP_EVERY and FAIL_EVERY cases cover the listing failures, but nothing covers a cancelled listing below the observer runs. One option is to test them through ImportList with a stub listing, as the ImportCommit test stubs the library.

## 3. Checks, proposed and not agreed

This one is agreed (2026-12-05): a commit that changes only comments or docs gets no per-step checks. `build-aux/bench/comments-only.py <parent>` proves that it changes no code. A head commit keeps its build, its unit tests and the round's end checks.

Proposed for the owner to decide:

- the full set at the head of the round, and a fast subset at each step (unit tests, the default matrix, crash checks), with a bisect only if the head fails;
- the camera and hide checks only at steps that change the camera or library-index paths.
