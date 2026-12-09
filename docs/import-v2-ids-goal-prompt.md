# The prompt for `/goal`

Paste what is between the lines.

---

Make the workers of Shotwell's v2 import write everything an import makes, on the branch `joe/import-v2-ids` in the worktree `~/scratch/shotwell-ids` (made from `joe/import-v2-structure` at `ca76ad1f`, fork PR #74).

Start by reading `docs/import-v2-ids-goal.md`. It lists the items, says what "done" means for each, gives the order, the harness to add before item 2, and the decisions that are not yours. Then read the sections "Where the throughput was lost" and "If you try again" of `docs/import-v2-staging-attempt.md`, and the comment at the top of `src/import/ImportPipeline.vala`.

The items:

1. Row ids from a counter, used by every insert into the photo and video tables.
2. The thumbnails written by the workers under their final names, with the `ThumbnailWriterJob` stage deleted.
3. A camera download named and written in `write()`, as a folder copy is.
4. The bytes of a download carried in the item only.

Change no results. Against the baseline build `ids-base`, `equiv-matrix.sh` must say SAME for every default case, the per-file results included. If the lazy `real3k` case differs, show from the counters that the baseline's own race made the difference. The invariants and `crash-check.sh` must hold, and `cam2-import.sh` must give 0 differences with the order alternated. Nothing may get slower, and P8 is measured first: its main thread is already saturated in the baseline. One item per commit.

A normal push of `joe/import-v2-ids` to the fork `origin` is allowed. No force-push, and no pull request, issue or comment until the owner says so. Ask, do not decide:

- any change to the names of files in the library;
- any change to what the import reports for a file, beyond the order of successes;
- anything that adds time to the main thread at P8.

Do not stop containers that are not yours.

Finish with `docs/import-v2-ids-report.md`: for each item, what changed, the check that shows it and the numbers; the lines of product code; and a plain list of what is not done or not checked.

---
