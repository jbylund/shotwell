# Report: the events round

This is the report of the round in `import-v2-events-goal.md`, on branch `joe/import-v2-events`. Each number says how it was found: **measured** (a run or a count), **read** (from the code) or a **guess**.

## In short

- A photo of an import finds its event in one step. The flush asks `ImportEvents`, which keeps the import's events by the day of their earliest photo. The import makes no day test now: 0 at P8 and in every case, from 1.28 million at P8 (measured).
- Each event's photos join it in one call. The import attaches no photo one at a time: 0, from 3,000 at P8 (measured).
- What an import gives did not change. Every check passed where it ran, with the base's results. The old walk ran beside the new lookup (the oracle) in every matrix case and `events-*` set, also while a test hook changed the events as a user would, and never chose another event (measured).
- The day of an event is in one function, `EventDay`, with a test that compares it with the old code for every minute of a year and every second around 04:00 and the clock changes, in seven zones (measured: 28 of 28 tests pass).
- One case was the owner's: a time with a fraction of a second between 03:59:59 and 04:00:00 is in no event's day, and gets an event of its own. This round keeps that. The owner chose a half-open day for later: fork issue #77.
- Faster (measured, the base and the head interleaved, run back to back):
  - P8 at 3,000 files: 1,865 to 2,280 files/s (medians of 10 runs; +22%), and 0.478 to 0.379 ms of main thread per file. The event step: 556 to 158 ms.
  - P8 at 12,000 files: 1,686 to 2,276 files/s (medians of 5 runs; +35%), and 0.533 to 0.392 ms per file. The event step: 2,696 to 595 ms. The base's cost per file grows with the import (0.478 at 3,000, 0.533 at 12,000); the head's nearly does not (0.379, 0.392).
  - `events-span`: means of 8 runs 1,872 to 2,316 files/s (p = 0.0002). `events-day`: 2,545 to 2,575 (p = 0.005).
  - The other speed cases show no difference: at 8 runs `raw600` +1.5% (p = 0.44); at 16 runs `real3k` −0.6% (p = 0.86) and `real3k` lazy −2.2% (p = 0.35); `rawjpeg600` and its lazy case were higher at the head in 3 runs.
- The profile of the 12,000-file import points at the next target: each photo's row is written in a transaction of its own, and SQLite's journal is about a quarter of the main thread (measured, "What to target next").
- Product code: +119 code lines, +27 comment lines, +18 blank lines, +164 in all (measured). Nearly all of it is the two new files, `ImportEvents.vala` (108 lines) and `EventDay.vala` (60).

## Builds and tests

| Build | From | `meson test` |
|---|---|---|
| `evt-base` | 4873892f (the goal) | 27 of 27 |
| `evt-c1` | a57ce73a (step 1) | 27 of 27 |
| `evt-c2` | 72cb9aa6 (step 2) | 28 of 28 (`event_day_test` is new) |
| `evt-c3` | f85b26db (step 3) | 28 of 28 |
| `evt-c4` | abe95726 (step 4) | 28 of 28 |
| `evt-head` | 9c90bbdc (step 5, comments and notes) | 28 of 28 |

The camera builds are `cam-evt-base`, `camh-evt-base`, `cam-evt-c4`, `camh-evt-c4`, `cam-evt-head` and `camh-evt-head`. `evt-mut` is step 3 with the map's listeners not connected, built once to see that the oracle finds a stale map (see step 3).

## The steps

### 1. Counters and bench sets for events (a57ce73a)

**What changed.** The benchmark's result has `"events"`: the events the import made, the day tests it asked for, and the photos attached one at a time and in groups (`BENCHMARK` only), and `"time_zone"`. `build-aux/bench/make-events-sets.sh` makes three sets from copies of one JPEG of `lib60k`, each with its own `ImageUniqueID` and dates written with `exiv2`:
- `events-span`: 3,000 photos over 1,000 days from 2018-01-01, in 10 folders, not in time order;
- `events-day`: 2,000 photos within one event's day (2022-06-15 04:00 and the 86,400 seconds after), in 4 folders;
- `events-edges`: 296 photos, 8 folders of each kind: around 04:00 (`boundary`), photos before 04:00 after later photos of the same day (`late-early`), two photos a second apart across 04:00 (`across`), the clock changes of March and October (`dst-03`, `dst-10`), and XMP-only dates with fractions of a second (`xmp`).

`run-in-container.sh` takes `TZ` (`run.sh --env TZ=Europe/Berlin`), and its corpus line says the zone. The container's zone is UTC (measured).

**The base's numbers** (`evt-c1`, which is the base with the counters; one run each; measured):

| Set | Events | Day tests | The event step, ms (`evt-base`, `evt-c1`) |
|---|---|---|---|
| P8 (3,000 into 100,000) | 974 | 1,281,044 | –, 610 |
| `events-span` | 948 | 1,254,686 | 595, 552 |
| `events-day` | 1 | 1,999 | 83, 92 |
| `events-edges` (UTC) | 118 | 17,409 | 15, 18 |
| `events-edges` (Europe/Berlin) | 116 | 17,388 | 19, 18 |

P8's numbers are the timing patch's (974 events, 1.28 million day tests). The timing patch's worktree is removed; its patch is kept in the scratchpad.

**Fractions of a second** (read, and measured where it says so):
- EXIF dates are whole seconds.
- An XMP date goes through `DateTime.from_iso8601(label, null)`. Without a zone in the label it gives null, and the photo has no time; with a zone, the fraction is kept.
- A video's time from GStreamer can carry a fraction (read, not measured).
- The database stores `to_unix()`, whole seconds; only the row in memory keeps the fraction, for the session that imported it.

So `events-edges` has, in each `xmp` folder, an EXIF photo at 10:00 of a day and XMP-only photos at 12:00:00.5, 03:59:59.5 the next day and 04:00:00.25 the next day, with a zone.

**The checks** (against `evt-base`; measured): the default matrix 23 of 23 SAME; crash checks 5 of 5. The `events-*` sets: `events-day`, `events-edges` and `events-edges` in Berlin SAME. `events-span` was DIFFERENT on one line, on the base's side: "PhotoTable[2020/03/03/IMG_00698.JPG] timestamp is not the mtime of the file". Two runs of the base against itself were SAME, and the same set was SAME at steps 2, 3, 4 and the head, so the line was one run's; it is not explained.

### 2. The day of a time, in one function (72cb9aa6)

**What changed.** `src/EventDay.vala`: `start_of(earliest, zone)` (04:00 on the local date of the earliest photo, or the date before when its hour is before 4), `end_of(start)`, `holds(start, time)`, `of_earliest(earliest, zone)` (the key of an event's day: its start as a Unix time), and `holding(time, zone)`: the keys of every day that holds the time. `Event.is_in_starting_day()` uses `start_of()` and `holds()`; `EVENT_BOUNDARY_HOUR` is `EventDay.BOUNDARY_HOUR`.

The key is computed from the local date, as the old code does, not by taking four hours off. `holding()` gives more than one key where the days overlap: Pacific/Apia skipped 2011-12-30, so the day of 2011-12-29 runs to 03:59:59 on 2011-12-31, and 2011-12-31 04:03 is in two days.

**Not one key per time, as the goal says.** A key of the time alone (`day_key(earliest) == day_key(time)`) gives another event for one case (measured, `events-edges`, `xmp` folders): a photo at 03:59:59.5 is after the end of its day (03:59:59, inclusive, in whole seconds) and before the next start, so today it is in no day, and the import gives it an event of its own (event 14, next to event 13 of its day). By the key it would join event 13. The goal says not to change the import's results for it, and to give the owner the case. So the lookup asks `holds()` for each day near the time (`holding()`), which keeps today's rule. **The owner's decision (2026-12-06):** the day should be half-open, from 04:00:00 to before 04:00:00 the next day; not in this round. Fork issue jbylund/shotwell#77 has the case and the change.

**The test** (`test/testEventDay.vala`, `event_day_test`; measured: 28 of 28 `meson test`). It keeps the old `is_in_starting_day()` (with a zone parameter) and checks, for each time t and earliest photo e = t + {−49, −36, −24, −12, −1, 0, 1, 12, 24, 36, 49} hours, that the old code and `of_earliest(e) in holding(t)` agree:
- every minute of a year in UTC and Europe/Berlin, every 7 minutes in America/New_York, Australia/Lord_Howe, America/Santiago, Asia/Kolkata and Pacific/Apia (2011 for Apia);
- every second, and every second + 0.5 s, from 00:00 to 06:00 of the days the clocks change and of four other days, and the day after;
- the last second of a day, and the skipped date of Apia.

**The checks** (`evt-c2` against `evt-base`; measured): the matrix 23 of 23 SAME; crash checks 5 of 5; the four `events-*` sets SAME.

### 3. The import's events by their day (f85b26db)

**What changed.** `BatchImportRoll.events` is an `ImportEvents` (`src/import/ImportEvents.vala`), in place of the `ViewCollection` of generated events. It keeps the events the import made, in the order made, and a map from a day's key to that day's events in that order. `Event.generate_many_events()` takes it: for a photo without an event, `find(time)` looks in the days of `holding(time)` and takes the first event made; with none, it makes one and adds it. `generate_single_event()` keeps its walk: its callers pass all the library's events.

Kept current (option A): `ImportEvents` listens to `Event.global`. An alteration of one of its events with `metadata:time` puts that event under the day of its earliest photo again. An event that leaves the collection is under no day: when its last photo goes, an event is evaporated (`ContainerSourceCollection.evaporate()`) and sends no alteration, so `items_removed` is the signal for that (read). The old walk skipped such an event because it was empty.

**Why the order of the signals cannot make the map wrong** (read):
- In a flush, `Event.global`'s notifications are held. The flush updates the map itself after each photo joins an event, so it does not wait for a signal. The held alterations arrive at the thaw, and each puts its event under the day of its earliest photo, where it already is.
- A user changes events only outside a flush, on the main thread. The commands (`SetEventCommand`, `MergeEventsCommand`, `AdjustDateTimePhotosCommand`, removing) change one photo at a time, and each photo's alteration reaches its event and the map before the command goes on. The collections' notifications are held only inside synchronous code (a transaction, a flush), and no flush runs inside it.
- The oracle and the hook below check this, and a build without the listeners fails them.

**The oracle** (`SHOTWELL_BENCHMARK_CHECK_EVENTS=1`, `BENCHMARK` only): each lookup also walks the events in the order made with `is_in_starting_day()`, and the run stops if the two give another event. **The hook** (`SHOTWELL_BENCHMARK_EDIT_EVENTS_AFTER_FLUSH=n`): after the n-th flush, as a user would, the earliest photo of the first event moves to the second (`set_event()`), every photo of the third moves to the fourth, which empties it, and the earliest photo of the fifth moves 3 days and 7 hours later (`Dateable.set_exposure_time()`).

**Found on the way**: in its first form, the map would have given a photo an evaporated event, and kept an empty list for a day. Both were fixed before the checks. The hook's first form crashed: it moved photos out of an event while it walked `get_media()`, which is a view of the event's photos. It now walks a copy; the import was not involved.

**The checks** (`evt-c3` against `evt-base`; measured):
- The oracle on the 23 matrix cases and the four `events-*` sets: 27 of 27 SAME, and the oracle found no difference. Every run reports 0 day tests, and `checked` equals the photos with a time (3,000 in `events-span`, 2,000 in `events-day`, 296 in `events-edges`).
- The hook with the oracle: `events-span` with the hand-over bound at 100 (30 flushes) at n = 1, 10 and 25, and `events-edges` with the bound at 16 (19 flushes) at n = 1, 6 and 15. All 6 runs end well, with 1 edit each, the third event emptied, and every later lookup checked. The events made are 950, 950 and 949 (948 without the hook) and 117, 118 and 118 (118): the edits move a photo's time to another day.
- `evt-mut` (no listeners): the hook at n = 1 and n = 10 stops at the first lookup after the edit ("a photo at 2019-10-18T02:06:15Z finds Event [2/303] …, and the walk none"). So the oracle finds a map that is not kept current.
- The crash checks 5 of 5. The observers' record (2 runs of each build): `n99`, `n99fail` and `pairsfail` SAME. The cancel case is DIFFERENT in both runs (96 imported and 3 failed, against 99), and each of the two records is SAME as 3 of 66 earlier records of the base's code. What is imported before a cancel at 700 ms depends on the timing, as in the one-place round.
- One run each: the event step of `events-span` 162 ms (552 at `evt-c1`); P8 0.401 ms of main thread per file and 2,257 files/s (0.526 and 1,730 at `evt-c1`).

### 4. Each event's photos attached in one call (abe95726)

**What changed.** `generate_many_events()` groups the photos of a flush by their event, in the order of the files, and joins each group with `MediaSource.set_many_to_event()`, the events in the order of their first photo. While a photo waits, `ImportEvents.join()` counts it in its event's earliest time, so a later photo of the flush finds the same event as when each photo was attached at once. The new `Event.set_many_to()` splits photos from videos for the import, `break_link_many()` and `establish_link_many()`, which each had the same 14 lines.

The event's signals (`contents:added`, `metadata:time`) come once for each event of a flush; each photo still gets its own altered signal. A photo list or video list that is empty sends nothing (`DataCollection.add_many()` returns first; read).

**When the write fails** (read): `set_event()` writes the photo's event with `set_event_id()`, which calls `PhotoTable.set_event()` (or `VideoTable`'s), then `update_int64_by_id()`, then `execute_update_by_id()`. On an error that calls `fatal()`, which is `error()`: the program ends. `set_many_to_event()` calls the same `set_event_id()`, so it ends the same way; it does not look at the result, but there is no result to look at. Its `begin()` and `commit()` are nested in the flush's transaction and do not throw. So the two do the same.

The oracle changes with it: a photo that waits is not in its event yet, so the walk uses `ImportEvents`' times, and `check_all()`, before and after each flush, checks those times against each event's photos (`Event.get_start_time()`).

**The checks** (`evt-c4` against `evt-base`; measured):
- The matrix 23 of 23 SAME; crash checks 5 of 5; the four `events-*` sets SAME, and SAME with the oracle.
- The hook with the oracle: 6 of 6 end well. The photos attached one at a time are the hook's own moves (2 to 8); the import's are 0, and all its photos are attached in groups.
- The observers' record (4 runs): `n99`, `n99fail` and cancel SAME in every run (the cancel imported 99, as the base did). `pairsfail` run 2 is DIFFERENT by one progress signal ("progress totals: A 0, B 1"); that record is SAME as `onep-head-1`, a run of the base's code, and runs 1, 3 and 4 are SAME as 8 of 10 earlier records. Whether the 125 ms report timer fires before the end depends on the timing.
- The hide check (thumbs, mixed and pairs cards): SAME before the duplicates, after the answers and after the duplicates, on each card.
- One run each: the event step of `events-day` (one event, 2,000 photos) 48 ms, from 88 at step 3 and 92 at `evt-c1`; `events-span` 172 ms (162 at step 3: about 3 photos for each event, so grouping saves little there); P8 0.382 ms of main thread per file and 2,290 files/s.

### 5. Comments, design notes and what is left (9c90bbdc)

The design notes (`import-pipeline-design.md`, P8 "As built") say how a photo finds its event and joins it. The goal lists the owner's decisions of the round. `comments-only.py` shows that the commit changes no code.

## Checks

Every check is against `evt-base`, at `THUMBNAIL_TOLERANCE=8` (measured). "Same" means SAME or HOLDS for every case.

| Check | Step 1 (`evt-c1`) | Step 2 (`evt-c2`) | Step 3 (`evt-c3`) | Step 4 (`evt-c4`) | Head (`evt-head`) |
|---|---|---|---|---|---|
| `meson test` | 27 of 27 | 28 of 28 | 28 of 28 | 28 of 28 | 28 of 28 |
| The default matrix (23 cases) | 23 SAME | 23 SAME | 23 SAME, with the oracle | 23 SAME | 23 SAME, and 23 SAME with the oracle |
| The crash checks (5) | 5 recover | 5 recover | 5 recover | 5 recover | 5 recover |
| The `events-*` sets (4) | 3 SAME, `events-span` one line (see step 1) | 4 SAME | 4 SAME, with the oracle | 4 SAME, and 4 with the oracle | 4 SAME, and 4 with the oracle |
| The hook with the oracle (6 runs) | | | 6 end well | 6 end well | 6 end well |
| The observers' record | | | 2 runs: SAME but the cancel case; each cancel record SAME as 3 earlier base records | 4 runs: SAME but one progress signal in one run, SAME as an earlier base record | 2 runs: 8 of 8 SAME |
| The hide check (3 cards) | | | | SAME | SAME |
| The camera check | | | | | 0 differences in 6 alternated runs and 2 self runs |
| The full set's extras, invariants and videos | | | | | 36 SAME, and the 20 invariant cases HOLD |
| The streamed matrix (`SHOTWELL_LARGE_FILE_MB=1`) | | | | | 26 SAME, 5 HOLD |
| The bug runs | | | | | disk full: exit 1, 9 imported, 90 failed, 1 fatal error; the large videos: 2 imported, peak 123 and 149 MB (as at the end of the one-place round) |
| Own-base | | | | | 15 SAME and 8 DIFFERENT, the same cases as at the end of the one-place round |

The full set's extras are `collide-pairs` (plain and lazy), the SHOTWELL developer cases with `OMP_NUM_THREADS=1` (`raw600`, `rawjpeg600`, `s1-n99-pairs`), `formats-bad`, `formats-good` and `large-video` (plain and lazy), and `videos` (plain and lazy). The stream counts are the same for the base and the head (for example `rawjpeg600`: 1,200 streamed and 545 moved, in both).

## Speed

Every speed run alternates the base and the head, one after the other, with no wait for the load (the owner's decision of 2026-12-06: the machine runs nothing else of ours, and the pairing with the base carries any drift to both). The load at each start is in the logs: from 2.5 to 11.8 over the runs. Medians are the first number, with the runs in brackets. Rank tests are exact two-sided Mann–Whitney tests (16 against 16 by 200,000 random splits).

**P8** (measured):

| Size of the import | Runs | `evt-base` files/s | `evt-head` files/s | Main-thread ms per file (base, head) | The event step, ms (base, head) | Rank test |
|---|---|---|---|---|---|---|
| 3,000 into 100,000 | 10 | 1,865 (1895 1868 1780 1872 1775 1785 1864 1865 1875 1798) | 2,280 (2279 2289 2288 2104 2278 2322 2281 2277 2279 2296) | 0.478, 0.379 | 556, 158 | p < 0.0001 |
| 12,000 into 100,000 | 5 | 1,686 (1720 1664 1666 1686 1724) | 2,276 (2320 2278 2216 2272 2276) | 0.533, 0.392 | 2,696, 595 | p = 0.008 (the least possible with 5 and 5) |

The base's main thread per file grows by 12% from 3,000 files to 12,000 (the walk gets longer as the import makes events); the head's grows by 3%. The head's event step is 0.053 ms per file at 3,000 and 0.050 at 12,000 (measured): the lookup's cost does not grow with the import's events. At 12,000 the import makes 1,046 events (its dates cover about that many days), so the base's walk would grow faster still with more days.

**The `events-*` sets** (8 runs each; measured):

| Case | `evt-base` mean, median files/s | `evt-head` mean, median files/s | Main-thread ms per file (base, head) | Rank test |
|---|---|---|---|---|
| `events-span` | 1,872, 1,887 | 2,316, 2,316 | 0.454, 0.343 | p = 0.0002 |
| `events-day` | 2,545, 2,545 | 2,575, 2,566 | 0.294, 0.292 | p = 0.005 |

`events-day` has one event, so the walk was one day test a photo; what is left is grouping the attachments (about 40 ms of an import of 0.78 s, measured with one run at step 4).

**The other speed cases** (measured; 3 runs, 8 for a case lower at 3, and 16 where 8 were not clear):

| Case | Runs | `evt-base` median files/s | `evt-head` median files/s | Means | Rank test | Main-thread ms per file (base, head) |
|---|---|---|---|---|---|---|
| `raw600` | 8 | 127.0 | 130.0 | 127.2, 129.1 (+1.5%) | p = 0.44 | 1.266, 1.216 |
| `rawjpeg600` | 3 | 296.2 (296 292 402) | 336.7 (278 344 337) | | | 0.688, 0.735 |
| `rawjpeg600` lazy | 3 | 216.1 (216 201 227) | 247.2 (216 279 247) | | | 0.567, 0.573 |
| `real3k` | 16 | 607.7 | 595.3 | 624.2, 620.5 (−0.6%) | p = 0.86 | 0.347, 0.355 |
| `real3k` lazy | 16 | 596.3 | 574.2 | 598.6, 585.5 (−2.2%) | p = 0.35 | 0.304, 0.302 |

`raw600` and `rawjpeg600` exit with 1 on every run of both builds, because some of their files are not imported by design. `real3k` lazy was 6.7% lower at 8 runs (p = 0.013), so it was run to 16, and `real3k` with it. In runs 9 to 16 alone the head was 2.7% higher; at 16 the difference is not there (p = 0.35). Its files have no metadata, so the import makes no events and the new code is not run for them (read), and its main thread per file is the same (0.304, 0.302).

## The measures of "What is there now"

| What | Before (`evt-base`; `evt-c1` for the counters) | After (9c90bbdc) |
|---|---|---|
| How a photo of the import finds its event | `generate_event()` walks the events the import made, in order, and takes the first whose day holds the photo's time (read) | `ImportEvents.find()`: the days of `EventDay.holding()` (one, or two where days overlap), and of their events the first one made (read) |
| Day tests at P8 | 1,281,044 for 3,000 photos and 974 events (measured) | 0 (measured, every run, and every case) |
| The event step at P8 (`main_flush_events`, medians of 10 runs) | 556 ms of 1,434 ms of main thread | 158 ms of 1,137 ms |
| The event step at P8 with 12,000 files (medians of 5 runs) | 2,696 ms of 6,396 | 595 ms of 4,704 |
| How a photo joins its event | `MediaSource.set_event()`, one photo at a time: 3,000 at P8 (measured) | `MediaSource.set_many_to_event()`, once for each event of a flush: 0 one at a time, 3,000 in groups at P8 (measured) |
| Events in the bench sets | P8 974, `raw600` 10, `real3k` 0 (measured) | the same (measured) |

The main thread's total is its time per file times the files (0.478 × 3,000 and 0.379 × 3,000; 0.533 × 12,000 and 0.392 × 12,000).

## Lines of product code

These lines are measured over `src/`, without tests, docs, `build-aux`, `BenchmarkImport.vala` and the `#if BENCHMARK` blocks (a scratch script, `loc.py`, as `lines2.py` of the one-place round counts).

| Step | Code | Comment | Blank | All |
|---|---|---|---|---|
| 1 | +2 | 0 | 0 | +2 |
| 2 | +25 | +9 | +7 | +41 |
| 3 | +82 | +15 | +14 | +111 |
| 4 | +10 | +3 | −3 | +10 |
| 5 | 0 | 0 | 0 | 0 |
| The round | **+119** | +27 | +18 | **+164** |

**Why the code lines rose** (read):
- **Step 1**: two braces in `set_event()`, around a counter.
- **Step 2**: `EventDay.vala` (39 code lines) replaces the 14 lines of the boundary in `is_in_starting_day()`. Of its 39, 21 are `holding()` and its helper, which finds every day that holds a time, so that a time where two days overlap (the skipped date of Apia) still finds the walk's event.
- **Step 3**: `ImportEvents.vala` (71 code lines then): the order the events were made, the map by day, keeping the map current from two signals, and the lookup. `generate_many_events()` makes its own new event instead of calling `generate_event()` (+11 in `Event.vala`).
- **Step 4**: in `Event.vala` +1: `break_link_many()` and `establish_link_many()` lose 11 code lines each, which `Event.set_many_to()` has once (13, and 2 calls), and grouping the photos adds 8. In `ImportEvents.vala` +9: `join()`, and `place()` split from `update()`.

The round adds one way of doing a job only where the old one stays for other callers: `generate_single_event()` keeps its walk, because its callers pass all the library's events, which have no map. Removing that walk is "Not in this round" (`AdjustDateTimePhotosCommand`).

**Comment density** (`comment-density.py --import`, measured): 0.17 comment lines per code line (642 of 3,816); `ImportEvents.vala` 0.14. The highest in one file is 0.32 (`BatchImportJob.vala`, `ImportIndex.vala`). The limits are 0.18 and 0.35. `EventDay.vala` is 0.23 (not an import file).

## The definition of done, item by item

| Item | Where it is shown | Status |
|---|---|---|
| 1. Steps 1 to 5 done, or stopped at an owner decision | "The steps" | done; step 2's fraction case was given to the owner, who decided it for a later round (#77), and the round keeps today's rule |
| 2. `meson test` passes, with the new tests | "Builds and tests" | 28 of 28 at the head, with `event_day_test` |
| 3. Every check passes where it runs, or its differences are the ones decided | "Checks" | SAME or HOLDS everywhere at the head; the differences of single observer runs at steps 3 and 4 are SAME as earlier runs of the base's code; own-base is the one-place round's 15 and 8 |
| 4. Faster where the events were the cost, not slower anywhere | "Speed" | P8 +22% at 3,000 files and +35% at 12,000; `events-span` +24%; no case is slower (rank tests given). The runs were back to back, not under the load gate, as the owner decided during the round |
| 5. The structure | "The measures of 'What is there now'" | no day test and no photo attached one at a time, in every run; the event step per file is the same at 3,000 and 12,000 files |
| 5. Lines of product code against `evt-base` | "Lines of product code" | +119 code lines, with the reasons |
| 6. The report | this file | done |

## Not done, or not checked

- `AdjustDateTimePhotosCommand` walks every event of the library for each photo, through `generate_single_event()`, and builds the list of all events again for each photo (read). Not counted on a library of 60,000: a candidate for later, as the goal says.
- The event_id `UPDATE` of each photo after its row's `INSERT`, `import_many` and the commit: not in this round.
- The half-open day: fork issue #77.
- The oracle and the hook are runs with `BENCHMARK` code; there is no unit test of `ImportEvents` (see "The cost of the checks").
- The hook's edits are made from the flush's code, after its commit, in the same main-loop callback, not from a page; the commands' own code (undo, progress dialogs) is not run.

## What to target next

A profile of P8 at 12,000 files with the head (measured, one run each; `shotwell-bench:p8dbg`, `perf record` at 499 Hz, cut to the import, 5.3 s). A profile slows the run, so its numbers are shares, not speed. The frames that perf could not name (the arm64 return addresses carry pointer-authentication bits) were named with `addr2line` from the process's maps; a few frames in libraries without symbols get the name of the nearest exported symbol and are left out below.

**The main thread** (DWARF stacks; 1,454 samples in the import, about 2.9 s; the stacks are cut at 16 KB, so the outer frames, such as `flush()`, are counted short; the inner ones are right):

| What | Samples | Share |
|---|---|---|
| The photo's row: `LibraryPhoto.import_create()` → `PhotoTable.add()` | 467 | 32% |
| of which SQLite opens, writes and deletes its journal and commits (`unixOpen` 104, `unixDelete` 60, the commit 72, `pagerAddPageToRollbackJournal` 121) | about 350 | about 24% |
| Drawing the page (`gsk_renderer_render`, cairo, pixman) | 123 | 8% |
| Preparing SQL statements (`sqlite3Prepare`) | 90 | 6% |
| The collections and views (`add_many`, sorted lists) | about 50 | 3% |
| The sidebar (`sidebar_branch_reparent`, `node_remove_child`) | 44 | 3% |
| The duplicate query (`PhotoTable.get_duplicate_ids()`) | 42 | 3% |
| `free()` and `malloc()` | about 200 | 14% |

**Every thread** (`perf record -a`, frame pointers; 48,449 samples): each of the 27 workers is busy about 45% of the import (about 1,210 samples each, of 2,700), and the main thread about 74% (the counter says 90%). The workers wait for the main thread; it is the limit.

**What this suggests** (read, and a guess where it says so):
1. **The row's `INSERT` runs in a transaction of its own.** `ImportCommit.import_file()` calls `LibraryPhoto.import_create()` for each file as it comes, outside the flush's transaction (read). So SQLite makes, writes and deletes its rollback journal for each of the 12,000 rows; `synchronous=OFF` saves the sync, not the files. Putting the rows of a delivery in one transaction (or writing them in the flush's) could save most of the 24% (a guess). It is the largest item, and it is about how the commit is grouped, not what it does.
2. **The drawing** is the bench's software renderer in Weston; a GPU renderer on a desktop would cost less (a guess). It is a cost of a page that shows the photos as they come.
3. **Statements are prepared for each call** (the `INSERT`, the duplicate query): cached statements would save part of the 6%.
4. **The sidebar** is reorganised as the import's events come (the events' branch); 3%.

**The main thread by library** (measured, self samples of the same profile): the kernel 24% (most of it the journal's opens, writes and deletes), libc 17% (`malloc` and `free`), GObject 15% (`ref`, `unref`, type checks, `g_object_new`), GLib 11% (hash table lookups), SQLite 8%, Shotwell's own code 7%, Gee 6%, cairo and pixman 7%, exiv2 1.5%. After the database, the cost is objects made, counted and freed, spread over many callers, with no single function standing out.

**After the import** (measured, not looked into): the main loop is busy 1.95 s of the bench's 2 s settle time after the import's end (`main_loop_busy_after_completion_s`, all ten 12,000-file runs, base and head alike). It is not in the import's time or files/s.

**Where the import writes its bytes** (measured, one 12,000-file run of `evt-head` under `strace -f -y`, a local image `shotwell-bench:p8strace`; the sum matches the run's `/proc/self/io`). The import writes 2.31 GB (`wchar`) for 380 MB of photos; 1.90 GB of it is `write_bytes` and 0.60 GB `cancelled_write_bytes` (written to files that were deleted before they reached the disk). The ten 12,000-file speed runs give the same numbers within 1%, at the base and at the head.

| Where | MB | Share | What |
|---|---|---|---|
| Thumbnails | 814 | 35% | 36,000 files, 128, 360 and 512 pixels for each photo, written by the workers |
| `photo.db-journal` | 558 | 24% | 12,532 journals, each made, written (about 44 KB) and deleted |
| `photo.db` | 555 | 23% | about 11 pages written for each commit, into a file of 47 MB |
| The library's copies | 380 | 16% | the photos |
| Other | about 55 | 2% | almost all one file of 50 MB written at start-up, before the import (by its size and folder, the database's backup; a guess) |

- **The thumbnails are larger than the photos because P8's photo is small**: one JPEG of lib60k, 357×233 pixels and about 27 KB (padded to about 31 KB). Its 512-pixel thumbnail is 38 KB. With a camera's photos the thumbnails are a small part of the bytes (a guess, not measured). They are written by the workers, not on the main thread.
- **The database's 1.1 GB is the same pages written again and again.** All 564,000 of its write calls are on the main thread (measured, the thread of each call). Each row's commit copies about 11 pages into a new journal, writes them into `photo.db` and deletes the journal. `PhotoTable` has its rows and seven indexes, and the hash indexes (MD5, XXH3) have random keys, so each row changes its own leaf page in each of them (read; the count of 11 pages per row is the measured mean, the reason is a guess). In one transaction, a page that many rows change is written once. So these bytes, the journal files made and deleted, and the 24% of the main thread should fall together; the round that groups the rows can use the journal's and the database's bytes as a check next to files/s.
- **The database's settings** (read, `DatabaseTable.init()`): `synchronous=OFF` and nothing else; the journal is SQLite's default (`delete`, 4,096-byte pages, the default page cache). With the rows grouped, `journal_mode=WAL`, `PERSIST` or `TRUNCATE` (no file made and deleted for each commit) and a larger `cache_size` are what to look at next; each is measured after the grouping, not instead of it, and `WAL` changes the files next to `photo.db` (`-wal`, `-shm`), so its effect on backups and on the files a user copies has to be settled first.

**Another load on the machine** (measured): during the profile, two processes that are not ours, `curl` and `psql`, took about 12% of all the samples each, almost all in the kernel: the health checks of the containers `magictcg_api` and `magictcg_postgres`, which run every second (`docker inspect`). On an idle VM they are 0.07%. They are in every speed run of the round, for both builds alike.

## An import of photos at a camera's resolution (jpeg24)

P8's photo is 357×233 pixels, so P8 measures the main thread's work for each row and almost no decoding. To see an import of a camera's photos, `build-aux/bench/make-jpeg24-set.sh` makes the set `jpeg24`: 3,000 copies of a 6000×4000 JPEG of 2.5 MB (the largest preview of a Canon EOS 200D RAW of `s1-n99-pairs`), each with its own `ImageUniqueID` and date, 7.1 GB in all. 6000×4000 is the resolution of the Canon EOS R50, the best-selling camera in Japan in the first half of 2026 (BCN); the Sony A7 V and A7 IV (33 MP) lead the lists of US shops. No 33 MP photo is in the corpus. A camera's JPEG at its highest quality is larger than this preview (a guess, not measured), and decoding costs more for more bytes.

**Numbers** (measured; `evt-head`, P8 with `TEST_SET=jpeg24 TEST_N=3000` into 100,000 photos, 3 runs, the health checks of the other containers running):

| | P8, 12,000 photos of lib60k | `jpeg24`, 3,000 photos |
|---|---|---|
| Files/s | about 2,280 | 604, 579, 578 |
| MB/s | about 72 | 1,517, 1,452, 1,451 |
| The main thread busy | about 90% | 49%, 45%, 43% |
| Bytes written | 2.31 GB | 7.96 GB (the copies are 7.5 GB) |

**Profile** (measured; `perf record -a`, frame pointers, one run, cut to the import, 0.85 s to 5.5 s of the record): the 18 CPUs are busy all through the import (2,200 of 2,245 samples in each quarter second), almost all in the workers. libjpeg is 83% of the samples, nearly all under `jpeg_read_scanlines`; the kernel 7%, Shotwell 5%, libc 2%, SQLite 0.1%. Encoding the thumbnails (`jpeg_write_scanlines`) is 3%. `ThumbnailMaker.from_jpeg()` decodes each photo once, at the smallest DCT scale that has the largest thumbnail's pixels (1/8 here, `jpeg_idct_1x1` 2.7%), and makes the three thumbnails from that (read). So what is left is libjpeg's entropy decoding of the whole file, which the scale does not skip (the libjpeg frames have no symbols; that it is the entropy decoding is a guess from the scale). It is about 28 ms of CPU for each photo.

**What it means** (a guess, not measured): an import of a camera's JPEGs is bound by decoding in the workers, on this VM's 18 CPUs and more so on a machine with fewer. Writing the rows in one transaction would not make `jpeg24` faster here, because its main thread is half idle; it is for imports of many small files and for the main thread's time. The round that groups the rows measures `jpeg24` too, to show that it is not slower.

## The cost of the checks (for a later round)

The head's chain took 58 minutes (measured, 14:10 to 15:08): 43 minutes for the build and the full set, and 15 minutes for the speed runs back to back; the runs to 8 and 16 took 12 minutes more. With the load gate, as the goal said, the speed runs were estimated at about 1.5 hours. What could make it shorter, by how much it would save (each saving is a guess until it is tried):

1. **Keep the base's runs.** `equiv-matrix.sh` imports each case into the base and the build, so each step's matrix imports `evt-base` again although it does not change. Keeping the base's libraries and records once for each base commit would halve the time of every equivalence check after the first.
2. **Run the checks that measure no speed side by side.** The matrix, the extras, the invariants, the streamed cases and own-base run one at a time under the bench lock. With 18 CPUs, 4 at a time could take this part from about 40 minutes to 10 or 15. The cases cut short at a set time (the cancel cases) depend on the timing, and would stay one at a time or be compared with more runs of the base, as the observers' cancel case is.
3. **Choose the speed cases by what the round touches.** P8 in every round, at 12,000 files (5 interleaved runs may be enough, as a longer import is less noisy); the other cases only where the round changes their path. This round's change touches only files with dates, so `real3k` (no metadata) says little about it.
4. **Unit tests for the parts that are pure.** `ImportEvents` needs only each event's earliest time and the signals of its changes. Behind a small interface, a unit test could replay thousands of random sequences of joins, moves, emptied events and changed times against the walk in seconds. That is more than the 6 runs of the hook, and the oracle and the hook could then leave the benchmark code. The duplicate decision and the naming of files are other candidates. The cases that check how the parts work together (the database, the signals, the threads) stay runs.
5. **Measure the fixed cost of a run** (the container, Weston, copying and evicting the corpus). If it is a large part of a small case, it is the next thing to cut.
6. **The load gate waits for the runs themselves.** At 14:26 the Docker VM used 1.4 CPUs and the management agents about half of one (measured, `ps`); the other containers' health checks are small when the VM is idle, though not while an import runs ("What to target next"). The gate waits for the 1-minute load average to fall below 5, and that average fades over about a minute, so each speed run waits mostly for the run before it (read, from how the average works). This round ran the speed runs back to back, paired with the base (the owner's decision), in 15 minutes.

With 1 to 4, a step's checks could take about 5 to 10 minutes, and the head's full set about 15 to 20 minutes, from 43 (a guess).

## For the owner

- The fraction-of-a-second case is decided (fork issue #77), and the round keeps today's rule.
- The next target the profile points at is the row's `INSERT` in a transaction of its own, for each file: about a quarter of the main thread at 12,000 files is SQLite making and deleting its journal ("What to target next").
- The health checks of `magictcg_api` and `magictcg_postgres` run every second, and took about 4 CPUs while an import ran. They are not this work's to change; a longer interval, or stopping them during speed runs, would make the runs quieter.
- Nothing is pushed beyond the branch, and there is no pull request.
