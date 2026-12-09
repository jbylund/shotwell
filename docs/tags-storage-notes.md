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

## Open problem: trash and undo trash are slower (stop condition)

300k heavy, TAGTEST=2, single run, ms until idle:

| Operation | base | S2 | S3 |
|---|---|---|---|
| tag 10k | 545 | 568 | 570 |
| untag 10k | 40 | 48 | 70 |
| undo untag 10k | 28,538 | 27,583 | 28,321 |
| trash 10k | 12,571 | 59,898 | 18,784 |
| undo trash 10k | 13,362 | 76,077 | 126,591 |

(Undo untag at about 28 s is the same in base: not from this change.)

docs/tags-goal.md stop condition: a step makes start-up, undo or search slower at 1,000,000 heavy photos. Undo trash is 6-10x slower at 300k. Not yet measured at 1M.

Not yet found. The handler writes once per batch per tag (`run_memberships` is one transaction, one prepared statement), so per-row autocommit is not the cause. Suspects, to profile first rather than guess:
1. `has_child_holding` / `parent.contains(source)` per source, for every ancestor tag, per batch (loops over children).
2. The reconcile moves rows to and from the parent per tag, so one trash of 10k touches many tags and each does DELETE + INSERT of 10k rows.
3. `give_parent_rows` called from `destroy()` and `forget_memberships`, repeated per tag.
4. Host load (was 18 at start, 3.4 now): rerun on a quiet host before concluding.

Next: rerun TAGTEST=2 quiet (containers paused), profile the S3 build with perf on the trash step, fix, re-run at 300k and 1M.

## Not done yet

- Fix the trash / undo trash slowdown; rerun ops, then 1M heavy.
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
