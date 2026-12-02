# Goal: the next start-up pass, on the composite

For the engineer (or agent) who carries this out. Read this first; it says what "finished" means, in what order, and what is not yours to decide. The measurements and the reasoning are in `startup-time-notes.md` (read "Where it stands" at the top, then the last three sections: the composite, the cause of the hang, the steady-state profile). The harness and its rules: `../.agents.d/startup-measurement.md`, `../.agents.d/populating-libraries.md`, `../.agents.d/profiling.md`. The earlier pass, which this one follows: `startup-channels.md` (its rules for worktrees, the lock and measuring still apply).

## The goal, in one paragraph

With a library of 1,000,000 photos the composite (`joe/composite-v2`, fork PR 70) is ready after 9.1 to 9.2 s, 4.4 s at 500,000 and 0.95 s at 100,000, on one thread: about 9 microseconds for each photo. The profile of the main thread (`startup-time-notes.md`, "The steady-state profile") shows what is left: a view and a `Thumbnail` for every photo (1.45 s), the per-photo notifications and signal connects (0.9 s), the per-event `ViewCollection` (0.5 s of the 0.9 s of the events), the folders branch (0.48 s), the rows (0.6 s), GTK (0.7 s), and, after the window is on the screen, the monitor's discovery (0.5 s) and the properties of the whole page (0.4 s). **Make the start-up shorter, in the order below, without changing what the application builds** (the same sidebar rows, views, objects and values; the fingerprint says so), and **measure the floors that were only estimated**, so that the owner can decide whether to change what is built at start-up.

## The starting point

- Branch: `origin/joe/composite-v2` (the head at the time you start). Make your own worktree and branch from it: `git worktree add ../shotwell-startup2 -b joe/startup2/NAME origin/joe/composite-v2` (from `~/scratch/shotwell`). **Use the scripts of your own worktree** (`docs/import-measurements/run-startup.sh`): `~/scratch/shotwell` has old copies without the fingerprint.
- Build: `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME .` from your worktree (the harness and the benchmark code are in the composite). All unit tests pass (21 at the head).
- **Snapshots made by the composite itself**, not by upstream: `cv2t-100000`, `cv2t-500000`, `cv2t-1000000` (`run-startup.sh list`). The snapshots `up-*` are made by upstream with schema 24, and the first start of the composite upgrades them (an index over 1,000,000 rows, 0.5 s, every run); do not use them to compare builds of this branch. If you change what the database holds, make new snapshots with your build (`run-startup.sh snapshot BUILD NAME SIZE`) and say so.
- Numbers to beat (`import_start_s`, monitor on, medians of 3 interleaved): 100,000: 0.93 s; 500,000: 4.43 s; 1,000,000: 9.13 s (array behind `SortedList`) and 9.21 s (TieredList, which is in the branch).
- **Fingerprints of the baseline** (`FINGERPRINT=1`; they must be equal after your change; at 1,000,000: 40,390 sidebar rows, sidebar hash `37a1c690a798c89b`, view hash `be8cd34522a204e5`, photo fields hash `32ac668d2b0931bd`, photo order hash `aea0d339909ab821`, event fields hash `613f180554324c22`, event order hash `5be14af84e53135a`; at 100,000: 10,376 rows, sidebar `739c05b5489d4326`, view `fe9f288a196147f5`, photo fields `f26ce8344d1a904f`, photo order `1507847e67823ad9`, event fields `130b41e8e93f9cba`, event order `8b064558637af008`). Not covered by the fingerprint: the "Last Import" and "No Event" views, the order of iteration of maps that callers could see, the behaviour in a window.

## Definition of done

Each line is checked by a command or a number, and the final report says which.

1. **The floors, measured** (work package 0): the time to make the objects of 1,000,000 photos from the rows in C, and the time to read the rows; the time at which the window is shown (not `import_start_s`, which includes the work after the window), in the harness and, if you can, in a desktop session. These are numbers, not estimates.
2. **Each change of work packages 1 to 5 that you keep**: its effect alone on the baseline at 500,000 and 1,000,000 photos (3 interleaved runs, baseline in every comparison), the fingerprint equal, the unit tests passing, one commit, a message that says what it changed and what it measured. A change that gives less than 3% at 1,000,000 photos is reported and not kept, unless it removes memory (say how much).
3. **A profile of the result** (the same method as the steady-state profile) and a table of what is left, with seconds.
4. **Notes** in `docs/startup-2-notes.md` on your branch: the floors, the profile, the table of results, the commands to rerun, what you did not do and why.
5. **No new hang**: a run that takes more than 60 s is a hang; `startup.sh` has no timeout, so watch the runs and `docker kill` a stuck container (it holds the benchmark lock). A class with no base class that a thread is the first to use must be added to `TypeRegistration.register_types_used_by_threads` (see the cause of the hang in the notes); check with `docs/import-measurements/g_type_register_shim.c` (an `LD_PRELOAD` that logs each registration with its thread) that no class is registered on a thread.

## The work, in this order

0. **Measure the floors** (items in definition 1). Read-only; no change to the application. A C program with the fields of `PhotoRow` (`docs/import-measurements/floorbench.c` is a start) for the objects; the time of `library_window_present` from the process start for the window.
1. **The per-event `ViewCollection`** (0.5 s, and a second `DataView` for each photo): `Event.construct` makes a `ViewCollection` for each of the 33,325 events and adds its photos. Find what the views are used for, and whether one structure can serve (read the code first: it is `src/Event.vala` and `src/core/ViewCollection.vala`).
2. **The signal connects and the notifications of each photo** (0.9 s): `g_signal_connect_data` for each photo (0.26 s; `Thumbnail` connects two handlers to `Tag.global`, which return at once until the thumbnail is exposed) and `media_source_collection_real_notify_contents_altered` (0.56 s). Look at what each handler does for 1,000,000 photos that it does not need to.
3. **The folders branch** (0.48 s, after channel 1): `folders_branch_on_media_contents_altered`.
4. **The sort and the views of the page** (`sorted_list_add_sorted_batch` 4.5%, the merge sort 2.9%; `Thumbnail` construction 2.9%; `CoreTracker.include_uninclude` 3.2%).
5. **After the window**: the monitor's discovery (0.51 s, `DirectoryMonitor.file_info_map_update`) and the properties of the whole page (0.39 s, only when the pane is shown). They do not delay the window but keep the main thread busy; do them in the same way (cheaper, in one pass, on a thread if GTK does not own the objects) and report what they give in the time until the window can be used.
6. **Report** (definition 3 and 4).

## Decisions that are the owner's, not yours

- **Anything that changes what is done at start-up or when**: lazy loading, building a page's views on its first view, partitioning by date, computing the properties of the page when the pane is first drawn, moving the monitor's discovery later. The floors of work package 0 are for this decision: bring numbers. (The earlier pass decided not to; this pass may only propose.)
- A change of the rows of the sidebar, the order of a view, a value of an object, or an event that is emitted at another time that someone can see.
- Anything outward that is not a normal push of your branch to the fork `origin`: **no pull request, issue or comment until the owner says so**; no force-push. Branch names: `joe/startup2/...`.
- A change in a file of the import, the TieredList or the sorted list: another session may be working there (the TieredList is `docs/tiered-list-goal.md`). Ask first.

## How to work

- **The machine is shared.** `run-startup.sh` takes `/tmp/shotwell-bench.lock` itself; builds and every other benchmark must too (no `flock` on this Mac: `python3 -c 'import fcntl, subprocess, sys; f = open("/tmp/shotwell-bench.lock", "w"); fcntl.flock(f, fcntl.LOCK_EX); sys.exit(subprocess.call(sys.argv[1:]))' COMMAND ARGS...`). Other agents measure too; measure sparingly and think between runs.
- **Profile**: `PERF_STARTUP=1 PERF_MODE=fp IMAGE=shotwell-bench:p8dbg OUT=... run-startup.sh run BUILD SNAPSHOT 1`; frame pointers give the call chains (DWARF loses frames). Mount the builds volume (`-v shotwell-bench-builds:/builds`) when you read the profile with perf in a container, or the application's symbols are addresses. `docs/import-measurements/kids.py` gives the direct children of a function from `perf script`. **Never commit `.perf.data`** (100 MB and more).
- **A claim is measured, read from the code, or a guess**, and says which. Failures and surprises go in your notes the same day, with the numbers. Do not average away a run you do not understand.
- **Stage files by name, never `git add -A`.** Commit only source, tests, notes and small result files. A comment in code describes the code as it is, with no history.
- **Copying files between worktrees overwrites them**: copy from the worktree whose copy is the newest, and look at `git diff` before you commit a file that you did not edit (an old `startup.sh` was committed over a newer one once).
- Commits are as the personal identity already set in the repository (`joseph.bylund@gmail.com`; see `CLAUDE.local.md`); GitHub is `jbylund`; never `gh auth switch`.

## Stop conditions

Stop and ask the owner when: the fingerprint differs and you cannot explain it from the code; a change makes start-up slower at 1,000,000 photos; a run hangs; a change needs a file that is not yours (above) or a change of what is built; or after your first three changes you cannot show a gain of 3% at 1,000,000 photos. The goal is a start-up that does the same and costs less, and numbers for the owner's decision about what it should do at all.
