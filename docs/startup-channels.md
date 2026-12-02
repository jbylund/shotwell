# Start-up of a large library: the three channels (shared brief)

For the engineers (or agents) who each take one channel. Read this first, then your channel's file: `startup-channel-1-folders.md`, `startup-channel-2-collections-views.md`, `startup-channel-3-objects.md`. The measurements and the reasoning are in `startup-time-notes.md`; the harness and the rules for measuring are `../.agents.d/startup-measurement.md`, `../.agents.d/populating-libraries.md` and `../.agents.d/profiling.md`.

## The goal, in one paragraph

With a library of 500,000 to 1,000,000 photos the application needs 9 to 19 seconds from the start of the process until the library is ready, on one thread, using one processor of eighteen. **Make that shorter without changing what the application builds**: the same sidebar rows, the same views in the same order, the same objects with the same values. Three parts of the work are separable and each is one channel: the folders branch of the sidebar (1), the collections and the views of the pages (2), the photo and event objects and the maps that find them (3). Each channel finds out where its time goes, removes what can be removed, and says what it could not. **The owner's decision for this pass: do not change what is done at start-up** (no lazy loading, no partitioning, no building something later); the work may be made cheaper, done in one pass, done with better data structures, or done on other threads **if the result is identical** and objects that GTK owns stay on the main thread.

## The baseline

Branch `joe/startup/base` on the fork: upstream master (50284cf0) plus the sidebar change (draft PR 66) plus seven commits of sorting (PRs 43 to 48). Start-up (`import_start_s`, monitor on, medians of 3):

| Photos | 100,000 | 500,000 | 1,000,000 |
|---|---:|---:|---:|
| Baseline | 1.83 s | 9.25 s | 19.1 s |
| Upstream master, for reference | 2.83 s | 16.2 s | 38.0 s |

Profile of the baseline at 1,000,000 photos (shares of the samples of the main thread, which is on the CPU for the whole start-up; the items nest): `data_collection_real_add_many` 22.1%; `folders_branch_on_media_contents_altered` 15.2%; `library_photo_init` 10.0%; `event_construct` 5.2%; `g_hash_table_lookup` 5.3%; the first page 3.1% and the window 4.3%; SQLite 5.4% of the leaf samples; by library, the leaf samples are glib 27.5%, libgee 21.5%, libc 16.8% (malloc and free), the application 11.0%. libgee alone is 19.9%: `gee_hash_map_lookup_node` 3.8%, the tree set and tree map 3.3%, resizes of hash maps and sets 1.7%. A floor with everything in memory and nothing derived is about 2 to 3 s (estimated, not measured), so there is room.

## What to use

- **Measure:** `docs/import-measurements/run-startup.sh run BUILD SNAPSHOT [REPEAT]` (in `~/scratch/shotwell-startup`; read it, do not edit it), with `OUT=your-folder FINGERPRINT=1`. Snapshots: `up-100000`, `up-500000`, `up-1000000` (made by upstream, 30 photos to an event, the same library for every build); `test50k` for a quick check. One line per run: `import_start_s` and the fingerprint. At least 3 runs, builds interleaved, baseline included in every comparison; the noise at 1,000,000 photos was within 1.5 s for upstream and 0.3 s for the baseline.
- **Profile:** `PERF_STARTUP=1 IMAGE=shotwell-bench:p8dbg2 OUT=... run-startup.sh run BUILD SNAPSHOT 1` records the main thread from the start of the process to the start of the import (debug symbols of GLib, GTK, SQLite and libgee). Cut it to the start-up window: `perf script --time FIRST,FIRST+import_start_s` where FIRST is the first sample time (`perf script -F time | head -1`). The `.perf.data` files are 100 to 200 MB: **never commit them**, keep them outside the repository.
- **Check the work is the same:** the fingerprint of the snapshot (counts of photos, videos, events and tags; number and hash of the sidebar rows; size and order hash of the open page's view) must equal the baseline's. The fingerprint is `joe/bench-fingerprint` (on the fork): build with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --overlay joe/bench-fingerprint NAME YOUR-BRANCH` (the source must be a git ref: commit first). Baseline fingerprint at 100,000 photos: 10,373 sidebar rows, sidebar hash `4737d6f999842ae7`, view hash `ad3f7ea76f9f6d65`, 3,325 events. Run the baseline once yourself at each snapshot to get the others. **If your channel builds something the fingerprint does not cover** (the objects of channel 3, for example), extend the fingerprint (additive, in your own commit on top of `joe/bench-fingerprint`) and say so.
- **Unit tests:** `build-aux/bench/build.sh --test NAME PATH`; all pass.
- **Two things that cost time before:** `build-aux/bench` (the build script) is **not** on `joe/startup/base`: take it from `origin/joe/bench-fingerprint` into your worktree as untracked files (do not commit it), or run `build.sh` from a checkout of that branch with your worktree as the source. And the third argument of `run-startup.sh run BUILD SNAPSHOT N` is a **repeat count** (N runs in one call), not a run index. To resolve the symbols of the application in `perf script`, mount the builds volume: `-v shotwell-bench-builds:/builds`.

## Rules that are the same for every channel

- **Your own worktree and branch**, from `origin/joe/startup/base`: `git worktree add ../shotwell-startup-chN -b joe/startup/chN-NAME origin/joe/startup/base` (from `~/scratch/shotwell`). Do not use another checkout: other agents work in them. **Stage files by name, never `git add -A`.** Commit only source, tests and notes; no profiles, no results over 5 MB.
- **The machine is shared.** `run-startup.sh` takes `/tmp/shotwell-bench.lock` itself. Every build and every other benchmark has to as well: there is no `flock` on this Mac, use `python3 -c 'import fcntl, subprocess, sys; f = open("/tmp/shotwell-bench.lock", "w"); fcntl.flock(f, fcntl.LOCK_EX); sys.exit(subprocess.call(sys.argv[1:]))' COMMAND ARGS...`. Other agents measure at the same time; a measurement waits for the lock, so measure sparingly and think between runs.
- **Files are owned by channel.** Your channel's file list is in its doc. If a change needs a file of another channel, write down why and **ask the owner**; do not make it. Channel 1 is the only one that changes `src/sidebar/` and `src/folders/`, channel 2 `src/core/` and the pages, channel 3 `src/Photo.vala`, `src/Event.vala`, `src/db/` and the photo and event collections.
- **Do not change what is built** (see the goal). A change of the rows of the sidebar, the order of a view, a value of an object, an event that is emitted at another time that someone can see: ask first, with the case.
- **One logical change per commit**, each building and passing the tests, the message saying what it changed and what it measured (the start-up before and after at 1,000,000 photos and the fingerprint). A comment in code describes the code as it is, with no history ("was", "used to").
- **A claim is measured, read from the code, or a guess**, and says which. Failures and surprises go in your notes the same day, with the numbers. Do not average away a run you do not understand.
- Commits are as the personal identity already set in the repository (`joseph.bylund@gmail.com`; see `CLAUDE.local.md`); GitHub is `jbylund`; never `gh auth switch`. **Push your branch to `origin` when you have something; nothing else outward: no pull request, issue or comment until the owner says so; no force-push.**

## What each channel delivers

1. A **profile of your channel on the baseline** (items, inclusive share, how many seconds at 1,000,000 photos), in your notes.
2. **Changes**, each with its measured effect **alone on the baseline**, at 500,000 and 1,000,000 photos, three interleaved runs, and the fingerprint equal.
3. A **list of what you did not do** (and why, and what it would give) and anything you found in another channel's area.
4. **Notes** in `docs/startup-channel-N-notes.md` on your branch: the profile, the table of results, the commands to rerun.
The owner measures the combination of the three at the end: the effects overlap (`data_collection_real_add_many` and the hash maps are in channels 2 and 3), so they will not add up exactly.

## Stop conditions

Stop and ask the owner when: the fingerprint differs and you cannot explain it from the code; a change makes start-up slower at 1,000,000 photos; a change needs a file of another channel; or after your first three changes you cannot show a gain of 5% of your channel's share at 1,000,000 photos. The goal is a start-up that does the same and costs less, with numbers that anyone can rerun.
