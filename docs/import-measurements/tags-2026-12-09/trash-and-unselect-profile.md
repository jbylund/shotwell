Trash 10,000 photos and unselect all, at 300,000 photos (up-mixed-300000, composite e1881d31 plus the probe hook in
../shotwell-ops). Raw timer lines: trash-and-unselect-profile.txt (in order: before any fix, the Tag.detach_many
breakdown, after the Tag fix, after the progress-dialog fix, unselect before and after, the check of results).

Trash 10k, 58 s, where it went: `Command.trash()` loop 15 s (`source.trash()` 0.6 s, `ProgressDialog.monitor()` 14.2 s: it
spun the event loop on every call, 10,001 times) and the commit 43 s (`thaw_notifications` -> `items_unlinking` -> each
tag's `Tag.detach_many`: `get_hierarchical_children()` once per source, and each source's view removed from each child tag
one at a time; the tags with 100k photos took 8 and 23 s).

| step | trash 10k | undo |
|---|---|---|
| before | 58.7 s | 4.0 s |
| Tag.detach_many: children once, views removed together (branch joe/gitlab/tag-detach-many-batch) | 17.3 s | 3.9 s |
| + ProgressDialog spins the loop only when the display is updated (joe/gitlab/progress-dialog-spin-when-updated) | 4.3 s | 4.4 s |

Left in the 4.3 s: unlink 2.4 s (items_unlinking 1.8 s, removing from the collection 0.6 s), monitor 1.4 s, trash 0.4 s.
Check after the fixes: view 289,999 (expected 289,999), trashcan 10,001, 0 of 2,110 tags with a wrong count; after undo:
view 300,000, trashcan 0, 0 of 2,110 tags wrong.

Unselect all, 300,000 selected, 1,418 ms: act_on_marked 79 ms, remove_many_selected 1,155 ms, notify 139 ms. Clearing the
selection when every selected view goes (joe/gitlab/unselect-all-clears): 315 ms (remove_many_selected 36 ms); 150k: 620 -> 185 ms.
Select all (not changed): 734 ms sync (add_many_selected 405 ms, act_on_marked 98, notify 138) and 530 ms more to idle.
