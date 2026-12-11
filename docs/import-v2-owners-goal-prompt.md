# The prompt for `/goal`

Paste what is between the lines.

---

Give each job of Shotwell's v2 import one owner, on the branch `joe/import-v2-owners` in the worktree `~/scratch/shotwell-owners` (made from `joe/import-v2-ids` at `af74e689`, fork PR #75).

Start by reading `docs/import-v2-owners-goal.md`. It lists the items, says what "done" means for each, and gives the order, the harness to add first, and the decisions that are not yours. Then read `docs/import-v2-structure-audit.md`, which has the findings that each item comes from, and the comment at the top of `src/import/ImportPipeline.vala`.

First the harness:

- H0: reproduce B1 of the audit, a camera's RAW+JPEG files paired twice by two rules, with a corpus set of ambiguous names under the lazy jobs.
- H0b: `equiv.py` compares the modes of files.

Then the items:

1. Delete what nothing uses.
2. The source of a file does not change after the listing; a download is a value; `write()` returns what it wrote; one record of written files.
3. One way for a camera to give its files (delete the v1 lazy path); pairing runs once, in the listing, for every source, and gives a unit (a master and its associated files); an ambiguous name is not paired, for every source; and a failed file is classified by `convert_error()` (a failed camera download is `CAMERA_ERROR`).
4. The kind of a file is decided once, with one dispatch to an analyzer, a video analyzer included.
5. The development of a RAW file gets its own unit outside `LibraryPhoto`, used by the import's worker and by `set_raw_developer()`: the developer chosen once by a tested pure function, and no file read on the main thread for a pair. Keep `regenerate_thumbnails`. Find out why two `SHOTWELL` developments of one file differ.
6. One library writer that names a unit once: the master gets the folder and the number, its other files take its stem next to it, and the names are claimed together; the same flow adds `0600` to every file.
7. and 8. Stretch: thumbnails by one path, and `BatchImport` only the commit and the reports.

The principle, decided by the owner: where two paths do one job, they go through the same code. Code that has to be mirrored to be used from a worker is in the wrong place.

Change no results, except the owner's decided ones (the modes of downloads, `CAMERA_ERROR`, a folder's ambiguous names not paired). Against the baseline build `own-base`, `equiv-matrix.sh` must say SAME for every default case, the per-file results included, at `THUMBNAIL_TOLERANCE=8`. `collide` must be SAME, the invariants and `crash-check.sh` must hold, and `cam2-import.sh` must give 0 differences with the order alternated. Nothing may get slower: P8 is measured first, with 10 runs. One item per commit.

A normal push of `joe/import-v2-owners` to the fork `origin` is allowed. No force-push, and no pull request, issue or comment until the owner says so. Ask, do not decide:

- keeping the names that the unit's naming changes (show the list first);
- any other change to the modes or the names of files in the library;
- any other change to what the import reports for a file, beyond the order of successes;
- removing `regenerate_thumbnails`;
- anything that adds time to the main thread at P8.

Do not stop containers that are not yours.

Finish with `docs/import-v2-owners-report.md`. For each item: what changed, the check that shows it, and the numbers. The measures of the goal's "What is there now", before and after. The lines of product code. A plain list of what is not done or not checked.

---
