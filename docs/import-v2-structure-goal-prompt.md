# The prompt for `/goal`

Paste what is between the lines.

---

Make the v2 import of Shotwell simple to reason about and to test, on the branch `joe/import-v2-structure` in the worktree `~/scratch/shotwell-structure` (made from `joe/import-v2-simplify` at `f88ba7ee`).

Start by reading `docs/import-v2-structure-goal.md`. It lists the items (1 to 8), says what "done" means for each, gives the order, the harness H1 that must exist before the committer's code changes, the main-thread budget of item 7, and the decisions that are not yours. Then read `docs/import-v2-simplify-report.md`, the comment at the top of `src/import/ImportPipeline.vala`, and `docs/import-measurements/rename-2026-12-02/README.md`.

Change no results. Against the baseline build `struct-base`, `equiv-matrix.sh` must say SAME for every default case, the per-file results of H1 must say SAME, the invariants must hold, and `docs/camera-repro/cam2-import.sh` must give 0 differences. Nothing may get slower in files/s. The main thread: not higher for items 1 to 6; for item 7, at most 50 µs more per file than `struct-base`, with a target of 35 to 40 µs. Build H1 and take its baseline before you change the committer. Work in the order of the goal doc, one item per commit.

A normal push of `joe/import-v2-structure` to the fork `origin` is allowed. No force-push, and no pull request, issue or comment until the owner says so. Ask, do not decide: item 7 above the target after you have looked for the cause, any change to the names of the files in the library other than the numbering of a collision in file order, any change to what the import reports for a file, and deleting the import's blacklisting. Do not stop containers that are not yours, and keep what a run writes on the Docker VM's disk small.

Finish with `docs/import-v2-structure-report.md`: for each item, what changed, the check that shows it, and the numbers; the table "What is there now" with the old and the new counts; the main-thread cost of item 7 against its budget; the net lines; and a plain list of what is not done or not checked.

---
