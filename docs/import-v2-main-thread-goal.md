# Goal: less of the main thread's work for each imported file

This goal is for the engineer (or agent) who does the next round of work on the v2 import. It is the whole goal: run it with `/goal docs/import-v2-main-thread-goal.md` and no other prompt. Read it first. It says what the work is, what "done" means for each step, the order, the checks, and the decisions that are not yours. The background:

- `import-v2-thumbs-report.md`: the thumbnails round. After it, the main thread was the next limit at P8.
- The work after that round (2026-12-07, in the conversation that wrote this goal; there is no report of it, so its findings are in "What is there now" below). Three commits came out of it, on top of the thumbnails round: the photo's metadata freed on the worker (c6c1da6a), the outcome window twice as large (80801ae0), and a sidebar reparent to the entry's own parent that only reorders it (153b15ef). The tools are in `import-measurements/` (39518b66; its README, section "P8 runs, thread samples and main-thread profiles").
- `import-pipeline-design.md`: the design notes (P10, the main thread only commits).

## The goal, in one paragraph

At P8 with 12,000 files, both test machines stop at about 3,500 files/s, with the main thread about 80% busy and a third or more of the CPUs idle (measured). The main thread needs about 0.22 ms for each file, and the workers about 3.4 ms (this Mac's VM) to 4.7 ms (rhonas) of CPU, so one main thread can keep about 15 to 20 cores busy at most (arithmetic). This round cuts the main thread's work for each file where a main-thread profile shows that the work is redundant: the event attach, which announces each new photo without its event and then tells each of the photo's views of its event one photo at a time, with the event id written by an `UPDATE` right after the row's `INSERT`; the global tag index built again for each photo, and the library monitor's work on the files that the import itself writes. The aim is a lower main thread time per file at each step, and more files/s at the end.

**What an import gives does not change**: the same rows, files, events, thumbnails, reports, signals and progress, after a cancel and a crash too. What an observer is *told on the way* may change only where the owner agrees (see "Decisions").

**The principle (the owner's):** where two paths do one job, they go through the same code; work that has no effect is not done; fewer lines should follow from that, and are not the aim.

## Where it starts

- A new branch, `joe/import-v2-main`, and a new worktree (`~/scratch/shotwell-main`), made from `joe/import-v2-sidebar` at the commit of this goal. Keep each later commit to one step, or to one item of a step.
- **Two machines.** Checks run on this Mac (the bench scripts of the earlier rounds). Speed runs and profiles run on **rhonas** (Ryzen 9 9950X, 32 threads, Docker on Linux), **only through `lanrun`**: code with `lanrun rhonas sync shotwell-bench-v2`, data with `put` and `get`, commands with `run` (with `--cpus 32 --queue` for a speed run, so nothing else runs beside it) and `exec`. Never ssh, scp or rsync. If `lanrun` cannot do something the round needs, stop and tell the owner. On rhonas: the corpus volume `shotwell-bench-corpus` (bound to `shotwell-bench-v2-corpus`), the images `shotwell-bench:p8` and `shotwell-bench:p8prof`, the builds volume. Do not touch the other checkouts in rhonas's root (`shotwell`, `shotwell-*`).
- **The host is quiet for every test on this Mac**: the scratchpad's `quiet.sh on` before (it pauses `hindsight`, `magictcg_api` and `magictcg_postgres`, and unloads Ollama's `hindsight-qwen`), `quiet.sh off` after, with the times in the report. Pause and unpause only.
- The baseline is the goal's commit, built as `main-base` on the Mac and as `v2-main-base` on rhonas (`SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh --test NAME REF`). Run `build.sh --test` and write the result in the report before any change.
- Take the baseline's main-thread profile on rhonas first (see "How to measure") and write its table in the report: it is the "before" of every step.

## What is there now (read at 39518b66; measured 2026-12-07)

The limit (measured, P8 12,000 into 100,000):

| What | This Mac (18 CPUs, VM) | rhonas (32 threads) |
|---|---|---|
| Files/s | 3,509 (window) | 3,530 (window), 3,560 (sidebar) |
| Main thread ms per file, busy share | 0.227, 80% | 0.217, 76% (sidebar) |
| Workers' CPU per file | 3.4 ms | 4.7 ms |
| The machine idle during the import | 33% | 46% |
| The outcome window, `8 x (readers + workers) + 32` | 280 | 448 |

The window, measured on this Mac with a benchmark-only setting: 140 → 280 gave +10% files/s (p=0.0006); 560 and 1,120 were no faster than 280 and held 21% and 51% more memory. On rhonas the old formula already gave 224, and 448 was +1% files/s (p=0.21) with +12% peak memory. The hand-over's bound (512) and the flush timer (125 ms) did not limit the import (measured: a grid of 4 settings, no change in files/s).

The main thread's work, from a profile of the sidebar build (153b15ef) on rhonas: 8 runs of P8 12,000, each cut to its import, 10,823 samples, 99% of them reaching `main()`. Inclusive shares of the import's main-thread samples:

| What | Share | What is below it (read from the stacks and the code) |
|---|---|---|
| The hand-over's flush (`ImportHandOver.flush`) | 33% | the rows below |
| Attaching photos to their events (`Event.set_many_to` → `MediaSource.set_many_to_event`, `MediaDataRepresentation.vala:278`) | 12.1% | 5.6: `notify_altered("metadata:event")` once for each photo, to its views and its collection; 2.1 + 1.0: the event's view collection adding the photos, with `Event.on_media_added` (`Event.vala:401`) building an `Alteration` from a string list each time (0.8); 0.9: an `UPDATE` of `event_id` for each photo (`Photo.set_event_id`, `Photo.vala:1955`), right after the commit's `INSERT` of the row |
| The global collection taking the photos (`MediaSourceCollection.import_many`) | 9.9% | 3.9: the view collections making a `Thumbnail` for each photo; 1.2: `FoldersBranch.on_media_contents_altered`; 0.9: file sizes; about 1: `postprocess_imported_media` (`Photo.vala:4636`), which calls `HierarchicalTagIndex.get_global_index()` inside its loop over the photos, and the index is built from the tag paths in that call |
| The delivery tick (`ImportPipeline.deliver_some`) | 23.8% | `LibraryPhoto.import_create` 9.4 (the `INSERT`, 7 of it in SQLite), `ImportDecision.ask_library` about 4.6, the tick's commit about 3, items freed about 2.5 |
| The library monitor (`DirectoryMonitor`, `LibraryMonitor`) on the files the import writes | about 6.5 under `process_query_queue`, more in its other callbacks (measure the total in the baseline) | for each file the import makes: inotify events, a `query_info` in a thread, its completion on the main thread, the file-info map's updates; the blacklist (`LibraryMonitor.is_blacklisted`, `LibraryMonitor.vala:798`) is asked only after that |
| GTK's frame clock (painting) | 12.8% | mostly pixman and SSE compositing: the benchmark draws with GTK's software (cairo) renderer, headless; on a desktop GTK draws on the GPU, so this share is likely smaller there (a guess) |
| SQLite, all callers | 14.9% | in the rows above |

Before the sidebar commit, the events branch moving each changed event took 11.1%; after it, 2.3% (measured). `Event.on_media_added` still reports `metadata:time` whenever photos are added, whether the event's start time changed or not (read).

## The steps

### 1. A new photo has its event when it is announced

Now (read, `ImportHandOver.flush`, `src/import/ImportHandOver.vala:145-173`): the flush announces the photos to the global collections (`import_many`), then runs each job's `complete()`, then gives the photos their events (`Event.generate_many_events`). Between the two, a photo has no event, so the "No Event" view collection (`Event.vala:29-38`) and the No Event page (`events/EventPage.vala:147-155`) take it in; the per-photo `metadata:event` alteration of `MediaSource.set_many_to_event` (`MediaDataRepresentation.vala:300-302`) is what makes them drop it again. The owner decided (2026-12-07) that a new photo does not pass through "No Event" on its way in.

- Give each new photo its event before the flush announces it: the events of the batch (the existing ones, and the new ones that `generate_many_events` makes now) are found or made before `import_many`, and the photos join them then. Read first what a job's `complete()` may do to a photo's event (a job that sets an event itself must still win), and keep that.
- Then a new photo's `metadata:event` alteration tells no observer anything it does not know: it is not sent for a photo joining its first event in the import. A photo that moves from one event to another (not in the import) still sends it.
- The event id is written in the row's `INSERT` where the event is known at the commit, and the flush's `UPDATE` of `event_id` is not made for those photos. Where it is not known at the commit (an event the flush makes), say how the round handles it: an `UPDATE` only for those photos, or the event made earlier. Read first whether `ImportEvents` can give the event at the commit (it is kept on the main thread).
- `Event.on_media_added` uses one `Alteration` made once, not one parsed from a string list on each call.
- **Done when:**
  - the rows, the events, and what each view and the sidebar show at the end of every case are the same as the base's;
  - the observers' record differs from the base's only by the photos that no longer enter and leave "No Event", and by the per-photo `metadata:event` alterations that are no longer sent; the report lists the differences;
  - the number of `UPDATE`s of `event_id` in an import is counted before and after (a benchmark counter);
  - the checks pass, and the main thread's ms per file is lower at a rank test (7 pairs on rhonas), with `event_set_many_to`'s share lower in a profile.
- **Checks at this step:** the fast checks; the `events-*` sets and the events oracle; the observers' record; the crash checks and the crash series (a crash between the row and the event); the camera check and the hide check.

### 2. The global tag index once a batch

- `postprocess_imported_media()` takes the global index once for the batch, not once a photo, if the index does not change inside the loop (read, and say so); otherwise keep it as it is and say why.
- **Done when** the tags of every case are the same as the base's (the default matrix and the cases with tags: read which sets have hierarchical tags, and make a small one if none has), and the checks pass. Measure it at P8 and in a set with tags; P8's photos have no tags, so P8 alone shows little.

### 3. The library monitor and the import's own files

- Measure the monitor's whole share of the main thread at the baseline (every callback of `DirectoryMonitor` and `LibraryMonitor` in the import's window).
- A file that the import has blacklisted is let go before the monitor's `query_info` and its map updates, if the reading shows that nothing else needs them for such a file (the monitor's view of the folder after the import, a later edit of the file by another program, the RAW developments of `shotwell-raw-dev-monitor-race`: fork issue and fix #72). Say what the reading found.
- **Done when** the monitor's share is lower in a profile, the checks pass, and the monitor still sees a file that another program changes after the import (a test: change an imported file after the import, and the monitor reports it as before).
- **Checks at this step:** the fast checks; the bug runs (the RAW development race); the camera check.

### 4. The design notes, the comments and the report

- P10 says what the main thread does for each file now, with the profile's table.
- Comments say what the code does now. The report, `docs/import-v2-main-thread-report.md` (see "Definition of done").

## How to measure

- **Speed:** on rhonas, `docs/import-measurements/pairs.sh` as a lan_runner job, after `lanrun rhonas sync` of the branch: `lanrun rhonas run --name NAME --cpus 32 --queue --time 60m --cwd shotwell-bench-v2 --env REPO=/home/jbylund/scratch/shotwell-bench-v2 --env TEST_N=12000 -- bash docs/import-measurements/pairs.sh /home/jbylund/scratch/shotwell-bench-v2-out/NAME 7 base=BUILD_A head=BUILD_B`, then `lanrun rhonas wait`, `logs` and `get`. (In the round that wrote this goal the same script ran from a copy in `shotwell-bench-v2-kit/kit`; the copy in the repository is the one to use now.) Seven pairs at P8 12,000; P8 3,000 is not run (owner, 2026-12-07). `pairs-summary.py` gives the medians and the exact rank test. Write the load at the start of each batch.
- **Main-thread profiles:** on rhonas only (on this Mac's arm64 VM, pointer authentication stops perf's DWARF unwinding after a few frames). `pairs.sh` with `IMAGE=shotwell-bench:p8prof PRIV=1`, 8 runs of `BUILD:PERF_TEST=1,PERF_SCOPE=main,PERF_MODE=dwarf,PERF_STACK=32768`, then `perf script --show-mmap-events` of each run in the `p8prof` image and `mainmerge.py` with each run's `@wall_s`; `MAINMERGE_BELOW` for what is below a function. GTK 4 and SQLite have no debug symbols in the image, so their inner names are not to be trusted; their totals are.
- **Workers' load:** `THREADS=1` and `threads-import.py`, two runs, when a step claims the workers have more to do.
- **This Mac:** `jpeg24` (8 pairs against the base, the host quiet) at the head, to show that a camera-resolution import is not slower; it is bound by the workers' JPEG decoding, so the main-thread steps should not change it.

## Checks

The check rules of the thumbnails round (`import-v2-thumbs-goal.md`, "Checks"), against `main-base`, with that round's scratchpad scripts (`/private/tmp/claude-502/-Users-joseph-bylund-scratch-shotwell/c9d60c95-3601-494d-beda-af1e13213e5e/scratchpad/thumbs/`: `matrix.sh`, `crash4.sh`, `stream1.sh`, `cambuild.sh`, `cam-runs.sh`, `obs.sh`, `obs-compare.sh`), `THUMBNAIL_TOLERANCE=5`. If the scratchpad is gone, rebuild them from `build-aux/bench/` and say so in the report.

- **A commit that changes only comments or docs gets no checks.** `build-aux/bench/comments-only.py <parent>` proves it. Its build and `meson test` still run if it is the head.
- **At each step, the fast checks:** `meson test`; the default matrix cases; the crash checks. And the checks that the step names.
- **At the head, the full set:** as in the thumbnails round, with the `events-*` sets and the events oracle, the observers' record, the camera check and the hide check.
- **Speed runs never overlap check runs on the same machine** (the bench lock, `/tmp/shotwell-bench.lock`). Checks on this Mac and speed runs on rhonas may run at the same time.

## Definition of done for the whole round

1. Steps 1 to 4 are done, or stopped at an owner decision and said so.
2. `meson test` passes.
3. Every check above passes where it runs, or its differences are the ones the owner decided.
4. Faster where the work was cut, and not slower anywhere:
   - at each of steps 1 to 3: the main thread's ms per file lower at a rank test (7 pairs on rhonas), or the step says why not;
   - at the head: P8 12,000 files/s higher than `v2-main-base` (10 pairs on rhonas, rank test), the main thread's busy share, and the peak memory, with the workers' load (`threads-import.py`);
   - `jpeg24` on this Mac not slower (8 pairs).
5. The baseline's and the head's main-thread profiles, side by side, with what the next round could target.
6. A report, `docs/import-v2-main-thread-report.md`, with: for each step, what changed, the check that shows it, and the numbers; the profile table before and after; the lines of product code against `main-base`, by step; when the host was quiet; the cost of the round's checks; a plain list of what is not done or not checked. Every claim says whether it was measured, read, or a guess.

## Order

Step 1 first: it is the largest share that is redundant. Then step 2 (small, and separate). Step 3 last: it is in other code (the monitor), and it needs its own test of the monitor after an import.

## Decisions that are the owner's, not yours

Decided already (the earlier rounds and 2026-12-07):
- The decision is made on the main thread, in the order of the files (P6). One SQL transaction a tick of the delivery. SQLite's settings do not change; WAL is out.
- The hand-over's bound stays 512 and the flush timer 125 ms.
- The outcome window is `8 x (readers + workers) + 32` (80801ae0).
- The photo's metadata is freed on the worker (c6c1da6a), kept for its main-thread saving alone.
- A sidebar reparent to the entry's own parent only reorders it (153b15ef). The grouping of a flush's photos by event (`Event.generate_many_events`) stays.
- Speed is measured at P8 12,000 with 7 pairs; P8 3,000 is not run. Speed runs go back to back with no load gate.
- During tests on this Mac the host is quiet (`quiet.sh`). Other machines only through `lanrun`.
- The day of an event stays as it is (fork issue jbylund/shotwell#77).
- A new photo does not pass through "No Event" on its way in (2026-12-07): it has its event when the flush announces it, and the per-photo `metadata:event` alteration for it is not sent. The observers' record changes by that, and only by that (step 1).

Still the owner's during the round:
- **Any change in what an observer is told on the way**: fewer or other alterations, signals in another order, or a different observers' record, even when the end state is the same, beyond what step 1 is allowed (see "Decided already").
- **Whether an event reports `metadata:time` only when its start time changes** (it reports it on every attach now). Read and measure it if step 1 shows it matters; do not change it without asking.
- **The window's formula**: whether it stays proportional to the threads or becomes a fixed size (about 256 was enough on both machines; a guess from three settings), with the memory it holds.
- **A rise in peak memory that the runs show to be real** (the sidebar commit showed +3% on rhonas, p=0.004, not explained).
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob`, or what a signal reports.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- **GTK's painting while importing** (12.8% in the profile): the benchmark draws with the software renderer, so its share here says little about a desktop. A round of its own, measured on a desktop session, if the owner wants it.
- **The rows, the decision and the objects of the commit** (about 20%): needed work; cheaper SQL would need multi-row statements or another writer, which the earlier rounds decided against for now.
- **`FoldersBranch` on each addition** (1.2%): it has a fast path for its common case already; leave it unless step 1's reading shows the same pattern as the events branch.
- **The claim lock** (`told_claims_mutex`, `util/file.vala`): every claim of a name is made under one process-wide lock; at P8 4 to 5 workers wait on it at any time, but taking it away did not change files/s (p=0.90, measured). It may matter once the main thread is faster.
- **`g_time_zone_new_local()` on the workers**: about 2 workers wait in it at any time (stack snapshots); a cached zone would remove it.
- The known-file index and the content hash's `UNIQUE` index (`import-v2-thumbs-goal.md`, "Not in this round").
- The peak memory that rose in the rows round, not explained.

## How to work

As in the thumbnails round (`import-v2-thumbs-goal.md`, "How to work"), and:
- Read the code the profile names before changing it; the profile's names inside GTK 4 and SQLite are not to be trusted.
- Every claim in the report says whether it was measured, read, or a guess.
- Subagents run on Sonnet (`model: "sonnet"`).
