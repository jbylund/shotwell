# The prompt for `/goal`

Paste what is between the lines.

---

Make the v2 import pipeline of Shotwell simpler to reason about, on the branch `joe/import-v2-simplify` (worktree `~/scratch/shotwell-simplify`, made from `joe/composite-v2` at `a2caf844`).

Start by reading `docs/import-v2-simplify-goal.md`, which says what each item is, what "done" means for it, the order, the decisions that are not yours and how to work. Then read `docs/import-v2-report.md` (where v2 stands and its structure rules) and section 7 of `docs/import-pipeline-design.md` (what an import must not change).

The goal is to remove machinery or make it enforceable, not to reduce the line count: the collector thread and its locks, the type registration rule that nothing enforces, the exceptions to "bytes in, analysis out", the tuning knobs that measurements do not support, the ordered prepare step for files that do not need it, and a camera import that writes each byte and then reads it again. Do this without changing what an import does (`equiv-matrix.sh --baseline simp-base` SAME, and the invariants pass) and without making it slower (interleaved with `simp-base`, 3 runs or more).

Work in the order of the goal doc: item 2 first, then 1, 7, 8, 4 and 5, then 3 after its size check, then 6. One item per commit, each building, passing `meson test` and passing the matrix. Measure on a machine whose load you report, and say what you did not measure.

A normal push of `joe/import-v2-simplify` to the fork `origin` is allowed. No force-push, and no pull request, issue or comment until the owner says so. Ask, do not decide: any change to thumbnail pixels beyond the tolerance, any change to what is written into the user's files, and whether item 3 stays on this branch if it turns out large. Do not stop containers that are not yours, and work only in your worktree.

Finish with `docs/import-v2-simplify-report.md`: for each item, what changed, the check that shows it, the numbers, and a plain list of what is not done or not checked.

---
