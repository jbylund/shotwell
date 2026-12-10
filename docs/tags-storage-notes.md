# Tags as rows: where we are (2026-12-09)

Branch `joe/tags/rows` (worktree `~/scratch/shotwell-tags-rows`), from `joe/tags/storage` (composite 6f52467e).
Goal: docs/tags-goal.md. Plan: docs/tags-plan.md (S3). Status: **not done**. One stop condition is open (trash / undo trash), see "Open problem".

## What is built (schema 25 -> 26)

| Commit | Change |
|---|---|
| f6325962, c711583e | bench fingerprint of tags (`FINGERPRINT=1`: tag_hash, visible_hash, counts; tags sorted) |
| e4783bdd | S1+S2: `Tag` tree table (`parent_id`, `name`, unique index on `(coalesce(parent_id,0), name)`) and `TagMembership(tag_id, media_type, media_id)` WITHOUT ROWID + index by media; one-way migration `TagTable.upgrade_to_rows` |
| 819ab0b8 | S3: only each photo's terminal tags are stored; ancestors implied; writers keep the set terminal (`store_memberships`, `forget_memberships`, `give_parent_rows` in `src/Tag.vala`) |

The in-memory model is unchanged (each Tag keeps a ViewCollection with its descendants' photos). Only persistence changed.

Uncommitted before this note: `src/BenchmarkTagTiming.vala` (TAGTEST=2 timing probe), `src/meson.build` entry, `docs/import-measurements/tags-storage/compare.sh`.

## Checks (all pass)

- Unit tests: 30 pass, including `tag-table` (4 cases: migration, byte-compare of two spellings, htags names, rows/integrity).
- `TAGTEST=1` scripted writer test: 94 checks, 0 failures, at 100k light and heavy; database equals memory and is terminal.
- Fingerprints equal to schema 25 (base) after migration, S2 and S3 builds, tag_hash / visible_hash:

| Snapshot | tag_hash | visible_hash |
|---|---|---|
| heavy 100k | e220128bbeae722b | 7164261d3f04e9d6 |
| light 100k | 091e00d612ecb35e | 986950f805718906 |
| light 1M | 9d8c099ae16ff81b | c147935c0e09155a |
| heavy 1M | 10dd906c57ac4b12 | c6f17739b51c7f5d |

- S3 integrity: `tag_rows` = `visible_memberships`, `tag_strays` = 0. The S3 build opens an S2-form database (strays 2,115,195 at 300k heavy) without error.

## Migration

| Snapshot | S2 | S3 |
|---|---|---|
| heavy 100k | | 0.98 s |
| heavy 300k | | 3.45 s |
| heavy 1M | 6.9 s | 11.05 s |
| light 1M | 0.5 s | 0.6 s |

Heavy 1M database: 622 MB -> 811 MB file under S2. Under S3 used pages are 539 MB, but the file stays 811 MB until a VACUUM (owner decision).

## Start-up, partial (round 1 to 2 of 3; host was loaded, relative only)

Median `import_start_s`, base vs S3:

| Snapshot | Base | S3 | Change |
|---|---|---|---|
| 100k untagged | 1.35 | 1.31 | -5% |
| 1M untagged | 12.4 | 12.8 | +4% (noise range; re-check) |
| heavy 100k | 2.96 | 2.28 | -24% |
| heavy 300k | 8.29 | 6.89 | -18% |
| heavy 1M | 31.7 | 24.2 | -26% |
| light 100k | 1.48 | 1.47 | -1% |
| light 1M | 14.5 | 14.2 | -3% |

Predicted: heavy faster (no string split, no per-membership fetch), light and untagged unchanged. Matches.

## Trash and undo trash: not a regression of the structure (2026-12-09, later)

The first single runs (300k heavy, 10k photos) looked 5-10x slower than base. Taken apart:

- **Writers are not the cost.** Counters in the S3 handlers (temporary, removed): at 10k photos a trash makes 1,446 handler calls and 155,612 rows, and the scan of children plus all SQL took 0.3 s of 60 s; at 6k, 0.19 s of 12 s. One transaction and one statement per call, as designed.
- **The time is the progress dialog spinning the main loop.** `perf` (fp, 3k and 6k photos): `progress_dialog_monitor` -> `spin_event_loop` -> `g_main_context_iteration`, with `g_source_iter_next` / `g_source_unref_internal` at the top. The benchmark's own idle wait in `time_tag_op` adds to it. Base has the same path.
- **The numbers move 3-7x from run to run on one build.** S3 trash 10k: 18.8 s and 59.7 s; S3 undo trash 10k: 126.6 s and 72.5 s. Base at 6,000 photos, two runs: trash 19.0 s and 8.4 s, undo trash 45.2 s and 6.7 s. Cause of the variance not found (the main loop and what is pending in it, not tags). It is not averaged away.
- **Interleaved, 6,000 photos, 300k heavy** (load 4-6; ms until idle):

| Run | Build | trash | undo trash | untag | undo untag |
|---|---|---|---|---|---|
| 1 | base | 18,970 | 45,205 | 38 | 10,084 |
| 1 | S3 | 9,123 | 10,460 | 59 | 9,699 |
| 2 | base | 8,444 | 6,662 | 40 | 9,881 |
| 2 | S3 | 8,375 | 20,722 | 57 | 9,367 |

Ranges overlap. This does not show S3 slower than base for trash or undo trash, and does not show it faster. What did measurably change: untag is +20 ms at 6k (+30 ms at 10k) because it now deletes rows (about 3 ms per 1,000 rows); it is 40-60 ms against 10 s for undo untag, which is the same in base (about 10 s at 6k, 28 s at 10k: pre-existing, outside this change).

**With the directory monitor off (`MONITOR=0`) the runs are repeatable and S3 is not slower.** The variance above came with the monitor on. Prediction before measuring: undo no longer rewrites the lists, so undo trash should drop; trash and undo untag should not move; untag pays for deleting rows.

300k heavy, 3,000 photos, 2 interleaved rounds (ms until idle):

| Operation | base | S3 | Change |
|---|---|---|---|
| trash | 2,898 / 2,803 | 2,148 / 2,076 | -26% |
| undo trash | 2,777 / 2,332 | 697 / 736 | -70% |
| undo untag | 2,216 / 2,238 | 2,119 / 2,058 | -5% |
| untag | 25 / 25 | 37 / 32 | +10 ms |

1,000,000 heavy, 10,000 photos, 2 interleaved rounds (ms until idle; start-up `import_start_s` of the same runs: base 30.9 / 30.4, S3 23.2 / 24.6):

| Operation | base | S3 | Change |
|---|---|---|---|
| tag | 591 / 590 | 601 / 656 | +2% to +11% (noise range; re-check) |
| trash | 13,089 / 13,964 | 10,645 / 11,531 | -18% |
| undo trash | 11,028 / 12,228 | 2,477 / 2,859 | -77% |
| undo untag | 29,618 / 29,885 | 27,870 / 28,259 | -6% |
| untag | 69 / 64 | 86 / 100 | +17 to +36 ms |

Agreed with the prediction: undo trash fell (the lists are not rewritten); trash fell a little; untag costs the row deletes (tens of ms). Nothing is slower at 1M heavy except untag by tens of milliseconds, and tag within noise.

What is left, in seconds, at 1M heavy, and what it is: **undo untag 28 s and trash 11 s** are in base too (13 s and 29 s). They are the progress dialog spinning the main loop and the views and thumbnails of each photo, not tag storage: the S3 writers take 0.2-0.3 s of them (counters, removed). They are not part of this round.

So the stop condition (a step makes undo slower at 1,000,000 heavy photos) does not hold: undo trash is 4x faster, undo untag the same.

## Not done yet

- The ops table at 100k and light, and a third interleaved round (the 1M table has 2 rounds; `TAGN=n` sets the probe size, `MONITOR=0` gives repeatable runs).
- Finish compare.sh (3 rounds; 28 of 42 start-up lines; 4 ops lines at the time of writing); medians with base in every comparison; peak memory.
- Search with tag text (composite-search-before-after.md cases): predicted no change, not measured.
- Report on what start-up still builds for tags (L2/L3) and ASK the owner before changing it.
- Update docs/tags-plan.md where wrong.
- Reading tags from metadata on import / reimport is not covered by the scripted test.
- S2 vs base comparison on the stray-row snapshot (run killed, exit 137).
- Push `joe/tags/rows` (normal push only, no PR until the owner says).
- Unpause containers: `docker unpause hindsight magictcg_api magictcg_postgres`.

## Owner decisions open

- Name matching in the unique index: bytes today (as the old UNIQUE), provisional.
- Migration synthesises missing parent rows with new ids; unknown legacy tokens are dropped and counted.
- Database file stays 811 MB until a VACUUM.
- Anything that changes what start-up builds (L2/L3).

## How to rerun

```
SHOTWELL_BENCH_IMAGE=shotwell-bench:p8 build-aux/bench/build.sh [--test] NAME SOURCE   # builds tags-base, tags-s2, tags-s3 exist
docker pause hindsight magictcg_api magictcg_postgres; ollama stop hindsight-qwen
docs/import-measurements/run-startup.sh list                                       # snapshots: cv2t-* (base), t26-* (S3), t26a-* (S2)
FINGERPRINT=1 / TAGTEST=1 / TAGTEST=2  docs/import-measurements/run-startup.sh ...   # fingerprint, 94 checks, 10k timing
docs/import-measurements/tags-storage/compare.sh 3                                 # interleaved base vs S3, 3 rounds
```

Use `/usr/bin/grep` in scripts (grep here is an rtk wrapper). Results: docs/import-measurements/tags-storage/compare-startup.txt, compare-ops.txt.

## Where `tags-plan.md` is wrong or needs a number (the file is on `joe/startup2/tags`, not edited from this branch)

- "Undo of the trash takes 3.5 to 4.0 s, and 2.27 s of it is rewriting the tags' id lists" (300,000 photos, 10,000 restored): measured here at 300k heavy with 3,000 photos and the monitor off, base 2.3-2.8 s and S3 0.7 s for undo trash; at 1,000,000 heavy and 10,000 photos base 11.0-12.2 s and S3 2.5-2.9 s. The prediction (undo stops rewriting the lists) held, and the larger part of the base time at 1M is also the list rewrite.
- The plan says S3 keeps "about a third of the rows" and the offline experiment found 34.4%: the real migration gives `tag_rows` = `visible_memberships` = 2,375,965 of 6,904,803 memberships at 1M heavy, 34.4%. Agrees.
- Not in the plan: runs with the directory monitor on make trash and undo trash vary 3-7x from run to run on one build (base too), so the timing probe must run with `MONITOR=0`.
- Not in the plan: the migration time (11.05 s at 1M heavy for S3, 6.9 s for S2) and that the database file does not shrink until a VACUUM.

## Start-up, 4 interleaved runs each (monitor on, `import_start_s` median; peak RSS before import in MB, median)

Prediction before measuring: heavy faster (no string splitting, no `fetch_media` per membership) and lighter (the id strings are gone); light and untagged unchanged. The host was loaded and then on battery; the runs alternate with the baseline, so the change is relative.

| Snapshot | base s | S3 s | Change | RSS base | RSS S3 |
|---|---|---|---|---|---|
| 100k untagged | 1.33 | 1.31 | -2% | 516 | 522 |
| 1M untagged | 12.38 | 12.84 | **+4%** | 4,421 | 4,417 |
| light 100k | 1.50 | 1.48 | -1% | 582 | 575 |
| light 1M | 14.53 | 14.22 | -2% | 5,023 | 4,982 |
| heavy 100k | 2.88 | 2.30 | -20% | 852 | 807 |
| heavy 300k | 8.42 | 6.88 | -18% | 2,341 | 2,205 |
| heavy 1M | 30.32 | 24.16 | -20% | 7,609 | 7,152 |

Agreed with the prediction, except **1M untagged: +4% (0.45 s), in every pair of runs (base 12.16-12.48, S3 12.55-13.18)**. The libraries have no tags, so the cost is in what the schema-26 code does with none (the read of an empty `TagMembership`, the empty tree arrays, the larger schema upgrade check); not found yet. The owner accepted it (4% on the untagged fast path for 20% on heavy). A control then showed it is not code: base 12.34 / 12.58 / 12.70 s; S3 on the old snapshot 12.55 / 12.37 / 12.42 s; S3 on a fresh migration of the baseline snapshot 12.88 / 12.55 / 12.48 s (3 interleaved rounds). The perf difference was in `photo_table_get_all` (unchanged code), so it is the snapshot's layout.

## Keywords written into the files

`FINGERPRINT=1` now also hashes, for every photo, the keywords that `set_user_metadata_for_export` hands to the file: the names of its tags in the order it has them (`keywords_hash`) and sorted (`keywords_sorted_hash`). Equal between base (`tags-base-kw`, schema 25 snapshot) and S3 (`tags-s3-kw`, migrated snapshot): heavy 100k `d59c87e8d1df4c82` (both hashes), light 100k `986950f805718906` (both). `src/Photo.vala` and `src/MetadataWriter.vala` are unchanged from the composite. The tags of exported files are compared in "Final report" point 4 (an export of 150 tagged photos, read back: equal).

## Separate problem: trash and undo trash with the directory monitor on (not caused by tags)

With the monitor on (the default), the same build takes 3-30x different times for the same trash or undo trash, on base too. Base at 300k heavy, 3,000 photos, monitor on, interleaved, undo trash: 40.6 s, 19.8 s, 119.3 s against 2.3-2.8 s with `MONITOR=0`. The profile (monitor on, S3 build): about half of the time is `progress_dialog_monitor` -> `spin_event_loop` -> `g_main_context_iteration`, in `g_source_iter_next` and `g_source_unref_internal`, plus `directory_monitor_notify_directory_files_co` at about 5%.

Trash itself moves no file and `LibraryMonitor.vala` does not react to it, so the cause is the monitor's own work, which is running when the probe starts. The probe can wait for the end of the monitor's first sweep (`WAIT_DISCOVERY=1`; it connects `discovery_completed`, `watch_discovery()` in `src/BenchmarkTagTiming.vala`): at 300k the sweep takes **28-36 s**. Waiting does not give a quiet library: with the wait, trash of 3,000 took **58 s** in both runs (5 s without the wait) and undo trash 2.3-2.8 s; the next tag operation needed 4.4 s to be idle (0.2 s with the monitor off). So work runs after `discovery_completed` too (the comment at `LibraryMonitor.vala:514-519` says a scan of the tombstoned files is launched, and the verifies of the monitorable files follow). Not found yet: what that work is and how long it lasts; whichever operation overlaps it pays. The open questions: the same profile for the 58 s trash; whether a coarse "moving files" lock (an import takes it, the monitor takes it for a sweep) would help; trash and undo moves no files, so such a lock would not touch this case. To be followed up apart from the tags work.

## Undo untag: a quadratic that was already in base, fixed (commit 0aad68c0)

Profile of undo untag (monitor off, 3,000 photos) and timers in `attach_many`: `attach_many` was called 6,006 times per tag for 6,000 photos, each call over all 6,000, nearly all finding the view already there. `TagUntagPhotosCommand.do_attach` looped over `detached_from.get_all_keys()`, which for a multimap lists a key once for each of its values. `get_keys()` lists each tag once. Undo untag of 10,000 photos at 1,000,000 heavy, monitor off: base 28.9 s, S3 before the fix 27.9 s, S3 with the fix **0.07 s**. The scripted test (94 checks, 0 failures) and the fingerprints are unchanged. The fix is in `src/Commands.vala`, applies to schema 25 as well, and is independent of the tag storage.

## Trash: where the 3,000-photo trash goes (monitor off, 300k heavy, perf fp)

Trash is 2.1 s for 3,000 photos and 10.9 s for 10,000 at 1,000,000 heavy (base 14.2 s). Of the samples under the trash command: about 28% is the layout reflow run by the progress dialog's event loop (`checkerboard_layout_build_estimate` -> `row_metrics` -> `g_object_unref`); about 40% is the handler of the unlinking container collections, and of that about half is the event's `break_link_many` (`media_source_set_many_to_event` -> `Event.detach` -> `events_branch_reparent_event`, the events branch of the sidebar and its comparator `event_get_start_time`) and about 41% is the tags (`Tag.detach_many`; its database writes are 7% of the handler). So the tags are around 15% of a trash, the events branch and the layout most of the rest. Undo trash (0.7 s for 3,000, 2.7 s for 10,000 at 1M) is `source_collection_relink_many` -> `Tag.attach_many` and `convert_backlink_to_container`.

## Search with tag text (300k heavy, 3 interleaved rounds, `filter_ms` median; the hook of `joe/tags-search-bench` on both builds; `compare-search.txt`)

Prediction before measuring: no change, the predicate over a photo's tags is the in-memory one in both. **Not borne out.**

| Text | shown | base ms | S3 ms | Change |
|---|---|---|---|---|
| "Seed 03-04" | 4,322 | 670 | 732 | +9% |
| "00-01-19" | 28,511 | 578 | 554 | -4% |
| "zzzz" | 0 | 528 | 525 | -1% |
| "s" (hides nothing) | 300,000 | 515 | 668 | **+30%** |
| clear the search | 300,000 (+1) | 280 | 335 | **+20%** |

"s" and clear are slower by 150 ms and 55 ms, with three runs each not overlapping. Not found yet. Hypothesis (a guess): a photo's tag list (`Tag.global.fetch_for_source`) is built in a different order after the schema-26 load (by media, tags by id) than before, and the search stops at the first tag whose text matches, so the order changes how many tags are tested. To check: the same run with the list sorted as before, or the count of tags tested per photo. The snapshot of S3 also holds one more photo (the clear case shows 300,001).

### Search: the +30% and +20% were the extra photo of the S3 snapshots (resolved)

The S3 snapshots hold one more photo than the baseline ones (the harness imports `IMG_000000.JPG` when it migrates; `migrate` does it too, so a fresh migration does not remove it). The text "s" does not match that photo's name, so in S3 it hides one photo (the slower path: the shown list is built) while in base it hides nothing. The profile showed `memcpy` and `malloc` in S3 only. With a text that matches every photo of both libraries (`_`, 3 interleaved rounds, `compare-search-all.txt`, `filter_ms` median): `_` base 503, S3 499; `_0` base 454, S3 490 (runs 423-581 and 465-534: overlapping); clear the search base 298, S3 280. No difference. The numbers of the previous section stand as measured but are not a difference of the schema.

Not unlocked yet: a search that SQLite resolves (the plan's "Search under S3", 25-257 ms for the tag part at 1M offline). The type checks (`g_type_check_instance_is_a`, `g_type_interface_peek`, `..._fundamentally_a`: about 40% of the samples of a search in both builds, from the casts and the generic Gee calls in `view_filter_predicate` and the predicate) are in base too.

## What start-up still builds for tags (definition 3 of the work; the owner decides, nothing is changed)

Source: `perf` (fp, main thread, 499 Hz) of the S3 build on the heavy 300,000 snapshot, monitor off (`startup-t26-tags-heavy-300000-tags-s3w-1.perf.data`; the same run also does the 3,000-photo operations, which `tag_init` does not overlap). Start-up of this library takes 6.9 s; **`Tag.init` is 2.80 s of it (about 40%)**, and under S3 the reading of the memberships is 6% of that:

| Part of `Tag.init` | s | share |
|---|---|---|
| `TagSourceCollection.notify_container_contents_added`: the maps by photo, `source_map` (list of tags) and `sorted_source_map` (a `TreeSet` ordered by name, with `compare_names`) for each photo of each tag | 1.31 | 47% |
| the views of each tag: a `ThumbnailView` and `ViewCollection.add_many` / `DataCollection.add_many` / `SortedList` batch, for each photo of each tag | 0.76 + 0.30 notify | 27% + 11% |
| `Tag.compare_names` (inside the sorted sets) | 0.32 | 11% |
| reading the rows (`read_memberships`, SQL, the arrays) | 0.16 | 6% |
| everything else (subscribe, object construction, sqlite) | the rest | |

What that says about the two options of `tags-plan.md` (both change what is built when, so both are the owner's):

- **L2, a tag's views made on first use** (a slower first opening of a tag): removes the second row (about 1.1 s of 2.8 s at 300k heavy, the `ThumbnailView` objects and their collections), and the notifications to the maps would still run.
- **L3, a photo's tags looked up for what is shown** (the tag list of a photo from the rows, with the virtual page, instead of `source_map` and `sorted_source_map` for every photo): removes the first and third rows (about 1.6 s), and `Tag.get_sources()` / counts of a tag would come from the index.
- Both together leave about 0.2 s of the 2.8 s (the row read), at 300k heavy; start-up would be about 4.3 s instead of 6.9 s. A guess: the numbers at 1,000,000 heavy scale with the 6.9 million memberships (24.2 s now; `Tag.init` would be about 40% of that too). The `Thumbnail` objects, the per-photo signal connects and the events/folders branches stay out of this round.

Asked of the owner: do L2, L3, both, or neither; and if L3, whether the search predicate and the metadata writer (the other users of `fetch_for_source`) should read the index too.

## Final report (2026-12-09), branch `joe/tags/rows`

Third round at 1,000,000 heavy, 10,000 photos, monitor off, base against S3 with the undo fix (ms until idle): tag 607 / 571; trash 13,562 / 11,158; undo trash 13,036 / 2,417; undo untag 28,412 / 74; untag 86 / 84. With rounds 1 and 2 (above) the three agree: trash -18% to -20%, undo trash -77% to -81%, undo untag the fix (28 s -> 0.07 s, also valid on schema 25), untag +0 to +36 ms, tag within noise.

**Definition of done, point by point**

1. Checks before any change: fingerprints on cv2t heavy and light, 100k and 1M, equal across migration (tables above); `FINGERPRINT=1` also hashes the keywords that are written (equal).
2. Migration: one transaction, one way; times and sizes above (11.05 s and 622 -> 539 MB used / 811 MB file at 1M heavy); legacy plain-number ids and two spellings of one name tested in `tag-table` (30 unit tests pass). Name matching is by bytes, as the old UNIQUE: **provisional, the owner's decision**.
3. Writers: the scripted test (`TAGTEST=1`, 94 checks, 0 failures; the database equals memory and is terminal after each step; the integrity query is 0). Readers tolerate a stray row (S2-form snapshot opens with 2,115,195 strays). Reading tags from the keywords of a file on import and reimport: 10 more checks in the scripted test (104 checks, 0 failures at 100k heavy and light) that run the sequence of `apply_user_metadata_for_reimport` (flat keywords, then the hierarchical paths, with a child before its parent, the same file twice, the parent of a tag the photo has, a child of the tag the photo has, a flat keyword that no tag has): the database equals memory and is terminal after each. The test copies that sequence; it does not read a real file. **Not tested: looking at remove-and-undo in the running app.**
4. No visible change: sidebar and visible tags (fingerprint) and the keyword lists given to the writer (`keywords_hash`, equal) are the same. The tags that an export writes into a file: `FINGERPRINT=1` exports the first 150 tagged photos, reads back `Xmp.dc.subject`, `Iptc.Application2.Keywords` and `Xmp.lr.hierarchicalSubject` as the file has them (values in order) and hashes them: heavy 100k `f3a8d3a58086e209` (900 values), light 100k `d3e4d5901c3d875f` (440 values), equal between base (`tags-basee`, schema 25) and S3 (`tags-s3e`). Not tested: the two named cases (two photos with different tags of one name, a photo whose parent is also tagged) as separate files; they are in the scripted test for the database and the visible tags, and in the 150 only if the library has them. `Photo.vala` and `MetadataWriter.vala` are unchanged from the composite.
5. Numbers: start-up (4 interleaved runs, medians), peak RSS before import, tag / untag / undo untag / trash / undo trash (3 rounds at 1M heavy, 2-3 at 300k), search with tag text (3 rounds): all in the sections above, with the prediction before each. Disagreements with the prediction: search "s" and clear looked slower and were the extra photo of the snapshots (resolved); the trash and undo-trash slowdown of the first runs was the directory monitor (also in base); the 4% at 1M untagged was the snapshot's layout. **Peak memory is RSS before import only**, one run per cell of the comparison (the earlier runs overwrite the JSON); not the peak during the operations.
6. One structural change per commit: e4783bdd (S1+S2), 819ab0b8 (S3), 0aad68c0 (undo untag fix, independent); the rest are measurement hooks and notes. The numbers of each step are in this file, not all in the commit messages.
7. No new hang: one run hung (the S2 ops probe, 40 min, killed); trash with the monitor on takes up to 119 s in base too.
8. Notes: this file. `tags-plan.md` is on `joe/startup2/tags`, not edited from this branch; its corrections are in "Where `tags-plan.md` is wrong".

**Not done or not checked**: the S2 build against the baseline on the stray-row snapshot (run killed, exit 137); peak memory during operations; the 100k and light operation tables; `tags-plan.md` edits; the SQL-resolved search and the type-check experiment (`-DG_DISABLE_CAST_CHECKS`), both optional; the monitor's work after `discovery_completed` (58 s trash) is not profiled.

**Owner's decisions**: name matching (bytes now); the migration synthesises missing parent rows with new ids and drops unknown legacy tokens (counted); the database file stays at its old size until a VACUUM; L2 / L3 (above); whether the undo-untag fix goes upstream (it is independent of the schema).

## Compaction at the end of the migration (the owner's choice, 2026-12-09)

`TagTable.compact_after_upgrade()` runs `VACUUM` after the migration's transaction when the free pages are a tenth of the file or more (a library with few tags would otherwise rewrite the whole file for nothing). Measured by `migrate` with the build `tags-s3v` (a loaded host; the file sizes are exact):

| Library | schema 25 file | schema 26, no VACUUM | schema 26, with VACUUM | VACUUM time | migration time |
|---|---|---|---|---|---|
| heavy 300k | 183 MB | 238 MB | **144 MB** | 0.6 s | 5.1 s |
| heavy 1M | 622 MB | 811 MB | **495 MB** | 2.1 s | 17.8 s (11 s on a quiet host) |
| light 1M | 482 MB | 498 MB | 498 MB (not run: under a tenth free) | none | 0.9 s |

The file is 20% smaller than before the migration at heavy 1M (the terminal-only rows and the integer keys cost less than the strings). VACUUM needs free disk of about the size of the database while it runs. 30 unit tests pass.

## Run-time checks (issue #96): what they cost, as an investigation only

Same code, built with `-Dc_args=-DG_DISABLE_CAST_CHECKS` (`tags-s3nc`) and with `-DG_DISABLE_CAST_CHECKS -DG_DISABLE_CHECKS` (`tags-s3nk`); the checks are not to be turned off in a real build. 300k heavy, 3 interleaved rounds of the search, medians of `filter_ms` against the same code with the checks (`tags-s3h`):

| Search | cast checks off | cast checks and `g_return_if_fail` off |
|---|---|---|
| "Seed 03-04" | -4% | -11% |
| "00-01-19" | -2% | -12% |
| "zzzz" | -1% | -12% |
| "_" (shows all) | -6% | -13% |
| clear | -4% | -7% |

1M heavy, 10,000 photos, monitor off, 2 rounds: trash 12.3 / 11.6 s with the checks, 9.9 / 9.5 s without (-19%); undo trash 2.9 / 2.5 s and 2.3 / 2.3 s (-15%); tag, untag and undo untag the same.

So the type checks are worth 12 to 20% of a search or a trash, not 40%: the casts alone are 1 to 6%, the `g_return_if_fail(GEE_IS_...)` at the top of every Vala method and generic Gee call are the rest. In the profile without the checks `g_type_check_instance_is_a` is 0.3% (from 15.8%), and the time that remains is the real work: `g_object_ref` / `unref` (about 10%, with the `pthread_mutex_unlock` of the toggle refs), `gee_abstract_map_get` and the interface dispatch (`g_type_interface_peek`, 4%). Fixing hot call sites would need the loops of `view_filter_predicate`, `ViewTracker.count_visible` and the sorted lists to avoid generic Gee calls and the casts in the per-photo path; the sampled percentages of the checks overstate their cost because the functions are small and the samples shift to the code around them when they go.
