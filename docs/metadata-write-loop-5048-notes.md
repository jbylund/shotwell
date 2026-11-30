# Upstream #5048: endless "Writing metadata to files"

Status as of 2026-11-18: REPRODUCED in Docker and a fix verified. The freeze/thaw theory below was wrong; see "Result" first. The fix is uncommitted in the worktree `.claude/worktrees/fix-5048` (branch `joe/gitlab/metadata-loop-5048`, off master).

## Result (read this first)

Reproduced with the 33.0 tag and with current master-based code (which includes 06e0e039; 06e0e039 first shipped in 33.1). Three JPEGs with editables were each rewritten 12 times in 40 s (every ~3 s, no end); a JPEG without an editable was written once.

Root cause: `PhotoMetadata.get_gps_coords()` ([src/photos/PhotoMetadata.vala:1214](../src/photos/PhotoMetadata.vala#L1214)) can return `has_gps = 1` with NaN longitude and latitude (exiv2 reports GPS info for empty or malformed GPS tags). The master file reads as `has_gps = 0` and the editable reads as `(1, NaN, NaN)`. After each write both are reimported: the master sets the row to "no GPS", the editable sets it back to `(1, NaN, NaN)`. Each flip emits `metadata:gps` (`Photo.set_gps_coords` notifies unconditionally; the master path compares the structs with `!=`, and NaN != NaN), and `metadata:gps` is in `INTERESTED_PHOTO_METADATA_DETAILS`, so MetadataWriter marks the photo dirty and writes it again. A photo with no editable has only one source, so it settles.

Fix (verified): in `get_gps_coords()`, treat NaN coordinates as "no GPS" (`has_gps = 0`). Result in the same 40 s run: each file written once, 7 "adding photos to dirty list" lines instead of 43. This one change is enough; I tested it alone (ablation).

Things I tried that did NOT fix it, each tested in Docker: gating the unconditional `notify_altered` in `finish_reimport_editable` on `!metadata_only` (the unconditional list is real but is not what loops); a change check in `Photo.set_gps_coords`; `GpsCoords.equals` instead of `!=` in `prepare_for_reimport_master`. Probably worth a follow-up cleanup, not needed for this bug. Also noticed: the list there is missing a comma (`"...exposure-time" + "image:editable"`).

Open: where the NaN comes from in real libraries. In my repro the seed was a fake editable (a copy of the master, DB row inserted by hand), so the NaN source is whatever the writer does with a photo row whose GPS state is `(1, 0, 0)`/unknown. Unconfirmed that real user libraries hit the same path (2023 reporter had real `_modified` files; the 2026 reporter's `photo.db` was requested by jensgeorg).

### Reproduce

Scripts in [docs/repro-5048/](repro-5048/): `Dockerfile.webp` (adds libwebp-dev so the 33.0 tag builds on the bench image), `mk.sh BUILD` (imports 5 JPEGs with a build that has `--benchmark-import`, then adds editables for 3 of them), `dirty.sh` (sets `metadata_dirty = 1`, which stands in for a metadata edit), `run.sh BUILD SECONDS` (starts Shotwell headless with `commit-metadata` on and prints the write counts). Builds: `SHOTWELL_BENCH_IMAGE=shotwell-bench-5048:latest build-aux/bench/build.sh NAME REF -Dtrace=metadata-writer` (put the meson args BEFORE or AFTER name/source but not after a `--`). All containers use the volumes `shotwell-bench-work`, `shotwell-bench-builds`.

## Original hypothesis (superseded)


Issue: https://gitlab.gnome.org/GNOME/shotwell/-/issues/5048 (open, 29 comments, last activity 2026-09-17)

## Symptom

Shotwell shows "Writing metadata to files..." at startup and never finishes. The UI is very slow and the log grows very large (100 MB+ in 8 hours). The same photos are processed on every run.

Reports:

- 2023-05, Shotwell 0.32.0 (Gentoo): 23,012 entries, 20,819 "Completed writing" lines and 3,776 "Unable to write" lines in one run. File checksums were unchanged even when it reported success. A segfault followed. Unchecking "write metadata" made the app usable again.
- 2023-07, 0.32.1: the loop was traced to one photo with an editable, `DSC05943.JPG` plus `DSC05943_modified.JPG`. jensgeorg fixed the trigger in 2bc6f2cd. A later comment says "still something fishy marking the editable as edited externally between shotwell starts". The reporter confirmed it fixed with the next release.
- 2026-09, 33.0 Flatpak (Pop!_OS): the loop is back. `update PhotoTable set metadata_dirty = 0;` did not stop it. jensgeorg committed 06e0e039 on 2026-09-16 ("Use value comparison for editable timestamp", `Photo.vala`). jensgeorg then asked the reporter for their `photo.db`. No reply is recorded yet.

Workaround (partial): turn off Preferences, "write metadata to files". The `metadata_dirty = 0` SQL helps only temporarily.

## Loop mechanism (as understood from the code)

1. `MetadataWriter.CommitJob` writes metadata, then `on_update_completed` ([MetadataWriter.vala:660-695](../src/MetadataWriter.vala#L660-L695)) calls `finish_update_master_metadata` and `finish_update_editable_metadata`.
2. Those calls are meant to be ignored by the writer's own alteration handler. `ignore_photo_alteration = job.photo` is set before them and cleared in a `finally` block.
3. The whole block runs between `LibraryPhoto.global.transaction_controller.begin()` and `commit()`. `begin()` calls `sources.freeze_notifications()` ([MediaDataRepresentation.vala:329-338](../src/MediaDataRepresentation.vala#L329-L338)). `DataCollection.internal_notify_altered` ([core/DataCollection.vala:~500](../src/core/DataCollection.vala)) queues the alterations while frozen. They are delivered at `commit()`, which is after the `finally` has reset `ignore_photo_alteration` to null. So the ignore guard does nothing, and `on_photos_altered` ([MetadataWriter.vala:357](../src/MetadataWriter.vala#L357)) sees the photo's own re-import alterations.
4. `finish_reimport_editable` ([Photo.vala:~1630](../src/Photo.vala#L1630)) always notifies `metadata:name,image:orientation,metadata:rating,metadata:exposure-time`, even when nothing changed. `name`, `rating` and `exposure-time` are all in `INTERESTED_PHOTO_METADATA_DETAILS` ([MetadataWriter.vala:16](../src/MetadataWriter.vala#L16)). So `photos_are_dirty(..., "alteration", false)` marks the photo dirty again and the writer re-queues it. The 2023 log shows this repeating every ~3 s: "Completed writing" (master and `_modified`), then "[alteration] adding 1 photos to dirty list".
5. The master path does not have the unconditional notify. `prepare_for_reimport_master` ([Photo.vala:~1440-1500](../src/Photo.vala#L1440)) builds its alteration list only from fields that differ. That is why photos with an editable are the ones that loop.

## Open questions and gaps in the theory

- A re-dirty needs `CommitJob.update_metadata()` ([MetadataWriter.vala:~85](../src/MetadataWriter.vala#L85)) to return true on every pass, so that `persist_*_metadata` writes and produces reimport state. If it returned false there would be no reimport and no alteration. The 2023 reporter saw unchanged checksums, which suggests it may be returning false for most files. "Completed writing" is logged whenever `wrote_master`/`wrote_editable` is set, even when nothing was written. What keeps `update_metadata` true for the looping photos? Candidates: exposure-time compare (see 2bc6f2cd), the editable's metadata disagreeing with the photo row, keyword/tag handling. Not checked yet.
- The 2026 reporter's loop survived `metadata_dirty = 0`, so something re-dirties at startup. `MediaMonitor` may mark editables as externally changed ("Updating N editable files timestamps / Reimporting N editables", 2023-07-22 comment). The `editable.timestamp` comparison that 06e0e039 fixes is the likely source. Is 06e0e039 in the 33.0 Flatpak? 33.0 appears to predate it (2026-09-16).
- 3,776 "Unable to write metadata" lines in the 2023 report: which formats are those? (`can_write_metadata()` false means `wrote_master` is never set.)

## Proposed fix (not applied)

1. In `finish_reimport_editable`, build the alteration list from what actually changed (the way the master path does), or skip it entirely when `metadata_only` and nothing differs.
2. In `on_update_completed`, call `transaction_controller.commit()` before clearing `ignore_photo_alteration`, so the thawed alterations are still ignored. Caveat: if an outer caller has already frozen the collection (page-level `freeze_notifications` in `CheckerboardPage`/`MediaPage`), the signal arrives later regardless. Fix 1 is therefore the robust one, and fix 2 is belt and braces.

Do not apply either until a reproduction shows the loop and shows it stopping.

## Reproduction plan

Needs: a JPEG with an editable (edit in the app so it creates `_modified.JPG`), "write metadata to files" on, a restart, and the trace build.

- Build with `-Dtrace=metadata-writer` and run `G_MESSAGES_DEBUG=all SHOTWELL_LOG=1 SHOTWELL_LOG_FILE=:console: shotwell | grep "photos to dirty list"` (jensgeorg's recipe in the issue). Use the `shotwell-0.32` branch for 0.32-era repros; master was broken in 2023.
- No local macOS build. Use the Docker harness on the `joe/import-perf/bench-*` branches (`build-aux/bench/`, see its README; it is not on `master`). It is headless, so the edit and restart have to be scripted through `photo.db` and the startup scan.
- Success looks like: "[alteration] adding 1 photos to dirty list" repeating after "Completed writing metadata". Then apply fix 1 and check the repeats stop.
- Then try a photo with no editable, to see whether the loop needs one.

## Next steps

1. Check whether 06e0e039 is in the 33.0 release (`git tag --contains`) and whether the issue has new replies since 2026-09-17 (the API token notes are in memory: shotwell-gitlab-read-api).
2. Reproduce in Docker (above).
3. Find what keeps `update_metadata()` returning true.
4. Apply fix 1 (and 2), confirm the loop stops, then open an MR against GNOME/shotwell from the `joe/gitlab/...` branch naming used for the other MRs.

## Key code

- [src/MetadataWriter.vala](../src/MetadataWriter.vala): `CommitJob`, `on_update_completed`, `on_photos_altered`, `photos_are_dirty`, `force_rescan`
- [src/Photo.vala](../src/Photo.vala): `finish_reimport_master`, `finish_reimport_editable`, `prepare_for_reimport_*`, `set_master_metadata_dirty`
- [src/MediaDataRepresentation.vala](../src/MediaDataRepresentation.vala): `MediaSourceTransactionController`
- [src/core/DataCollection.vala](../src/core/DataCollection.vala): freeze/thaw of notifications
- Upstream commits: 2bc6f2cd (2023 fix), 06e0e039 (2026-09-16 fix)
