# Report: less of the main thread's work for each imported file

Branch `joe/import-v2-main`, from `46450609` (the goal's commit, built as `main-base` on the Mac and `v2-main-base` on rhonas). Goal: `docs/import-v2-main-thread-goal.md`. Every claim says whether it was measured, read (from the code) or is a guess. Speed runs and profiles are on rhonas (Ryzen 9 9950X, 32 threads, through `lanrun` only); checks are on the Mac, with the host quiet (see "The quiet host").

Builds named below:

| Build | Commit | What |
|---|---|---|
| `main-base`, `v2-main-base` | `46450609` | the goal's commit |
| `main-cnt` | `c580ce90` | the base with a counter of the photos that enter "No Event" |
| `main-s1a`, `v2-s1a` | `b2bff222` | step 1: the photos join their events before they are announced |
| `main-s1b`, `v2-s1b` | `2255043f` | step 1: one `Alteration` for media that join an event |
| `main-s2`, `v2-s2` | `02d41817` | step 2: the tag index |
| `main-mcnt`, `main-ext` | `0eb6dcc9`, `e82dbecd` | step 2 with the monitor's event counter; with the outside edit after the import |
| `main-s3`, `v2-s3` | `6d0de9d2` | step 3: the monitor and the import's own files |
| `main-head` | `b4c1359f` | `AUTO_IMPORT=1` for the bench (no product change after `6d0de9d2`) |
| `main-s4` | `5e8aa1b7` | a RAW development held from the monitor (the owner's decision, 2026-12-08) |

## In short

- **Step 1.** A new photo joins its event before the flush announces it. No photo passes through "No Event" (99 of 99 did at the base in `s1-n99`, 0 now, measured), and no per-photo `metadata:event` alteration is sent. The main thread's time per file fell 10.3% (p = 0.0006), and 4.3% more with the shared `Alteration` (p = 0.0012), 7 pairs each on rhonas (measured).
- **Step 2.** The global tag index is made once a batch, and again only when the batch's photos added tags; photos without keywords make none. Same tags in every case. P8 has no tags: no change (−0.2%, p = 0.90). In a set with tags: main ms/file −11.1% and files/s +10.3% (p < 0.0001, 10 pairs on rhonas, measured).
- **Step 3.** The library monitor drops the events of the files the import writes, before it asks for their info, and reads each such file once when it leaves the blacklist. The main thread's time per file fell 11.4% (p = 0.0006); over the whole run, the monitor's share of the main thread fell from 10.75% to 9.49% against step 3's before, and its share for the import's files from 2.13% to 0.86%; an edit by another program after the import is seen as before (measured).
- **At the head against the base** (10 pairs on rhonas, measured): the main thread's time per file −22.6% (0.202 → 0.156 ms, p < 0.0001), its busy share 76% → 59%, files/s +0.8% (3,773 → 3,805, p = 0.005), peak memory +2.7% (p = 0.0001), the workers' load the same. The main thread's CPU did not fall with its callbacks' time: the time freed goes to the monitor's deferred work and to more wakes of the main loop (measured; why the wakes, a guess).
- **Step 3's criterion** ("the monitor's share is lower in a profile"): met against step 3's own before, 10.75% → 9.49% over the whole run; level against the base (9.50% and 9.49%). The owner ruled that this meets the step (2026-12-08).
- **Checks**: every check of the full set passes at the head; the only differences are two timing ones in the observers' record (measured).
- **Files/s at P8 on rhonas is limited by something else**: with the monitor off, step 1 was +0.6% files/s (p = 0.03) for −13.4% main-thread time (measured). What the limit is, is not known (a guess: the claim lock).
- **Peak memory: accepted by the owner (2026-12-08).** Step 1 raised P8's peak memory 2.6% (1,303 → 1,336 MB, p = 0.0006); the rise comes from the new order of the flush, not from the alterations it no longer sends (measured, below). Why, is not known.
- **A bug that was there before, fixed (the owner's decision, 2026-12-08)**: with the SHOTWELL developer and auto-import on, about 40 of 99 RAW developments were imported as photos of their own. A development is now held from the monitor as the copy is (`5e8aa1b7`): 0 in 4 runs, against 40 to 49 (measured).
- **Not done in the goal's form**: the event id is not written in the row's `INSERT`; the flush still writes it with one `UPDATE` a photo (why, below).
- **`jpeg24` on the Mac is not slower**: +1.8% files/s (p = 0.88), main thread −29% (p = 0.010), 8 pairs (measured).
- Product code: +76 code lines, +19 comment, +8 blank against `main-base` (measured).

## The steps

| Step | Commit | What |
|---|---|---|
| 1 | `c580ce90` | bench: count the photos that go into the No Event collection |
| 1 | `b2bff222` | A new photo has its event when the flush announces it |
| 1 | `2255043f` | One `Alteration` for media that join an event, one for media that leave |
| 2 | `e575db56` | bench: `tags-mixed`, 400 photos with keywords and hierarchical tags |
| 2 | `02d41817` | The index of all the tags is made only for photos with keywords |
| 3 | `0eb6dcc9` | bench: count the events that the library monitor's file monitors report |
| 3 | `e82dbecd` | bench: edit imported files as another program, after the import |
| 3 | `6d0de9d2` | A file that an import writes is read once, when it is let go |
| bench | `b4c1359f` | `AUTO_IMPORT=1`: the library monitor imports new files of the library (for the RAW development check) |
| 3 | `5e8aa1b7` | A RAW development is held from the monitor, as the copy is |
| 4 | this commit | The design notes (P10, P16) and this report |

### Step 1: a new photo has its event when it is announced

**What was there (read).** `ImportHandOver.flush()` announced the photos (`LibraryPhoto.global.import_many()`), ran the jobs' `complete()`, then gave the photos their events (`Event.generate_many_events()` → `set_many_to()` → `MediaSource.set_many_to_event()`). Between the two, each photo had no event: the "No Event" view collection took it in, and the per-photo `notify_altered("metadata:event")` took it out again. `freeze_notifications()` defers only `items_altered`, so the announcement was not deferred.

**What a job's `complete()` does (read).** No subclass of `BatchImportJob` overrides `complete()`; the base does nothing. So no job sets an event, and the order can change without a job losing.

**What changed (read).**

- The flush runs `generate_many_events()` before `import_many()`.
- `generate_many_events()` joins each group of photos to its event with `MediaSource.join_many_unannounced()`: it sets each photo's event id (one `UPDATE`, as before) and its event, and attaches them to the event's view collection, without a `metadata:event` alteration. It asserts that the photo has no event yet.
- A new event is made before its first photo is in the collection, so its constructor finds no primary source (`fetch_media()` finds nothing). The event takes its first photo as its primary source after the join (`Event.take_primary_source()`), as its row already says (`EventTable.create()`).
- `Event.on_media_added()` and `on_media_removed()` send one `Alteration` each, made once (`media_added`, `media_removed`). `Alteration.compress()` makes a new object, so sharing one is safe (read).

**The event id in the `INSERT` (not done; read).** The goal asked for it where the event is known at the commit. It is not known there: `ImportEvents` finds only the events this import made, and the commit runs up to a flush earlier, so a user's edit between the commit and the flush (an event merged, renamed, a photo moved) would be lost if the event were fixed at the commit. The `UPDATE` stays at the flush, prepared once (`DatabaseTable.statement_of()`). It is 0.8% of the main thread at the base, mostly SQLite's B-tree work (measured, profile); one `UPDATE … WHERE id IN (…)` per event would save little of that (a guess), so it was not tried.

**The count of `UPDATE`s of `event_id` (measured).** `EventCounts.attached_in_groups` counts the photos joined to an event; each join is one `PhotoTable.set_event()` (read). `s1-n99`: 99 at `main-cnt` and 99 at `main-s1a`; P8 3,000: 3,000 after the step (no base run of P8 3,000 has the count; its code makes one join a photo too, read). The count did not change: the order did.

**"No Event" (measured, `EventCounts.no_event_entered`).** `s1-n99`: 99 at `main-cnt`, 0 at `main-s1a`. P8 3,000 and the `events-*` sets: 0 after the step. The lib12k runs of step 3 show 1 at both `main-ext` and `main-s3` (both after step 1); the counter counts any source that enters the collection, at start too (read), so it may be a photo of the seeded library (a guess); it was not looked into.

**Speed (measured, rhonas, P8 12,000 into 100,000, 7 pairs each, exact rank test).**

| | files/s | main ms/file | main busy | peak MB |
|---|---|---|---|---|
| `v2-main-base` → `v2-s1a` | 3,769 → 3,753 (p = 0.80) | 0.2033 → 0.1825 (−10.3%, p = 0.0006) | 76% → 68% | 1,303 → 1,336 (+2.6%, p = 0.0006) |
| `v2-s1a` → `v2-s1b` | +0.3% | −4.3% (p = 0.0012) | | +0.8% (p = 0.16) |

**Profile (measured).** The event attach (`event_set_many_to`) was 12.7% of the import's main-thread samples at the base; after the step, the join is 4.4% and the event's primary source and the rest about 1.6%. The join's remainder is the `UPDATE` (0.8%) and the event's view collection adding the photos.

**The memory rise (measured, 5 runs each, P8 12,000, rhonas).** To find whether the rise comes from the new order or from the alterations no longer sent, an experiment (`a188c388`, on top of `b2bff222`, not on the branch) kept step 1's new order and sent the per-photo `metadata:event` alteration again after the join. Against the base: `s1a` main −9.7%, peak +1.8% (p = 0.008); the experiment main −9.3%, peak +2.1% (p = 0.016); the experiment against `s1a`: no difference. So both the saving and the rise come with the new order (the photos no longer entering and leaving "No Event"), not with the alterations no longer sent. Why the peak rises when less is done is not known (a guess: the order in which memory is allocated and freed). **The owner accepted the rise (2026-12-08)** for −14% main-thread time.

**Checks (measured, Mac, `main-s1b` against `main-base`, `THUMBNAIL_TOLERANCE=5`).**

- `meson test`: 29 OK.
- Default matrix: 23 SAME.
- `events-span`, `events-day`, `events-edges`, `events-edges:TZ=Europe/Berlin`: SAME; the events oracle 4 of 4 SAME.
- Crash checks: 5 of 5 pass, invariants 0 problems. Crash series at 500, 1,000, 2,000, 3,000, 4,000 and 5,000 ms: 0 problems.
- Observers: all SAME, 0 rule problems, but the first cancel run DIFFERENT: 96 against 63 photos imported before the cancel at 700 ms, a timing difference; the second cancel run SAME. The observers' record holds the import's signals (its lines `imported`, `item`, `added`, `progress`, `complete`), not the collections' alterations (read), so it is the same as the base's: the goal's expected differences (the photos that no longer pass through "No Event", the per-photo `metadata:event` no longer sent) are not in it. They are measured by the counter above (99 → 0), and the second is read from the code (`join_many_unannounced()` sends no alteration).
- Camera: 8 of 8 runs with 0 differences. Hide: SAME on the thumbs, mixed and pairs cards.

### Step 2: the global tag index once a batch

**Read.** `postprocess_imported_media()` called `HierarchicalTagIndex.get_global_index()` inside its loop over the photos, which builds the index from the paths of all tags. Inside the loop, a photo's keywords can make new tags (`Tag.for_path()` adds them to `Tag.global` at once), so the index can change inside the loop, and one index for the whole batch would miss the tags of earlier photos. So the index is made for the first photo with keywords, and again only when `Tag.global.get_count()` has changed since. Photos without keywords make none.

**Checks (measured, Mac, `main-s2` against `main-s1b`).** No set of the matrix had hierarchical tags (read), so `tags-mixed` was made (`build-aux/bench/make-tags-set.sh`): 400 photos with IPTC keywords and `Xmp.lr.hierarchicalSubject`, in runs of 10 that share paths. The compare (`equiv.py`) compares the tags and their photos (read). Results: the default matrix, 23 SAME; `tags-mixed`, SAME, plain and with `SHOTWELL_BENCHMARK_LAZY_JOBS=1`; the crash checks, 5 of 5 pass, invariants 0 problems. `meson test` at the step: 29 OK.

**Speed (measured, rhonas).** P8 (no tags), 7 pairs: main ms/file −0.2% (p = 0.90). Profile: `import_many` 8.5% → 7.3%, the index's share gone.

In a set with tags: `tags-mixed` (made on rhonas with the same script) imported into the library of 100,000, 10 pairs of `v2-s1b` and `v2-s2`, load 0.2 at the start, 1.6 at the end:

| | `v2-s1b` | `v2-s2` | change | p |
|---|---|---|---|---|
| files/s | 2,561 | 2,825 | +10.3% | < 0.0001 |
| main ms/file | 0.2777 | 0.2468 | −11.1% | < 0.0001 |
| main busy | 71% | 70% | −2.0% | 0.036 |
| CPU of all threads, ms/file | 4.600 | 4.562 | −0.8% | 0.18 |
| peak MB | 807 | 804 | −0.4% | 0.11 |

The import of 400 files is short (about 0.15 s), so files/s here is mostly the main thread's; the library has about 20 tags after it (read from the set's design), so in a library with many tags the index that the base made for each photo would cost more (a guess).

### Step 3: the library monitor and the import's own files

**The monitor's share at the base (measured, profile).** About 14% of the import's main-thread samples: the info's completion (`complete_in_idle_cb`, 9.0%, 5.9% of it in `process_query_queue`), the discovery after the start (`notify_directory_files`, 2.7%), the file monitors' events (`g_file_monitor_source_dispatch`, 2.3%). About 7 events reach the monitor for each file the import writes (measured, `MonitorCounts`).

**What the reading found (read).**

- A `CREATED` or `CHANGES_DONE_HINT` event asks for the file's info in a thread (a `GTask`), and the completion on the main thread updates the monitor's map (the file's info, an index by size and time). A `CHANGED` or `ATTRIBUTE_CHANGED` event only looks up the map. The blacklist was asked only after that, in `LibraryMonitor`'s handlers.
- The map is what the monitor knows of the library's files. After the import, `verify_monitorable()` and `check_for_master_changes()` compare a file with the map's info: a file whose size changed is imported again. So the map must have each imported file's info after the import: the file cannot be dropped from the map.
- A file leaves the blacklist 5 s after its photo is in the collections (`HashTimedQueue`), so a monitor that drops its events while it is held must read it once when it is let go.
- The RAW developments (the race of fork issue and fix #72): the worker names a development with `RawDevelopment.make()`, which tells the unit's record of it (`ImportMadeFiles.add()`: the journal and the record), not the blacklist. So a development is not held, and step 3 does not change what the monitor does with it; the RAW development check (below) shows whether one is imported as a photo of its own.

**What changed (read).** `LibraryFiles.claim_unit()` (the names of `write_unit()`, and of a streamed copy's guess) uses `LibraryMonitor.blacklist_new_file()`: the file goes on the blacklist and in a set of held files. `DirectoryMonitor.on_monitor_notification()` drops a held file's events (all but a move) at once. When the file leaves the blacklist, `LibraryMonitor` calls `DirectoryMonitor.reread()`: one info request, in the queue's order, and the map takes the file's info (or drops it, if the file is gone). No change is reported for it.

**The test of an edit after the import (measured, Mac, lib12k: 12,000 files into a library of 12,000, 2 runs each of `main-ext` and `main-s3`).** The bench edits the last 3 imported files as another program, after the import (`SHOTWELL_BENCHMARK_EDIT_AFTER_MS`): one deleted, one with 1,000 bytes appended, one with its modification time set back. Both builds give the same result: the deleted file's photo is offline; the appended file's size in the library is the size on the disk (28,542); the touched file's time in the library is unchanged in both. `main-s3` dropped 44,242 and 41,338 events.

**Events held (measured, Mac, P8 3,000).** 592 of the 618 events in the import's window were dropped. At the end of the lib12k run the base's monitor had handled about 34,000 events and was still behind; `main-s3` had handled its about 88,000 (most of them dropped) and was not.

**Speed (measured, rhonas, 7 pairs, `v2-s2` → `v2-s3`).** Files/s 3,789 → 3,811 (+0.6%, p = 0.016); main ms/file 0.1781 → 0.1578 (−11.4%, p = 0.0006); main busy 67% → 60% (p = 0.0023); peak 1,338 → 1,341 MB (p = 0.90). Profile (measured): in the import's window, the monitor's info completions 15.9% → 3.9% of the main thread's samples, its three rows together 24.2% → 13.7% (see "The profiles").

**The monitor's work over the whole run (measured, rhonas, 4 runs each of `v2-main-base`, `v2-s2` (step 3's before) and `v2-s3`, P8 12,000, 40 s of settling after the import, each run cut to 60 s from the import's start, so that what the base defers is counted too).** Samples of the four runs (499 a second of the main thread's CPU):

| The monitor's work | base | `v2-s2` | head (`v2-s3`) |
|---|---|---|---|
| For the files: info completions (`query_info_queue_element_on_completed`) | 359 | 663 | 102 |
| For the files: the file monitors' events (`g_file_monitor_source_dispatch`) | 114 | 235 | 198 |
| For the files: the blacklist's timer (`HashTimedQueue`, with the head's `reread()`) | 29 | 38 | 71 |
| **For the files, together** | **502** | **936** | **371** |
| For the library: the start-up walk, its completions, the verify jobs, the discovery's end, the close | 3,774 | 3,792 | 3,737 |
| **All of the monitor** | **4,276** | **4,728** | **4,108** |
| All of the main thread's samples | 45,020 | 43,964 | 43,288 |
| **The monitor's share of the main thread** | 9.50% | **10.75%** | **9.49%** |
| The share of its work for the files | 1.12% | **2.13%** | **0.86%** |

Step 3 against its own before (`v2-s2` → `v2-s3`): the monitor's share of the main thread 10.75% → 9.49%, the share of its work for the import's files 2.13% → 0.86% (−60% of those samples). **The owner ruled (2026-12-08) that this meets step 3's "the monitor's share is lower in a profile"**: the step is measured against its own before, and against the base the whole share is level because the monitor's walk of the whole library, the same in every build, is most of it. Against the base, the monitor's whole share is the same (9.50% and 9.49%) and its work for the files is 26% lower. The base's count for the files (502) is lower than `v2-s2`'s (936) although the two run the same monitor code. The base is not behind at the 60 s cut: 4 more runs of the base with 100 s of settling, cut at 60 s and at 120 s, give the same samples for the files in both cuts (347 info completions, 122 event dispatches, measured). So the base does less of this work, not later. The reason is in the events that reach the monitor (measured, the Mac, 3 pairs of P8 12,000 with 40 s of settling, the event counter of `0eb6dcc9` on the base as `04150245`, a build that is not on the branch, and on `v2-s2`'s commit as `0eb6dcc9` itself):

| Events reported by the file monitors | base (3 runs) | `v2-s2` (3 runs) |
|---|---|---|
| `CREATED` | 5,131, 4,026, 6,714 | 7,657, 7,209, 7,807 |
| All | 32,186, 25,073, 42,958 | 49,465, 46,554, 50,390 |

Neither build sees a `CREATED` event for each of the 12,000 files. A folder that the import makes is watched only after the monitor has handled its `CREATED` event on the main thread: it scans the folder first, which reports the files already in it as created, and then adds the folder's monitor (read, `DirectoryMonitor.explore_async()` and the `FType.DIRECTORY` case of the event's completion). A file written before its folder's monitor is added has no file events; the scan reports it once. The base's main thread is the busiest, so it handles a new folder's event later and more of the import's files are found by the scans than by events (the counts are measured; that the timing is the cause is read and a guess). The scans' work is in the "for the library" row. `v2-s2` is step 3's own before, with the same main thread's work around the monitor but steps 1 and 2. `v2-s2` is step 3's own before, with the same main-thread work around the monitor but steps 1 and 2. Most of the monitor's time is its work on the whole library, the same in all three. The events' dispatch is higher in the head than in the base (114 → 198) and lower than in `v2-s2` (235); not looked into further.

**Checks (measured, Mac, `main-s3` against `main-s2`).** `meson test` 29 OK; the default matrix 23 SAME; the crash checks 5 of 5 pass, invariants 0 problems; the bug runs (disk full at the 10th write; the two large videos, plain and lazy) give the same results as `main-s2`'s (9 imported and 90 "Disk full"; 2 of 2 imported, in the same folders); the camera check 8 of 8 runs with 0 differences.

**The RAW development check (measured, `s1-n99`, the monitor and auto-import on, 20 s of settling, the rows of `PhotoTable` that are developments).**

| Developer | `main-base` | `main-s2` | `main-s3` |
|---|---|---|---|
| EMBEDDED | | 0, 0, 0, 0 | 0 in each of 8 runs |
| SHOTWELL | 40, 40, 46 | 47, 30, 39 | 39, 41, 48, 46, 49 |

**A bug that was there before the round: with the SHOTWELL developer and auto-import on, about 40 of the 99 photos' developments are imported as photos of their own.** It is in the base as much as in the head (measured, above; 3 to 5 runs each, so the builds' counts are not told apart). The reading: the v2 import names a development through the unit's record (`ImportMadeFiles.add()`), not the blacklist, so the monitor reads the development's events as those of an unknown file and, with auto-import on, imports it if it gets there before the photo is in the collections (`LibraryMonitor.notify_file_created()`). The fork's fix for the old import (#72) blacklisted the developments; the v2 import never had it (read: `git log -S hide_from_monitor` finds nothing on this branch). EMBEDDED gives 0 because its development is written sooner after the analysis (a guess). Auto-import is off by default (read). It changes what an import gives, so it was the owner's decision; **the owner chose to fix it on this branch (2026-12-08)**.

**The fix (`5e8aa1b7`, read).** The worker's name for a development (`RawDevelopment.make()`'s `named`) is told to the journal, blacklisted as a new file (`LibraryMonitor.blacklist_new_file()`) and held in the unit's record (`ImportMadeFiles.claim()`), as `LibraryFiles.claim_unit()` and its caller do for the copy. The monitor drops its events while it is held, and reads it once when the record is released at the flush or undone (an undo deletes the file first, so the read finds it gone). +4 code lines, +2 comment.

**Its checks (measured, Mac, `main-s4` against `main-head`, the host quiet, 2026-12-08 07:02:45 to 07:25:21).** `build.sh --test` 29 OK; the RAW development check: SHOTWELL 0 of 99 in each of 4 runs, EMBEDDED 0 in each of 4 runs; the default matrix 23 SAME; the RAW cases (`raw600`, `rawjpeg600` and `s1-n99-pairs` with SHOTWELL, lazy, with failures, streamed): 9 SAME; the 20 invariant cases HOLD; the crash checks 5 of 5, 0 problems; the crash series at 500, 2,000 and 4,000 ms, 0 problems; the camera check 8 of 8 runs with 0 differences; the hide check SAME at its three points on the thumbs, mixed and pairs cards. P8 and `jpeg24` have no RAW files, so the speed runs of the head are unchanged by it (read: the call is made only for a RAW file).

## At the head

**Speed (measured, rhonas, P8 12,000 into 100,000, 10 pairs, `v2-main-base` against `v2-s3`, which has the head's product code; load 6.2 at the start, 6.0 at the end).**

| | base | head | change | p |
|---|---|---|---|---|
| files/s | 3,773 | 3,805 | +0.8% | 0.0052 |
| main ms/file (the main thread's callbacks) | 0.2022 | 0.1564 | −22.6% | < 0.0001 |
| main busy | 76% | 59% | −22.6% | < 0.0001 |
| CPU of all threads, ms/file | 4.675 | 4.653 | −0.5% | 0.0052 |
| peak MB | 1,305 | 1,340 | +2.7% | 0.0001 |
| MB written | 1,348 | 1,349 | 0.0% | 0.04 |

**The workers' load (measured, `THREADS=1`, `threads-import.py`, 2 runs each).**

| Run | import | machine idle (of 32) | the worker pool, CPUs | main thread, CPUs | pool threads running, mean |
|---|---|---|---|---|---|
| base 1 | 3.29 s | 44.3% | 16.53 | 0.79 | 20.8 |
| base 2 | 3.16 s | 43.5% | 16.77 | 0.80 | 21.0 |
| head 1 | 3.15 s | 43.3% | 16.86 | 0.78 | 22.0 |
| head 2 | 3.15 s | 43.4% | 16.84 | 0.78 | 23.4 |

The workers have no more to do; the machine is 43% idle in both (measured).

**The main thread does not use less CPU (measured).** Its callbacks take 22.6% less time a file, but the thread sampler gives it 0.78 CPUs in the head and 0.79 to 0.80 in the base, and the profile has about as many samples a run (1,255 against 1,282, −2%). The time that the callbacks free is taken by other work on the main thread:

- the library monitor's work that the base does after the import's window: at the base it falls behind (measured on the Mac at lib12k: about 34,000 events handled by the end of the run, against 88,000 in `main-s3`), so a faster main thread does more of it inside the window. That is why the monitor's info completions grew from 9.0% to 15% to 16% at steps 1 and 2;
- the start-up walk of the library (`notify_directory_files`, the monitor's discovery of the 100,000 files), 2.7% → 5.4%: work that is done in every build, earlier in the head (read: it runs from 1 s after the start until it ends);
- iterations of the main loop that run nothing: `real_main` with no named frame below it, 3.3% → 17.1%, with `g_source_ref` and `g_source_unref_internal` 1.7% → 11.8% of the leaves. The delivery is scheduled when an outcome arrives and none is scheduled (`ImportPipeline.schedule_delivery()`, an `IdleSource` each time, read), so a main thread with time to spare wakes for about each outcome, and each wake prepares and checks every source of the main context. That these wakes are the 17% is a guess from the leaves; the number of wakes was not counted. A guess, too: the context has many sources because the monitor has a file monitor for each folder of the library.

So the import asks 22.6% less of the main thread, and files/s rose 0.8%. The rest of the main thread's time goes to work that was deferred in the base, or to waking up more often. Files/s did not rise more. At 59% busy, the main thread's callbacks are likely not the limit at P8 on rhonas any more (a guess, from a measurement: with the monitor off, step 1 gave +0.6% files/s for −13.4% main-thread time). What limits P8 at about 3,800 files/s on rhonas is not known (a guess: the claim lock, or the reorder buffer's waits).

**The head's checks (measured, Mac, `main-head` = `b4c1359f` against `main-base`, `THUMBNAIL_TOLERANCE=5`, 23:05 to 23:36).**

- `build.sh --test`: 29 OK, 0 failed.
- The default matrix: 23 SAME.
- `collide-pairs`, the SHOTWELL developer cases (`raw600`, `rawjpeg600`, `s1-n99-pairs`, with `OMP_NUM_THREADS=1`), `formats-bad`, `formats-good`, `large-video`, `videos`, `tags-mixed`, plain and lazy where the thumbnails round ran them: 15 SAME.
- The streamed cases (`SHOTWELL_LARGE_FILE_MB=1`, with lazy jobs, failures, one thread): 26 SAME.
- The 20 invariant cases (`equiv-matrix.sh --invariants`): 20 HOLDS, 0 problems.
- `events-span`, `events-day`, `events-edges`, `events-edges` in Berlin: 4 SAME; the events oracle: 4 SAME.
- The crash checks: 5 of 5 pass, 0 problems. The crash series (killed at 500 to 5,000 ms, then started and imported again): 0 problems; each start removes the files of the rows not committed, and the next import has 3,000 rows with no thumbnail missing.
- The bug runs: the same as the base's earlier results (disk full: 9 imported, 90 "Disk full"; the two large videos imported, plain and lazy).
- The RAW development check: EMBEDDED 0 of 4 runs with a development imported; SHOTWELL 42 and 45 (the bug of step 3, as at the base; fixed after these checks by `5e8aa1b7`, whose checks are in step 3).
- Observers: 7 of 8 SAME, 0 rule problems. The first `pairsfail` run is DIFFERENT by one `progress` line (base 0, head 1). The import reports progress only when 250 ms have passed since the last report (`BatchImport.report_progress()`, read), so a short run has one or none by its timing; the base's own runs differ the same way (`n99fail`), and the second `pairsfail` run is SAME.
- The camera check: 8 of 8 runs with 0 differences. The hide check: SAME before the duplicates, after the answers and after the duplicates, on the thumbs, mixed and pairs cards.

**`jpeg24` on the Mac (measured, 8 pairs, the host quiet).** `main-base` against `main-head`, `TEST_SET=jpeg24 TEST_N=3000` into a library of 100,000, back to back, the order alternating; load 4.1 at the start, 9.4 after the first run, 5.8 at the end.

| | base | head | change | p |
|---|---|---|---|---|
| files/s | 537.7 | 547.5 | +1.8% | 0.88 |
| main ms/file | 0.599 | 0.425 | −29.0% | 0.010 |
| main busy | 32% | 24% | −25.6% | 0.010 |
| CPU of all threads, ms/file | 28.36 | 28.32 | −0.1% | 0.37 |
| peak MB | 1,375 | 1,407 | +2.3% | 0.088 |

Not slower; the workers' JPEG decoding sets its speed, as before.

## The profiles, base and head

8 runs of P8 12,000 each, cut to the import, `PERF_SCOPE=main`, DWARF stacks, `mainmerge.py` (measured). Base `v2-main-base`: 10,259 samples, 98.8% reaching `main()`. Head `v2-s3`: 10,037 samples, 98.9%. Shares are of each build's samples; "a run" is samples ÷ 8. GTK and SQLite have no debug symbols in the image, so their inner names are not to be trusted; their totals are.

**What the main loop ran.**

| What | Base, share | Base, a run | Head, share | Head, a run |
|---|---|---|---|---|
| The hand-over's flush (`ImportHandOver.tick`) | 39.7% | 509 | 24.9% | 312 |
| The delivery tick (`ImportPipeline.deliver_some`) | 24.2% | 310 | 24.2% | 304 |
| GTK's frame clock (painting, software renderer) | 13.0% | 167 | 13.9% | 174 |
| The monitor: info completions (`complete_in_idle_cb`) | 9.0% | 115 | 3.9% | 49 |
| The monitor: start-up walk (`notify_directory_files`) | 2.7% | 35 | 5.4% | 68 |
| The monitor: file monitors' events (`g_file_monitor_source_dispatch`) | 2.3% | 29 | 4.4% | 55 |
| The main loop, nothing named below | 3.3% | 42 | 17.1% | 214 |
| Everything else | 5.8% | 75 | 6.2% | 78 |
| **All** | 100% | 1,282 | 100% | 1,255 |

The monitor's three rows: 14.0% at the base, 24.2% at `v2-s2` (after steps 1 and 2: more of its deferred work in the window), 13.7% at the head (measured). In the window, step 3 is lower against its own before (`v2-s2`), and about equal to the base's, which deferred the most; over the whole run, the monitor's share is 10.75% at `v2-s2` and 9.49% at the head, and 9.50% at the base (step 3, above).

**Inclusive, by function.**

| Function | Base | Head |
|---|---|---|
| `import_hand_over_flush` | 33.8% | 20.3% |
| `event_set_many_to` (the base's attach) / `media_source_join_many_unannounced` (the head's) | 13.1% | 4.3% |
| `media_source_collection_real_import_many` | 9.9% | 7.4% |
| `library_photo_import_create` (the row's `INSERT`) | 9.4% | 9.7% |
| `import_decision_ask_library` | 5.0% | 4.8% |
| `database_table_commit_transaction` (the tick's commit) | 3.7% | 3.6% |
| `import_item_finalize` | 2.9% | 2.7% |
| `_events_branch_on_events_altered` | 2.4% | 2.5% |
| `directory_monitor_process_query_queue` | 6.0% | below 2.5% |
| `sqlite3_step`, all callers | 15.0% | 14.9% |
| `g_source_ref` + `g_source_unref_internal` (leaf) | 1.7% | 11.8% |

**What the next round could target (read from the head's profile; the sizes are measured, what they would save is a guess).**

- The delivery's wakes: one `IdleSource` for about each arriving outcome when the main thread has time. A delivery that waits for a few outcomes or a short time would wake less; whether it frees the 17% is not known.
- The row's `INSERT` (9.7%) and the duplicate query (4.8%): the content-identity round (a known-file index) would take the query off.
- `import_many` (7.4%): the view collections' `Thumbnail` objects for each photo, the folders branch.
- GTK's frame clock (13.9%): the benchmark's software renderer; likely smaller on a desktop (a guess).
- The start-up walk (5.4%): it is the monitor's discovery of the whole library, the same work in every build, in the window here only because the import starts 1 s after the program.

## Lines of product code

Over `src/`, without the benchmark-only source (`BenchmarkImport.vala`) and the `#if BENCHMARK` blocks (measured, `tools/loc.py`, as in the earlier rounds).

| Step | Code | Comment | Blank | Files |
|---|---|---|---|---|
| 1 | +20 | +7 | +1 | `Event.vala` +11, `MediaDataRepresentation.vala` +9, `ImportHandOver.vala` 0 |
| 2 | +5 | +1 | −1 | `Photo.vala` |
| 3 | +47 | +9 | +8 | `DirectoryMonitor.vala` +27, `LibraryMonitor.vala` +20, `LibraryFiles.vala` 0 |
| 3, the RAW development (`5e8aa1b7`) | +4 | +2 | 0 | `LibraryImportStages.vala` |
| In all, against `46450609` | +76 | +19 | +8 | |

`BenchmarkImport.vala` (not counted): +59.

## The quiet host

The Mac's host was quiet (`quiet.sh on`: `hindsight`, `magictcg_api` and `magictcg_postgres` paused, Ollama's `hindsight-qwen` unloaded) in these spans (measured, the script's own times):

- 2026-12-07 21:05:16 to 21:07:44 and 21:53:10 to 21:53:59: builds and short runs before the checks;
- 22:06:45 to 23:41:31: every check of steps 1 to 3, the head's full set and the `jpeg24` pairs;
- 23:42:46 to 23:43:38 (`8e071461`) and 2026-12-08 00:04:25 to 00:05:13 (`e1dd5487`): the build and `meson test` of a docs commit at the head;
- 00:13:11 to 00:13:58 (`a6527960`, amended to `69473557`), 00:30:02 to 00:30:50 (`41916c96`, amended to `adcbb95a`), 07:25:46 to 07:26:34 (`d13b9f96`, amended to `080a5817`), 07:45:29 to 07:46:17 (`8ca5a4de`, amended to `f0a69018`), and 08:04:03 to 08:04:51 (`6275bc53`, this text's commit, amended with its span): the same for docs commits that were then amended with their own span, which `comments-only.py` shows changes no code;
- 07:02:35 to 07:25:22: the RAW development fix's build and checks;
- 07:33:52 to 07:43:56: the monitor's event counts.

Each build gave 29 OK, 0 failed. Not quiet: the first 8 s of step 1's checks (started 22:06:37) and two counter-only runs at 22:03:16 and 22:03:21 (the No Event count of `main-cnt` and `main-s1a`). rhonas is not a host that `quiet.sh` touches; its load is written at the start and end of each batch.

## Cost of the checks

Measured from the logs' times.

| What | Where | Time |
|---|---|---|
| Step 1's checks (`ck1.sh`: matrix, events, oracle, crash, crash series, observers, camera builds and check, hide) | Mac | 22:06:37 to 22:20:12, 14 min |
| The outside-edit runs (lib12k, 2 each of `main-ext` and `main-s3`) | Mac | 22:37 to 22:40, 3 min |
| Steps 2 and 3's checks (`ck23.sh`) | Mac | 22:42:44 to 23:05:23, 23 min |
| The SHOTWELL development runs (base, s2, s3, 3 each) | Mac | 23:03 to 23:09, between the runs of the other checks under the bench lock |
| The head's full set (`ckhead.sh`) | Mac | 23:05:24 to 23:35:43, 30 min |
| `jpeg24`, 8 pairs | Mac | 23:35:43 to 23:41:31, 6 min |
| The RAW development fix's checks (`ck4.sh`) | Mac | 2026-12-08 07:02:45 to 07:25:21, 23 min |
| The monitor's event counts (base and `v2-s2`, 3 pairs with 40 s of settling) | Mac | 07:33:52 to 07:43:56, 10 min |
| The builds, the speed pairs (7 at each step, 10 at the head, 5 with the monitor off, 5 × 3 for memory) and the 6 profiles | rhonas | 21:53 to 22:52, about 1 h |
| The set with tags (10 pairs) and the whole-run monitor profiles (4 × 3 runs of 60 s, 4 of 120 s, and their merges) | rhonas | 23:46 to 00:05, 00:06 to 00:12 and 00:15 to 00:29, 39 min |

The Mac builds (`main-base` to `main-s3`, the camera builds) are not counted; each took 1 to 2 min.

## Not done, or not checked

- **The event id in the row's `INSERT`** (step 1): not done; the event is decided at the flush (above).
- **A batched `UPDATE` of `event_id`**: not tried; 0.8% of the main thread at the base (measured), the saving a guess.
- **The memory rise of step 1** (+2.6% peak at P8, p = 0.0006): not explained; accepted by the owner (2026-12-08).
- **The main loop's wakes** (17.1% of the head's main thread): found, not changed; the cause is a reading and a guess, and the number of wakes was not counted.
- **What limits P8 on rhonas at about 3,800 files/s**: not found.
- **`metadata:time` on every attach**: not looked at; step 1 did not show it mattering (measured: the shared `Alteration` cut 4.3% of the main thread's time; what an event reports is unchanged).
- **The lone "No Event" entry in the lib12k runs**: not looked into (a guess: a photo of the seeded library).
- **The idle main loop**: over a 60 s cut of each run (the import, then 40 s of settling), 72% to 74% of the main thread's samples are in the main loop with nothing named below it, in the base and the head alike, about 16 s of the main thread's CPU a run (measured). It runs while nothing is imported; what wakes it was not looked for. A target for a later round.
- **Not checked**: a library with many tags (the set with tags makes about 20); the monitor's behaviour on a library on another file system (the tests use the container's overlay); a desktop session (GTK's painting).
- **Harness**: the scratchpad's `rstep.sh` piped the build through `grep … || true`, so a failed build would not have stopped a job; every build's log shows 29 OK, 0 failed, and the script now stops on a failure. `pairs.sh` in the repository ends with `|| echo` on its summary; left as it is.
- **The host was not quiet** for two counter-only runs (22:03:16 and 22:03:21) and for the first 8 s of step 1's checks.
