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
