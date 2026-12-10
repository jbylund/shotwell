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
