# Goal: tags stored as rows, and what start-up builds for them

For the engineer (or agent) who carries this out. Read this first: it says what "finished" means, in what order, and what is not yours to decide. The reasoning and the measurements are in `tags-plan.md` (read "Facts", "Options" and "Decided"; "Recommendation" is the order below) and in `import-measurements/tags-2026-12-09/` (`startup-phases-1m.md`, `trash-and-unselect-profile.md`, `composite-search-*.md`). This document and those files are on the branch `joe/startup2/tags` (worktree `../shotwell-startup2`); read them with `git show joe/startup2/tags:docs/tags-goal.md` or from that worktree. Your code goes on its own branches (below).

## The goal, in one paragraph

Tags are the largest cost left in the application at scale, and today they are stored as one string per tag that holds every photo id of the tag and is rewritten whole at every change. On the fork composite (`6f52467e`), a library of 1,000,000 photos with heavy tags is ready after 23.4 s, against 9.9 s for the same library without tags: the tags add 13.5 s, more than the whole of the tagless start-up. At 300,000 heavy photos it is 6.4 s, at 100,000 it is 2.2 s (it was 8 s before the thumbnail text was made on exposure, which is in the composite). Restoring 10,000 trashed photos (undo) takes 3.5 to 4.0 s, of which 2.3 s is rewriting the tags' id lists: 5,391 calls that wrote 44.9 million ids. Typing a search with tag text takes 1 to 3 s at 1,000,000 photos, against 25 to 257 ms for the S3 query measured offline. The owner decided the end state (`tags-plan.md`, "Decided"): **S3**, tags as a tree in their own table, a join table of memberships, only each photo's terminal tags stored, a photo's ancestors implied, done in one schema version (25 -> 26), then what start-up builds for tags (L2, L3) made to use it. The goal is that tags stop being a visible part of start-up, undo, trash, tagging and search, with nothing a user can see changed.

## The starting point

- **Branch: `joe/tags/storage`**, which is `joe/fork-composite` at `6f52467e` (it is checked out in `~/scratch/shotwell`). Make your own worktree and branch from it: `git worktree add ../shotwell-tags-NAME -b joe/tags/NAME joe/tags/storage` (from `~/scratch/shotwell`). The composite is schema 25; yours adds 26.
- Build and test: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from your worktree. All 29 tests pass at the head. Use the scripts of your own worktree (`docs/import-measurements/run-startup.sh`, `layout-scroll-run.sh`): copy them from the docs worktree if your branch has older ones, and look at `git diff` first.
- **The run needs the benchmark hook**: a build made with `--no-benchmark` prints `import_start_s=nan`.
- **Snapshots** (`run-startup.sh list`): `cv2t-tags-heavy-100000`, `-300000`, `-1000000` and `cv2t-tags-light-100000`, `-1000000` are made by an earlier composite at schema 25. The `up-tags-*` ones are made by upstream at schema 24, and the first start of any composite upgrades them (a one-time index over the photo table, 0.5 s at 1,000,000 photos, in every run): do not compare builds with them; the numbers above are from `up-*` and include that upgrade, so remake them from `cv2t-*` for your baseline. **`seed-library.py` writes today's format** (`SEED_TAGS=light|heavy`): once the schema changes, the seed (or a converter; `docs/import-measurements/tags-search-convert.py` is the one used for the search experiment) must write the new tables, and the new snapshots are the ones you compare on. Heavy = 2,110 hierarchical tags, 95.6% of photos tagged, 7.23 tags per tagged photo with parents, 6.9 million memberships; light = 100 flat tags. The distribution is a guess; there is no real tagged library.
- **Fingerprint**: the composite prints a start-up fingerprint (`FINGERPRINT=1`: counts, sidebar rows, the order of the open page, the photo and event fields) with only the number of tags. `joe/bench-fingerprint-tags` (`d97c9c44`) adds the tags and the sizes of the page's items; it is not in the composite. Work package 0 makes the fingerprint the checks below need.
- **Numbers to beat** (`import_start_s`, monitor on, composite `6f52467e`, snapshots `up-*`, one to two runs, host quiet; take your own on `cv2t-*` first):

  | Library | Start-up |
  |---|---|
  | 100,000, no tags | 1.0 s |
  | 100,000, heavy | 2.2 s |
  | 300,000, heavy | 6.4 s |
  | 1,000,000, no tags | 9.9 s |
  | 1,000,000, heavy | 23.4 s |
  | trash 10,000 photos (300,000 heavy) | 4.4 s (tag side: 1.1 s; `set_tagged_sources` 0.13 s) |
  | undo of that trash | 3.5 to 4.0 s (2.3 s rewriting lists) |

  The probe that timed trash and undo is the local branch `bench/ops` (`../shotwell-ops`, `layout-scroll-run.sh` with `OPS=1`, `SHOTWELL_BENCH_OPS_ONLY='trash 10k|undo trash 10k'`); the one that times the phases of start-up is `bench/photo-cost` (`../shotwell-mem`, `BENCH_MARK` lines). Both are for measuring and not for pull requests: copy the timers you need.

## Definition of done

Each line is checked by a command or a number, and the final report says which.

1. **The checks, before any change** (work package 0): a tag fingerprint (each tag's name, its photo count and a hash of its photos' ids; and for every photo the hash of its visible, terminal tags) printed by `FINGERPRINT=1`, and its values on `cv2t-tags-heavy-100000` and `-1000000`, light and heavy, recorded in your notes. Under S1/S2 the memberships hash must be equal across the migration; under S3 the visible tags of every photo must be equal.
2. **The migration** (schema 26, one way): a library with today's tag table opens, migrates in one transaction, and the fingerprint is equal; the time and the growth of the database at 1,000,000 heavy photos are in the notes; the legacy plain-number ids and two spellings of one name (precomposed and combining accent) are tested, with the rule you chose for name matching (owner's decision, below). An older Shotwell refuses the new schema, as today.
3. **The writers** (S3): add, remove, modify, undo, redo, and reading tags from metadata on import and reimport each leave a photo's stored set terminal, in the same transaction; the integrity query (the number of photos that hold a tag and one of its descendants) is part of the harness and is 0 after every test. Readers tolerate a stray row (`DISTINCT`, subtree expansion). Remove-and-undo give the same visible tags for a child, a parent and a sibling case, checked by the fingerprint and looked at in the running app (`tags-plan.md`, "Removing a tag from photos keeps today's behaviour").
4. **No visible change**: the metadata written to files (`Xmp.dc.subject`, `Iptc.Application2.Keywords`, `Xmp.lr.hierarchicalSubject`) is byte for byte what it is today for the same tags, for two photos that have different tags of one name, and for a photo whose parent is also tagged; a test for it is part of the change. The sidebar rows and the visible tags of every photo are equal in the fingerprint.
5. **The numbers, each against its baseline, 3 interleaved runs, the baseline in every comparison**: start-up at 100,000, 300,000 and 1,000,000, heavy and light; trash and undo of 10,000; tag 10,000 photos and untag them; search with tag text (the cases of `composite-search-before-after.md`); peak memory. The table of results says what is left, in seconds, and what each remaining part is.
6. **Each change you keep**: one commit, a message that says what it changed and what it measured, the unit tests passing, the fingerprint equal. A change that gives less than 3% at 1,000,000 heavy photos (and is not a memory gain, say so) is reported and not kept.
7. **No new hang**: a run over 60 s is a hang; `startup.sh` has no timeout, so watch the runs and `docker kill` a stuck container (it holds the benchmark lock). The 1,000,000 heavy runs take 23 s today and will take longer on a bad day.
8. **Notes** in `docs/tags-storage-notes.md` on your branch: the checks, the measurements, the commands to rerun, what you did not do and why. Update `tags-plan.md` where a fact in it turned out wrong.

## The work, in this order

0. **Checks and snapshots** (definition 1). Read-only for the application except the fingerprint. Make the 1,000,000-photo snapshots from the composite if they are not there, and the tag fingerprint; record the baseline.
1. **S1 and S2 together, behaving as today** (the first commit of the schema change): `Tag (id, parent_id, name, time_created)` with a unique index on `(coalesce(parent_id, 0), name)`; `TagMembership (tag_id, media_type, media_id)` with the primary key in that order, `WITHOUT ROWID`, and an index `(media_type, media_id, tag_id)`; the migration; `Tag.init` reads memberships by query, not by splitting strings; every writer inserts and deletes rows, so `set_tagged_sources` and the unserialising go. Parents are still stored. Measure undo, trash and tagging: this alone should remove the 2.3 s of undo.
2. **S3** (the second commit, same schema version): drop the parent memberships; the writers keep the set terminal; the queries expand to the subtree; counts, pages and search of a parent are its subtree's; `get_terminal_tags` is not needed. Search follows `tags-plan.md`, "Search under S3". Run the integrity query after every test.
3. **What start-up builds** (L2, L3 of `tags-plan.md`): after S3 measure again, with the phase marks of `bench/photo-cost`, what is left of the tags in `Tag.init` (a `ViewCollection` and a `ThumbnailView` for each photo of each tag), in the thumbnails and in the maps by photo. Each of those is a change of what is built when: **report the numbers and ask before you do it** (owner's, below).
4. **Report** (definitions 5 and 8).

## Decisions that are the owner's, not yours

- **Anything that changes what is built at start-up or when**: a tag's views made on first use (L2, with a slower first opening of a tag), a photo's tags looked up for what is shown (L3, with the virtual page). Bring numbers.
- **The rule for matching names** in the new unique index (bytes, as the database does now, or the application's collation), and what the migration does with two rows that the new rule makes one.
- **Anything a user can see**: the rows of the sidebar, the order of a view, a count, the text written to files, what removing a tag does (today: its subtree is removed and its parent stays; whether removing the last child should remove the chain is a separate, later decision).
- **Counts at start-up**: none (decided); if wanted later, filled in after the window.
- **Upstream**: any of S1 to S3 needs the schema change upstream too; propose it only with numbers, after the fork has them.
- **Anything outward** that is not a normal push of your branch to the fork `origin`: no pull request, issue or comment until the owner says so, no force-push. Branch names `joe/tags/...`.
- **A change in a file another session may be working in**: the import (`src/import/`), `TieredList`, `SortedList`, the layout. Ask first. Not in this goal, and not to be mixed into your commits: the per-photo signal connects at start-up (five of them; switching them off was worth 1.6 s and 0.9 GB at 1,000,000 photos without tags, `startup-phases-1m.md`), the `Thumbnail` objects, the events and the folders branch.

## How to work

- **The machine is shared and the numbers move with it.** Before a measurement: `docker pause hindsight magictcg_api magictcg_postgres` and `ollama stop hindsight-qwen`; unpause afterwards. Alternate each run with its baseline and note the load. `run-startup.sh` takes `/tmp/shotwell-bench.lock` itself; other benchmarks and builds must too (no `flock` on this Mac: `python3 -c 'import fcntl, subprocess, sys; f = open("/tmp/shotwell-bench.lock", "w"); fcntl.flock(f, fcntl.LOCK_EX); sys.exit(subprocess.call(sys.argv[1:]))' COMMAND ARGS...`).
- **A claim is measured, read from the code, or a guess**, and says which. Failures and surprises go in your notes the same day, with the numbers. Do not average away a run you do not understand. (Three claims in this project were wrong until measured: the thumbnails' share of the window, what skipping the search checks would save, and the share of the per-photo connects. Measure before you build.)
- **Profile** with the phase marks first (they say which phase), then `perf` (`PERF_STARTUP=1 PERF_MODE=fp IMAGE=shotwell-bench:p8dbg`; DWARF loses frames at this size; mount `-v shotwell-bench-builds:/builds` when you read the profile).
- **Stage files by name, never `git add -A`.** Commit only source, tests, notes and small result files. A comment in code describes the code as it is, with no history.
- **Do not hide a failure.** A run that prints `nan`, a snapshot that is missing or a test that fails is a result: say so.
- Commits are as the personal identity already set in the repository (`joseph.bylund@gmail.com`; see `CLAUDE.local.md`); GitHub is `jbylund`; never `gh auth switch`.

## Stop conditions

Stop and ask the owner when: a fingerprint differs and you cannot explain it from the code; the migration loses or invents a membership; a change makes start-up, undo or search slower at 1,000,000 heavy photos; a run hangs; a change needs a file that is not yours (above) or a change of what is built or what the user sees; or after your first three changes you cannot show a gain of 3% at 1,000,000 heavy photos. The goal is the same application with the tags no longer in the way, and numbers for the owner's decisions.
