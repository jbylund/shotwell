# The prompt for `/goal`

Paste what is between the lines.

---

Make the unit of Shotwell's v2 import a list of members at every step, on a new branch `joe/import-v2-unit` in a new worktree `~/scratch/shotwell-unit`, made from `joe/import-v2-owners` at its head. Build the baseline `unit-base` from that commit first, and write its test result in the report.

Start by reading `docs/import-v2-unit-goal.md`. It says what "done" means for each step, the order, the checks, and the decisions that are not yours. Then read `docs/import-v2-carriers-design.md`, the design with the owner's decisions, and the comment at the top of `src/import/ImportPipeline.vala`.

An import does six steps for each unit of files: source, read, analysis, effect, decision, result. A unit is one file, or a RAW file and its camera JPEG: its members, the master first. The steps:

1. Delete `ImportCase.source_identifier`, which nothing reads. Let the compiler confirm it.
2. The envelope `ImportItem<S, A, W>` is the one record of a file in flight. It holds the read, the analysis, the effect and the error, and the stages are given it. `LoadedFile` and `ImportOutcome` go, and so do `FileFacts.sequence` and `FileFacts.path`. The pipeline stays generic and pure.
3. A short series: the unit is a list of members at every step (the source, the envelope and the read, the effect, the commit). The plumbing of a pair becomes a loop over the members, and only the meaning of a pair stays specific to it. The bytes have one owner: `prepare` makes a download's `FileFacts` without hashes, the reader fills them in, and asserts at its exit that every `FileFacts` has them.
4. `VideoImportParams` goes.

The measure, decided by the owner: one type for each step, and no fact copied into a second type, except into the decision's input `ImportCase`.

Change no results. Against `unit-base`, `equiv-matrix.sh` must say SAME for every default case, the per-file results included, at `THUMBNAIL_TOLERANCE=8`. Run the SHOTWELL developer cases with `OMP_NUM_THREADS=1`. `collide` and `collide-pairs` must be SAME, the invariants and `crash-check.sh` must hold, and `cam2-import.sh` must give 0 differences with the order alternated, after step 2, after the envelope-and-read commit of step 3, and at the end. P8 is measured after step 2 and at the end, with 10 runs interleaved. One step per commit.

A normal push of `joe/import-v2-unit` to the fork `origin` is allowed. No force-push, and no pull request, issue or comment until the owner says so. Ask, do not decide:

- any change to what the import gives: a name, a mode, a row, a thumbnail, or what the report says for a file;
- a lower files/s at P8, or a rise of the main thread's time at P8 that the runs show to be real (a difference within the noise, with the same files/s, is accepted: report it);
- a type that is not in the design's end table, or a change to `BatchImportResult`, `CompletedImportObject` or `PhotoThumbnails`;
- a unit of more than two members.

Do not stop containers that are not yours.

Finish with `docs/import-v2-unit-report.md`. For each step: what changed, the check that shows it, and the numbers. The measures of the goal's "What is there now", before and after. The lines of product code. A plain list of what is not done or not checked.

---
