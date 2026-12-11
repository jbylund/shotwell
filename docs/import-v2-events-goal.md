# Goal: a photo finds its event in one step

This goal is for the engineer (or agent) who does the next round of work on the v2 import. It is the whole goal: run it with `/goal docs/import-v2-events-goal.md` and no other prompt. Read it first. It says what the work is, what "done" means for each step, the order, the checks, and the decisions that are not yours. The background:

- `import-v2-one-place-report.md`: the round before this one, its checks, and what it left.
- `import-pipeline-flow.html` in `~/scratch/shotwell-one-place/docs` (not committed): the flow of the import, and the breakdown of the flush that this goal comes from.
- `import-pipeline-design.md`: the design notes. P8 says "the cost of a file does not depend on how many files there are". The event step breaks it.

## The goal, in one paragraph

When the import puts photos into the collections (`ImportHandOver.flush()`), `Event.generate_many_events()` finds each photo's event by walking every event that this import has made so far, and it asks each one whether the photo's time is in its day (`Event.is_in_starting_day()`, which builds three `DateTime`s a call). The cost of the import is then photos × events. At P8 it is 1.28 million day tests and 469 ms of the main thread's 1,502 ms. This round makes the lookup one step: a map from a day to the import's event of that day, kept current when a user changes an event during the import. Then it attaches each event's photos in one call instead of one at a time.

**What an import gives does not change**: the same photos go into the same events, with the same rows, names, thumbnails, reports, signals and progress that an observer sees, also when the user changes the import's events while it runs. The one exception allowed is in step 4: the event's own signals may come once for each event instead of once for each photo. Step 2 may find a second one (fractions of a second); that is the owner's decision.

**The principle (the owner's):** where two paths do one job, they go through the same code; code that a library already has is not written again; fewer lines should follow from that, and are not the aim.

## Where it starts

- Branch `joe/import-v2-events`, worktree `~/scratch/shotwell-events`, made from `joe/import-v2-one-place` at b7dc4426. Its first commit is this goal. Keep each later commit to one step.
- The baseline build is `evt-base`, from the goal's commit, built with `SHOTWELL_BENCH_IMAGE=shotwell-bench:p8`. Run `build.sh --test` on it and write the result in the report before any change.
- Count the measures of "What is there now" on the baseline, and write them in the report. The report gives them again at the end.
- The timing patch of 2026-12-06 is in the worktree `~/scratch/shotwell-flushprobe` (bench build `flushprobe`). Step 1 replaces it with counters on the branch; remove the worktree when step 1 is done.

## What is there now (read at b7dc4426, measured 2026-12-06)

| What | Now | How to count it |
|---|---|---|
| How a photo of the import finds its event | `generate_event()` walks `BatchImportRoll.generated_events` (the events this import made) in order, and takes the first one whose day holds the photo's time; with none, it makes a new event | read |
| Day tests at P8 | 1.28 million for 3,000 photos and 974 events (median of 3 runs) | the timing patch; step 1 makes it a counter |
| The event step at P8 | 547 ms of 1,502 ms of main thread (10 runs). With the timing patch, 618 ms: the walk 469 (of which the day tests 373), the altered signals 47, attaching 45, new events 32, the event_id `UPDATE` 16, `Event.global.add_many()` 13 | `main_flush_events`; the timing patch |
| How a photo joins its event | `MediaSource.set_event()`, one photo at a time: an `UPDATE`, `Event.attach()` (one `view.add()` and the event's signals), and the photo's altered signal. `MediaSource.set_many_to_event()` and `Event.attach_many()` exist and are not used by the import | read |
| Events in the bench sets | P8: 974 for 3,000 photos. `raw600`: 10 for 545. `real3k`: 0 (its files have no metadata at all) | the timing patch; `exiv2 -pa` |

What the code says about an event's day (read):
- The event's photos are kept sorted by exposure time (the comparator of `Event.view`), so its start is its earliest photo's time.
- Its day runs from 04:00 (`EVENT_BOUNDARY_HOUR`) local time on the earliest photo's date, or on the date before when that photo is before 04:00, to one second before 04:00 the day after (the end test is inclusive, at whole seconds).
- A photo joins an event only when its time is in the event's day, so the earliest photo of an event made by an import can change only within that day: the day of an event does not change while the import alone adds to it.
- What can change it: a photo added to the event, a photo removed from it (the event can become empty, and the walk then skips it), and the exposure time of one of its photos edited. Each of these makes the event send an alteration with `metadata:time` (`on_media_added`, `on_media_removed`, `on_media_altered`). A user can do the first two with `SetEventCommand`, `NewEventCommand`, `MergeEventsCommand`, removing and trashing, and the third with `AdjustDateTimePhoto(s)Command`, while an import runs.
- Only the events of the import's roll are tried. An event already in the library for the same day is not reused. This does not change.
- `BatchImportRoll` can be shared by several imports, which then share their events.
- `Application.timezone` is the local zone, read once when Shotwell starts.

## The steps

### 1. Counters and bench sets for events

- **Counters** in the benchmark's result (`BENCHMARK` only): the events the import made, the day tests that the import asked for, and the photos attached to events one at a time and in groups. P8's numbers on the base must match the timing patch's (974 events, 1.28 million day tests).
- **Bench sets with dates**, made by a script in `build-aux/bench` that writes `Exif.Photo.DateTimeOriginal` (with `exiv2`) into copies of one small JPEG, each copy with other pixels or another comment so that no two have the same hash:
  - `events-span`: 3,000 photos over 1,000 days, the files in an order that is not the time order;
  - `events-day`: 2,000 photos in one day;
  - `events-edges`: about 200 photos: times at 03:59:59, 04:00:00 and the seconds around them; photos before 04:00 that come after later photos of the same day; times on the days the clocks change; two photos a second apart across 04:00.
- **A time zone with daylight saving time** for the runs of `events-edges`: a `TZ` option in `run-in-container.sh` (for example `TZ=Europe/Berlin`), given in the report. Check first that the container's zone is UTC now.
- **Fractions of a second:** find out whether any path gives a photo or a video an exposure time with a fraction of a second (an XMP date, a video's metadata). Say which in the report. Step 2 needs it.

Give the base's numbers for P8, `events-span`, `events-day` and `events-edges`: events, day tests, and the time of the event step.

Done when: the counters are in the result and match the timing patch at P8; the three sets are made by the script and are in the corpus; the base's numbers are in the report; the fast checks pass.

### 2. The day of a time, in one function

One pure function gives the key of a time's day by the rule of `is_in_starting_day()`: the local date, or the date before when the hour is before 04:00, as a number (for example the Julian day). `is_in_starting_day()` uses it: `day_key(earliest) == day_key(time)`.

- Compute the key from the local date and hour, not by subtracting four hours, which is wrong on the days the clocks change.
- A new `meson test` compares the key with the code of today's `is_in_starting_day()` (kept in the test) for every minute of a year, and for every second around 04:00 and around the clock changes, in UTC and in a zone with daylight saving time. The two must agree for every time with whole seconds.
- If step 1 found exposure times with fractions of a second: a time in the last second of a day (03:59:59.5) is in no day today, and is in its day by the key. Do not change the import's results for it. Stop and give the owner the case: which files, and what each rule gives.

Done when: the test passes; `generate_single_event()` and the edit commands get the same events (the fast checks, and the `events-*` sets against the base); the fast checks pass.

### 3. The import's events by their day

`BatchImportRoll` holds, next to `generated_events`, a map from a day key to the roll's events of that day, in the order of `generated_events`. `generate_many_events()` looks up the photo's key: the first live event of that day is the photo's event; with none, it makes one and adds it to the map.

Kept current (the owner chose this, option A): the roll listens for the alterations of its events with `metadata:time` and moves that event to the key of its earliest photo, or out of the map if it is empty. When two events come to have the same key, the first in the order of `generated_events` wins, as in the walk.

- During a flush the collections' signals are held, and a user cannot act. The import's own additions do not change a day. Say in the report why the order of the signals cannot make the map wrong, or make it right where it can.
- An oracle for the checks (`BENCHMARK` only, for example `SHOTWELL_BENCHMARK_CHECK_EVENTS=1`): each lookup also runs the walk, and the run fails if the two give another event. Run it on every matrix case and `events-*` set at this step.
- A test hook (`BENCHMARK` only) that changes the import's events while it runs: after the n-th flush, it moves a photo of one of the import's events into another, empties an event, and moves a photo's time to another day, by the commands a user would use. Run it with the oracle on `events-span` and `events-edges`, at three values of n.
- `generate_single_event()` keeps its walk: its callers pass all the library's events, which have no map.

Done when: the import asks for no day test (the counter is 0 at P8 and in every `events-*` set); the oracle finds no difference in any case, with and without the hook; the events of every case are the base's; the fast checks and the observers' record pass.

### 4. Each event's photos attached in one call

`generate_many_events()` groups the photos of a flush by their event, in the order of the files, and joins each group with `MediaSource.set_many_to_event()`. It runs inside the flush's transaction; `TransactionController` counts nested `begin()` calls.

- The event's signals (`contents:added`, `metadata:time`) come once for each event instead of once for each photo. That is the change allowed (above). The photos' own altered signals stay one for each photo.
- `set_many_to_event()` does not check the result of each photo's `UPDATE`, as `set_event()` does. Say what each does when the write fails, and keep today's behaviour if they differ.
- Measure on `events-day`, where one event gets 2,000 photos, and on P8.

Done when: the photos attached one at a time are 0 (the counter); the events and their members are the base's in every case; the observers' record and the hide check pass; the fast checks pass.

### 5. Comments, design notes and what is left

The new and moved code keeps the import at most 0.18 comment lines per code line, and 0.35 in a file (`build-aux/bench/comment-density.py --import`). The design notes say how a photo finds its event. Count the measures of "What is there now" again. Write the report, `docs/import-v2-events-report.md`.

## Checks

The check rules of the one-place round, against `evt-base`, at `THUMBNAIL_TOLERANCE=8`, with the scratchpad scripts of that round. Each check that compares libraries (`equiv.py`) compares the events and their members.

- **A commit that changes only comments or docs gets no checks.** `build-aux/bench/comments-only.py <parent>` proves that it changes no code. Its build and `meson test` still run if it is the head.
- **At each step, the fast checks:** `meson test`; the default matrix cases; the crash checks.
- **The `events-*` sets** (plain; `events-edges` also with the daylight-saving zone) against the base at steps 2, 3 and 4.
- **The oracle and the hook** at step 3, and the oracle again at the head.
- **The observers' record** at steps 3 and 4. Compare it with several runs of the base, as in the one-place round: what is imported up to a cancel depends on the timing.
- **The hide check** (thumbs, mixed and pairs cards) at step 4, which changes what the collections are told.
- **The camera check** only at the head: no step changes the camera path.
- **At the head, the full set:** the default matrix cases, `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1`, `formats-bad`, `formats-good` and `large-video` (plain and lazy), `videos` (plain and lazy), the 20 invariant cases, the crash checks, the bug runs, the observers' record, the camera check, the hide check, the streamed checks, the `events-*` sets and the oracle.
- **If the head fails a check that a step did not run,** find the step by running that check on each step's build, and say so in the report.
- **Against `own-base` at the end:** the same 15 SAME and 8 DIFFERENT as at the end of the one-place round.

The report says which build each row is of.

## Definition of done for the whole round

1. Steps 1 to 5 are done, or stopped at an owner decision and said so (step 2 can stop at the fractions of a second).
2. `meson test` passes, with the new tests.
3. Every check above passes where it runs, or its differences are the ones decided.
4. Faster where the events were the cost, and not slower anywhere:
   - P8 at the end: 10 runs interleaved with the base, medians, each run started under the load gate (the 1-minute load under 5), with the load reported. Give files/s, the main thread's ms per file, and the time of the event step.
   - `events-span` and `events-day`: 8 runs each, interleaved, with means and a rank test.
   - `real3k`, `raw600`, `rawjpeg600` and the lazy cases: 3 runs each, 8 for any case that is lower in 3, and 16 for `rawjpeg600` if it is still lower in 8, with its mean, and a rank test for any case run 8 times or more.
   - If P8 is slower, find the step by building each step.
5. The structure is the measure: no day test asked for by the import; no photo attached one at a time; the lookup's cost does not grow with the import's events (show it with `events-span` and P8). The report gives the lines of product code (code, comment and blank lines, without tests, docs, `build-aux` and the benchmark-only code) against `evt-base`.
6. A report, `docs/import-v2-events-report.md`, with:
   - for each step: what changed, the check that shows it, and the numbers;
   - the measures of "What is there now", before and after;
   - the lines of product code and the comment density;
   - a plain list of what is not done or not checked.

## Order

Steps 1 to 5, in that order: the counters and the sets first, because every later step is measured with them; then the key, which the map needs; then the map; then the grouping, which changes signals and so is checked on its own.

## Decisions that are the owner's, not yours

Decided already (the earlier rounds):
- No index of the library outlives an import. The camera page asks once per refresh, at most 5 a second.
- The two pacers of the main thread, the page's refresh limit, and the camera page's preview loader stay as they are. Merging the pacers is a later round, after this one.
- The duplicate rule is the hash alone. A later copy of a file that failed is a "File error".
- A main-thread difference at P8 within the noise, with the same files/s, is acceptable.
- Files above 512 MB are streamed. Every write of the import fails with the `FileError` of its errno.
- The RAW developer is chosen once, in the worker.
- A setting that names files in the library changed during an import takes effect at the next import.
- A commit that changes only comments or docs gets no checks.

Decided for this round (2026-12-06):
- The map of the import's events by their day, kept current when the import's events change (option A). Not a rule that edits during an import apply from the next import (option B).
- `Event.generate_many_events()` may take the roll, or the roll's map, in place of the `ViewCollection`; its one caller is `ImportHandOver.flush()`.
- The event's signals may come once per event instead of once per photo (step 4).
- The benchmark code stays until the import is in a good place overall; this round adds counters, an oracle and a hook to it.
- Two paths for RAW+JPEG pairs stay, for now.

Decided by the owner during the round (2026-12-06):
- The day of an event should be half-open, from 04:00:00 to before 04:00:00 the next day, so that a time with a fraction of a second between 03:59:59 and 04:00:00 is in a day. Not in this round, which keeps today's rule: fork issue jbylund/shotwell#77.
- P8 is measured at two sizes of the test import: `TEST_N=3000`, to compare with the earlier rounds, and `TEST_N=12000` (about 5 s), the size to compare against from now on. `p8.sh` keeps 3,000 as its default.
- At the end of the round, a profile of the 12,000-file import at the head, to say what the next round could target.

Still the owner's during the round:
- **Any other change to which photos go into which event**, and the case of step 2 if exposure times have fractions of a second.
- **Any change to the public API of `BatchImport`**: its signals, `ImportReporter`, `BatchImportJob`, or what a signal reports.
- **A rise of the main thread's time at P8 or a lower files/s** that the runs show to be real.
- **Anything outward** except a normal push of the branch to the fork: no force-push, and no pull request, issue or comment until the owner says so.

## Not in this round

- `AdjustDateTimePhotosCommand` walks every event of the library for each photo (`generate_single_event()` with all the events): the same cost outside the import. Count it on a library of 60,000 photos if it is cheap to, and write it in the report as a candidate.
- The event_id `UPDATE` of each photo, right after its row's `INSERT`: deciding the event in the commit and writing it in the `INSERT` is a larger change.
- The rest of the flush: `import_many` (144 ms at P8) and the transaction's commit (66 ms).
- Merging the three pacers; one path for pairs; removing the benchmark code.

## How to work

As in the one-place round (`import-v2-one-place-goal.md`, "How to work"), and:
- Run the streamed matrix (`SHOTWELL_LARGE_FILE_MB=1`) at the head.
- Subagents run on Sonnet (`model: "sonnet"`).
