# The prompt for `/goal`

Paste what is between the lines.

---

Make the v2 import of Shotwell simple to reason about and to test, on the branch `joe/import-v2-structure` in the worktree `~/scratch/shotwell-structure` (made from `joe/import-v2-simplify` at `f88ba7ee`).

Start by reading `docs/import-v2-structure-goal.md`. It lists the items (1 to 10), says what "done" means for each, gives the order, the harness H1 that must exist before the committer's code changes, and the decisions that are not yours. Then read `docs/import-v2-simplify-report.md` and the comment at the top of `src/import/ImportPipeline.vala`.

Change no results. Against the baseline build `struct-base`, `equiv-matrix.sh` must say SAME for every default case, the per-file results of H1 must say SAME, the invariants must hold, and `docs/camera-repro/cam2-import.sh` must give 0 differences. Nothing may get slower. Build H1 and take its baseline before you change the committer. Work in the order of the goal doc, one item per commit.

A normal push of `joe/import-v2-structure` to the fork `origin` is allowed. No force-push, and no pull request, issue or comment until the owner says so. Ask, do not decide: item 8 (thumbnails written before the row exists, under a staging name; ask with the cost of the renames measured), any change to the names of the files in the library, any change to what the import reports for a file, and whether to do item 9. Do not stop containers that are not yours.

Finish with `docs/import-v2-structure-report.md`: for each item, what changed, the check that shows it, and the numbers; the table "What is there now" with the old and the new counts; the net lines; and a plain list of what is not done or not checked.

---
