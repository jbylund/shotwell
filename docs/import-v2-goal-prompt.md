# The prompt for `/goal`

Paste what is between the lines.

---

Finish the v2 import pipeline of Shotwell on the branch `joe/import-v2` (worktree `~/scratch/shotwell-p8b`; docs and the benchmark harness in `~/scratch/shotwell`, branch `joe/composite-tooling`).

Start by reading, in this order: `docs/import-v2-goal.md` (what finished means, the order of the work, the decisions that are not yours, how to work), then `docs/import-pipeline-v2-plan.md` (its status table says what is done), then `docs/import-pipeline-design.md` sections 1, 3 and 7 (the goals, the properties, what must not change), `docs/import-v2-equivalence.md`, and `docs/raw-import-findings.md`. The design's sections 9 and 12 are out of date; the plan is current.

The goal has two halves of the same weight: the import is fast, and it is less code (one place for each of metadata, hashing, reading a picture, scaling, thumbnails and writing a file into the library), with exactly the behaviour of the old import. It is not finished while videos and the formats that are not JPEG or RAW still go through the old per-file code (`Photo.prepare_for_import()`, `PhotoFileInterrogator`, `PhotoImportParams`, `FileToPrepare`, `WorkSniffer`), or while the net change of non-test code on the branch (`git diff --shortstat a1aafb38..HEAD -- src vapi`, insertions minus deletions) is more than +300 lines, or `BatchImport.vala` is over 1,000 lines. These line gates are for this first version of v2.

The structure is a goal of its own and has rules: "The structure it must end up with" in the goal document (layers with a one-way dependency, one owner for each job inside the import, one record of a file, `BatchImport.vala` as the commit and the reports only). Meet them with a grep or a build each, and report the result of each.

You are done when every point of "Definition of done" in `docs/import-v2-goal.md` holds and is shown by a command or a count that you have written into the plan and the equivalence doc, or when you have stopped at a decision that is the owner's and said so. Work in the order of "What is left": build the corpus for the missing formats and take a baseline before changing any code for them; one change per commit, each with the unit tests and `equiv-matrix.sh` passing; measure speed on a quiet machine, interleaved, and say what you did not measure.

The development of DNG files stays at import time (not deferred); optimizing it where the work still happens during the import is welcome. A normal push of `joe/import-v2` to the fork `origin` is allowed; no force-push, and no pull request, issue or comment until the owner says so. Do not decide these yourself, ask: any change to thumbnail pixels beyond the tolerance in the equivalence doc (`THUMBNAIL_TOLERANCE=8` of 255 on average), and any change to what is written into the user's files. Do not stop or pause containers that are not yours. Another session may be editing the same worktree: check `git status` first, and leave changes that are not yours alone.

Finish with a final report: the counts and the numbers retaken, the docs brought up to date, and a plain list of what is not done or not checked.

---
