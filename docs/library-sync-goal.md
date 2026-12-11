# Goal: put the library monitor on the v2 import's pieces

For the engineer (or agent) who carries this out. Read this first; it says what "finished" means, in what order, and what is not yours to decide. The design is `library-sync-design.md` (what the monitor does, which of it is the same work as the import, the proposals, the tests S1 to S7). The import it builds on: `import-pipeline-design.md` (properties P1 to P18), `import-pipeline-v2-plan.md`, `import-v2-report.md` (where the import stands, what is not done), `import-v2-equivalence.md` (how equality was shown), `import-v2-goal.md` (the earlier goal; its "How to work" applies here too).

## The goal, in one paragraph

The monitor and the import should not each have their own way of reading a file. Make the monitor's two jobs that work on bytes (finding a moved file, and re-reading a changed file) use the import's pieces (`ImportIndex` for what the library knows, `BufferedFileReader` / `FileFacts` for the read and the hashes, `PhotoAnalyzer` for the analysis), **without changing what the monitor decides or does**: the same rows, the same online and offline state, the same events, tags and tombstones, the same files, for the same changes on disk. Then delete the code that nothing uses any more (the count of lines is a result to report, not a target). The monitor's own logic (the walk, the classification, online/offline, the blacklist, the auto-import rolls) stays. It is a change of how bytes are read, and a test harness the monitor has never had; it is not a rewrite.

## Definition of done

Each line is checked by a command or a count, and the final report says which.

1. **Tests first.** A scenario harness exists and runs in one command: it builds a library by an import, applies a script of changes on disk, starts the application with the monitor on, waits for the scan, and compares the database and the files with a baseline (design S1). It covers at least: a file moved; renamed; touched (mtime only); its bytes changed; its metadata only changed (orientation, date, GPS, title, rating, comment, keywords); a RAW whose sidecar or development changed; deleted (and later restored); a new file; a duplicate of a known file; a file named in the tombstones; a replacement with the same size and mtime but other content; the library folder offline. The baseline is the monitor **before** any change of this goal; every later commit runs the harness.
2. **Same results (S1, S2, S3).** The harness shows no difference to the baseline for every scenario, except those listed in the report with a reason. For every single change of a photo, the list of alterations of a reimport is equal. Thumbnails: the tolerance of the import (8, not widened).
3. **One read (S4).** A file that is moved or reimported is read once (`rchar` over the file bytes, as the import's matrix does, about 1.0 to 1.1 times; the old way is the baseline).
4. **One definition of a file's facts.** `Photo.prepare_for_reimport_master/editable/raw_development` get their facts from `PhotoAnalyzer.analyze()`. `FindMoveJob`, `RuntimeFindMoveJob` and the tombstone scan hash through the same reader as the import. `MoveIndex`, `FileStampIndex` and `LegacyHashes` are replaced by the one index of the design (section 4), or kept with a stated reason.
5. **Less duplication, easier to maintain (owner's decision, 2026-12-02: the target is this, not fewer lines).** The number of places that read a file's bytes to get its facts (hashes, format, dimensions, orientation, metadata) is counted before and after, by grep and by reading (the report lists each place); after, the monitor's reimport and moves use the import's reader and analyzer, so there is one definition of a file's facts for the import and the monitor. The net line change is **reported, not gated**; do not keep code only to make it smaller or larger. A change that adds a second way of doing something the import already does is a failure of this item.
6. **Not slower, and said how much.** A scan of libraries of 0, 10,000 and 100,000 photos with 3,000 unknown files (S5), monitor on: at least as fast as the baseline at each size, and the growth with the library size reported (the same measure as P8 of the import). The cost of a reimport and of a move on the main thread: not higher (S7).
7. **Cancel and close (S6).** Closing the application in the middle of a scan or a reimport leaves no partial rows and no leaked files (`build-aux/bench/invariants.py`).
8. **Report.** `library-sync-report.md`: the counts (lines removed and added per commit), the numbers, the scenario table (each scenario: same or the reason), what is not done and why. `library-sync-design.md` brought up to date with what was built (mark what changed from the proposal).

## The work, in this order

0. **Count, and build the harness.** Count the lines and callers of what the design would remove (section 8 step 0). Read the git log of `LibraryMonitor.vala`, `MediaMonitor.vala`, `PhotoMonitor.vala` for fixes, and make each one a scenario if it can be. Build the scenario harness (item 1) on the current code and keep its results as the baseline. Step 0 result (2026-12-02): little can be deleted; the owner decided to go on for less duplication.
1. **Measure the scan** (S5) on the current code: the baseline of item 6.
2. **Reimport by the analyzer** (design section 5). One commit for the master, then the editable, then the RAW development; each with S3 and S4. Then see which sniffer options and `query_backing_photo_row` paths have no caller and delete them. `DirectPhoto` may keep some: report which.
3. **One known-file index** (design section 4). Extend `ImportIndex` (do not add a second class). Move the monitor's candidates and moves onto it. S1, S2, S5.
4. **Hash in one place.** The tombstone scan and what is left of `LegacyHashes`.
5. **Report** (item 8).

## Decisions that are the owner's, not yours

- Any change of **what a reimport or a move decides** (the cases where the monitor today keeps or throws away a user's edits). If the harness shows a difference, do not make it go away by changing the baseline: describe it and ask.
- Any change of **what is written into the user's files** or the library folder, and any change of the pixels of a thumbnail beyond the tolerance.
- Whether the sniffers on files stay for `DirectPhoto` (design section 9, question 2).
- Anything outward that is not a normal push of your branch to the fork `origin`: **no pull request, issue or comment until the owner says so**; no force-push.
- The camera and the video import are out of scope; do not change them.

## How to work

- Start from `joe/import-v2` (or the branch the owner names) in a worktree of your own; the docs and the harness (`docs/import-measurements/`, `build-aux/bench/`) are in `~/scratch/shotwell` on `joe/composite-tooling`. Another session may work in the same worktree: look at `git status` before you start and before you commit, and do not touch changes that are not yours.
- Build and test as in `import-v2-goal.md` ("How to work"): `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` (all unit tests pass), the equivalence matrix for the import (the import must still be equal), and your harness for the monitor.
- One logical change per commit, each building and passing the tests and the harness; the message says what it removed, what it added and what it measured. A comment in code describes the code as it is, with no history.
- Measure before and after every step that is for speed, on the whole scan or the whole reimport and not on a part, and keep a step only if it is the same and not slower. A claim is **measured**, **read from the code**, or a **guess**, and says which. Failures and surprises go in the docs the same day, with the numbers.
- The monitor is code that decides what happens to the user's photos. When the harness and your reading of the code disagree, the code of the baseline is right until the owner says otherwise.
- Commits are as the personal identity already set in the repo; GitHub is `jbylund`; never `gh auth switch`. When you write PR or issue text (only when asked): one line per paragraph, no hard wrapping, and no local paths or user names.

## Stop conditions

Stop and ask the owner when: the harness shows a difference you cannot explain from the code; a step would make a reimport happen in a case where it did not; or the scan on a 100,000 photo library is slower after a step. (Step 0 found that little code can be deleted, about 209 lines of `MoveIndex` and `FileStampIndex` and nothing else; the owner has decided to go on for less duplication, not fewer lines.) The goal is a monitor that does the same and reads each file once, with one definition of a file's facts.
