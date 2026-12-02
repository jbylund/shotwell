# The prompt for `/goal`

Paste what is between the lines.

---

Move the other readers of a photo in Shotwell onto the bytes path of the v2 import, on a new branch `joe/import-v2-readers` made from `joe/import-v2-simplify` (use a worktree of your own).

Start by reading `docs/import-v2-readers-goal.md`. It lists the readers (R1 to R6), says what "done" means for each, gives the order and the harnesses that must exist before any code changes, and lists the decisions that are not yours. Then read item 3 of `docs/import-v2-simplify-report.md` and the comment at the top of `src/import/ImportPipeline.vala`.

Change no results. Each reader's harness must say SAME against the baseline build `readers-base`: the rows, the thumbnails, and for the metadata writer the bytes of the written files. Nothing may get slower. Build each harness and take its baseline before you change the code it checks. Work in the order of the goal doc: R1 first (inside the import, already covered by the matrix), then re-import, regeneration, the metadata writer (reading only) and the direct viewer. One reader per commit.

A normal push of `joe/import-v2-readers` to the fork `origin` is allowed. No force-push, and no pull request, issue or comment until the owner says so. Ask, do not decide: any change to the bytes written into a user's file, any regenerated thumbnail whose pixels differ beyond the tolerance, and whether the direct viewer moves. Do not stop containers that are not yours.

Finish with `docs/import-v2-readers-report.md`: for each reader, what changed, the check that shows it, the numbers, and a plain list of what is not done or not checked.

---
