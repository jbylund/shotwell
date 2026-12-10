# Trash and undo trash at a million photos (fork issue #95)

Probe: `TAGTEST=2 TAGSTRIDE=100 TAGN=10000 MONITOR=0`, snapshot `t26-tags-heavy-1000000` (10,000 photos, every 100th, so the events they leave are spread), interleaved runs of two builds, `perf` fp for the profiles. Times are for the whole command, progress dialog included.

| Step (branch) | Trash | Undo trash |
|---|---|---|
| S3 rows, events skip not in (`joe/tags/rows`) | 8.5-9.6 s | 3.6-3.9 s |
| `joe/tags/detach-parent-rows` (children give no parent rows in `detach_many`) | -3 to -5% | -3 to -5% |
| `joe/trash/sidebar-search` (events skip + sidebar search of the tree + events sort by placed time) | 6.5-7.4 s | 2.6 s |
| `joe/trash/master-replaced` (collection told by the source; Folders listens to the collection) | 5.3 s | 2.6-2.8 s (same) |
| same branch, `CheckerboardLayout` ignores a flags-only alteration | 3.5-3.9 s | 2.6 s |
| same branch, the progress dialog updates every half percent (was every 2-10 photos) | 3.5 s (within the noise of the row above; the paired runs were 3.9-4.1 against 3.5) | 2.2 s |

What each one was:

- **Sidebar.** `Branch.Node.reorder_child` scanned all siblings for the neighbours and `remove_child` rebuilt the whole sibling set (a TreeSet cannot find an entry whose sort key changed). The events entries now sort by `placed_start_time`, which changes only when the entry is moved, so a search of the tree finds the entry. `Branch.reparent` takes a `change` that runs between taking the entry out and putting it back. Entries of other branches, whose keys change under the tree, keep the rebuild when the search does not find them.
- **master_replaced.** Each photo was connected to the collection (and to the Folders branch) by a signal; every disconnect scanned the closure list of the collection, one entry per photo. 18% of the trash samples (`object_remove_closure_cb`).
- **Layout.** A trash adds the trash flag photo by photo, and each alteration asked the layout for a reflow, which the progress dialog's event loop ran between photos: 1,001 reflows at 1,000,001 items, a quarter of the samples. The sizes have `geometries_altered`, the places `ordering_changed` and `items_visibility_changed`.
- **Tried, no gain, dropped:** skipping the parent's row in `give_parent_rows` while unlinking (3.54 s against 3.53-3.69 s).

Checks for each: 30 unit tests, the 104 scripted checks (`TAGTEST=1`), on the 100,000 heavy snapshot.

## What is left (profile of the 3.5 s trash, fp)

- `Tag.detach_many`: 36% (1.3 s). Removing the views 19%, the handler 17% (14% is SQLite: `getAndInitPage` page reads of the memberships tree, one DELETE per row).
- Events `break_link_many`: 16% (`media_source_set_many_to_event`, one UPDATE and one notification per photo).
- `photo_add_flags`: 12%, per photo: an UPDATE, an `Alteration` object, a notification.
- Progress dialog's event loop: 19%.
- Undo trash: `Tag.attach_many` 27% (`store_memberships` SQL 18%), events `establish_link_many` 18%, `metadata_writer_on_tag_contents_altered` marking each photo dirty.
- Every one of these is a per-row statement inside one transaction; the next step is batching them (one multi-row statement per tag, one UPDATE for the flags and the event ids), not removing work.
- The monitor's work after the first sweep (58 s trash with the monitor on) is not profiled.

## The four items of the profile (spread trash of 10,000 at 1M heavy, monitor off, interleaved pairs)

| Item | Result | Kept |
|---|---|---|
| Tag rows: one `DELETE` for each photo (by the index of the media) instead of one for each (tag, photo); `joe/trash/tag-rows-per-photo` | trash 3.25-3.32 s to 2.99-3.04 s (-8%, both pairs); undo the same | yes |
| Event step: `Event.detach_many` for each old event instead of `Event.detach` for each photo | trash 3.28-3.49 s against 3.37-3.44 s, undo the same | no (noise, and it changes the signals an event sends) |
| Tag views: remove the views of a tag in one pass | not done: `sorted_list_real_remove` is 8% of the trash over all the collections (`find_sorted` 4.8%) and each removal is already a binary search and a `TieredList` remove; at most 0.1 s | no |
| Alteration singleton: `get_alteration_singleton` builds a `Gee.HashMap` for each altered item that is not frozen (3.8% of the trash, 0.1 s); a singleton map class needs the whole `Gee.AbstractMap` surface | not done | no |

Profile after the tag-rows change (2.86 s): `tag_detach_many` 36% (of which the handler 12%, SQL `DELETE`s of the child tags 5%), events `break_link_many` 22%, `photo_add_flags` 15% (`notify_flags_altered` 12%), SQLite 14% in all, progress dialog 6%.

## The SQL floor of a trash (10,000 photos, every 100th, copy of `t26-tags-heavy-1000000`, python sqlite3, warm cache, rolled back, 3 repeats; `docs/import-measurements/trash-sql-floor.py`)

| Write | Prepared, one row at a time | One batched statement |
|---|---|---|
| `flags` (set the trash bit) | 111-173 ms | 129-150 ms (20 `IN` chunks 112-163 ms) |
| `event_id` | 140-150 ms | 144-146 ms |
| `TagMembership` rows | 203-263 ms (a `DELETE` for each photo) | 267-304 ms (one `DELETE`, `json_each`) |
| three `UPDATE`s of one photo row (flags, event_id, backlinks) | 249-279 ms | |
| one combined `UPDATE` (the three columns) | 148-155 ms | |

- A statement over 10,000 rows spread over a 1M-row table costs about 0.12 s however it is batched: the cost is the pages it touches, not preparing and stepping. (The first run without a warm cache was 450-490 ms for the same flags statement.) The spread selection is the worst case for pages; a contiguous selection is not measured.
- What the app writes for a trashed photo: `replace_flags` (flags), `set_event_id` (event_id), `commit_backlinks` at the end of the unlink (backlinks), all three `UPDATE PhotoTable ... WHERE id=?`, from three code paths (`Photo`, `Event`/`MediaSource`, `DataSource`); undo writes the backlinks again (cleared). Plus the tag rows. Videos: `VideoTable`.
- The floor of the three writes of the photo row and the tag rows is about 0.4-0.5 s; the app's SQLite share of the 2.86 s trash is 14% (0.4 s). So SQL is already near its floor; the other 2.3-2.4 s is the in-memory model (signals and observers for each photo, `g_object_new` 15%, unlinking from the tag, event, folder and view collections).
- A combined `UPDATE` of the three columns would save about 0.11 s (4%) of the trash; not done: it needs one place that knows the three values, and today they are committed by three code paths.
- Not done, decided against for now by the owner: trash as a flag only (trashed photos stay linked to tags and events and are hidden by the views' filters). Schema ideas discussed: one `Media` table with a lifecycle (`live`/`trashed`/`gone`) column and offline, hidden, flagged and favorite as separate flags, tombstones as `gone` rows, photo and video as common table plus extension tables; the content hash is not a key (metadata written into the file changes it, `master_replaced` changes it, Duplicate copies it). See #92 (SQL-resolved search) for what a lifecycle filter would give.
- Next, per the owner: the signals and observers.

## Event batching, retested on a contiguous selection (`joe/trash/event-detach-many`)

The spread selection (every 100th photo) gave no gain for `Event.detach_many` because each event loses one photo. A contiguous trash (`TAGSTRIDE=1`, the first 10,000 photos) empties whole events, so batching by event matters: `set_many_to_event` groups the media by the event they leave and calls `Event.detach_many` once for each. Trash 1.92 / 2.32 / 1.81 s without, 1.63 / 1.71 / 1.62 s with (three interleaved rounds; the 2.3 s runs are host noise on the base). It changes what the event's observers see: one `items_removed` for the photos leaving an event, where there was one for each photo; `set_many_to_event` is also what moving photos to another event calls.
## Notifications per photo, and freezing the views (SIGCOUNT, `joe/trash/count-signals`)

The probe prints, after each operation, what was notified (`BenchSignalCounts.vala`, `-Dbenchmark=true`). Trash of 10,000 photos at 1M heavy, before the freeze:

| Per photo | |
|---|---|
| `notify_altered` on the photo: flags, event; on its event: `metadata:time, contents:removed` | 3 |
| `unlinked` signal (nothing is connected to it) | 1 |
| `UPDATE PhotoTable`: flags, event_id, backlinks | 3 |
| live `items_altered` signals on view collections | 22.9: tag views 19.9 (about 10 tag views per photo, two alterations reach each), `Page Library` 2, the event's view 1 |

Undo trash: the same three alterations, 3 live view signals per photo (`Page Library`, the event, `No Event`), and 14 calls per photo to views that are not in a collection yet (the new tag views of `attach_many`).

`joe/trash/freeze-views`: the command freezes the views of the tags and events that hold the sources (`Tag.freeze_media_views`, `Event.freeze_view`) and thaws them after the commit; a frozen collection drops the held alteration of an object that leaves it, and does not send an empty map. The signals fall from 228,712 to 20,000, but the frozen path itself merges alterations (`Alteration.compress` builds a `HashMultiMap` each time: 5.5% of the trash, with 9.7% for freeing them), so the freeze alone gained about 0.1 s. `DataCollection.compress_cached` reuses the last merge of two equal alterations: trash 3.08-3.17 s to 2.69-2.71 s (two interleaved rounds, freeze + cache).

With `joe/trash/tag-rows-per-photo`, the freeze and the cache together (the probe branch): **trash 3.08-3.34 s to 2.43 s, undo trash unchanged at about 2.1 s**. The 104 scripted checks and the 30 unit tests pass.

Not frozen: `Page Library` (2 alterations per photo) and the library view itself.
