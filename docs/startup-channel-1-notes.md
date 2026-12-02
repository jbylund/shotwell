# Channel 1: the folders branch of the sidebar (notes)

Branch `joe/startup/ch1-folders` on top of `joe/startup/base`. Each claim says MEASURED, READ (from the code) or GUESS.

## What the branch builds and what depends on it (READ)

- `Folders.Branch` (`src/folders/FoldersBranch.vala`) is made once, as a field of `LibraryWindow`, before it is grafted onto the sidebar tree. Its constructor calls `on_media_contents_altered(sources.get_all(), null)` for each media collection and connects the signal: one `add_entry` per photo and video, plus one `master_replaced.connect` per object.
- `add_entry` makes one `Folders.SidebarEntry` for each folder from the home directory down to the folder of the photo (it stops at the parent of the home directory; outside the home directory it goes up to `/`), grafts it to its parent entry, and counts the photo for the folder of the photo only. The children of an entry are a `Gee.TreeSet` ordered by collation key, ties by display name.
- `Sidebar.Tree.associate_branch` then walks the branch once and makes one tree row per entry (`associate_children`, `associate_wrapper`: name, tooltip, wrapper, icon, signal connections).
- What depends on it: the sidebar rows (checked by the fingerprint), the count of a folder (icon `have_photos_icon` when the count is not 0, `sidebar_icon_changed` on the 0/1 changes), the page of a folder (`Folders.Page(dir)` from `create_page`), and removal (`remove_entry` prunes empty folders; `master_replaced`). Nothing in `src/` refers to `Folders.Branch` except `LibraryWindow`.

## Profile of the baseline, 1,000,000 photos (MEASURED, one run, perf with DWARF stacks; the unwinder loses frames, so many callee shares are `[unknown]`)

| Item | share of the samples | seconds of 19.9 |
|---|---:|---:|
| `folders_branch_on_media_contents_altered` | 12.9% | 2.6 |
| `sidebar_tree_associate_children` | 2.1% | 0.4 |
| `gtk_tree_store_get_path` (in it) | 1.05% | 0.2 |
| `g_node_insert_before` (in it) | 0.58% | 0.1 |
| `g_canonicalize_filename` (in the first item) | 1.25% | 0.25 |

READ: for every photo `add_entry` called `get_parent()` for each ancestor (a new GFile and a canonicalisation of the path each time), `get_path()` for each, `equal()` against the parent of the home directory, and a lookup in a map keyed by File: about 8 GFiles per photo.

## Changes

1. `6394a0c4` folders: look up the folder of the photo first, in a map keyed by the path string. A photo whose folder has an entry (nearly all) costs one `get_path`, one `g_path_get_dirname` and one lookup; only a folder without an entry walks the ancestors as before. READ: the path of a local File is canonical and two local Files are equal when their paths are, so the entries found are the same.
2. `59427644` Sidebar: set the four columns of a new row in one `store.set` (one row-changed signal and one `get_path` instead of four).
3. `9636315c` test: the test of `Sidebar.Tree` from `joe/sidebar-iters-tests` (test files only).

## Results (MEASURED: `import_start_s`, monitor on, interleaved with the baseline, 3 runs each)

| Change alone on the baseline | 500,000 photos | 1,000,000 photos | fingerprint |
|---|---|---|---|
| 1 (`ch1-a`) | 9.44, 9.31, 9.46 against 7.73, 7.68, 7.98: median 9.44 to 7.73 (-18%) | 19.94, 20.10, 19.23 against 16.19, 16.77, 16.51: 19.94 to 16.51 (-17%) | equal |
| 2 (`ch1-bonly`) | 9.36, 9.51, 9.41 against 9.25, 9.34, 9.46: 9.41 to 9.34 (-0.7%) | 20.33, 19.62, 20.31 against 19.94, 19.61, 19.58: 20.31 to 19.61 (-3%) | equal |
| 1 and 2 (`ch1-b`, the branch) | 9.40, 9.52, 9.22 against 7.82, 7.88, 7.76: 9.40 to 7.82 (-17%) | 20.38, 19.65, 19.78 against 16.48, 16.63, 16.94: 19.78 to 16.63 (-16%) | equal |

Fingerprint equal to the baseline at 100,000 (10,373 rows, `4737d6f999842ae7`, view `ad3f7ea76f9f6d65`; 1.90 s to 1.53 s), 500,000 (23,719 rows, `ac4afcfb6ff15ced`, `7f365e552199abfe`) and 1,000,000 photos (40,395 rows, `0c95fc6e20427108`, `84bbe116eb2b53cd`).

Change 2 is within the noise at 500,000 and 3% at most at 1,000,000 (the spread of the baseline alone is 0.7 s there). It is kept as a plain reduction of signals, not for a measured gain.

Tests: `build.sh --test` passes 5 of 5, including `sidebar-tree` (MEASURED, branch with both changes).

## The profile after the changes (MEASURED, 1,000,000 photos, `ch1-b`)

`folders_branch_on_media_contents_altered` 1.4% of the samples (about 0.23 s of 16.4); `sidebar_tree_associate_children` 1.6% (about 0.26 s: `gtk_tree_store_get_path` 0.6%, `g_node_insert_before` 0.56%, event names 0.25%). The measured gain (3.4 s) is larger than the baseline share of these items (about 3 s); lost frames of the unwinder and fewer allocations are the likely difference (GUESS).

## The floor of the channel

One pass over 1,000,000 paths needs a path string, a dirname and a hash lookup each: about 0.1 to 0.2 s (GUESS, from `gee_hash_map_lookup_node` 0.4% and malloc 0.25% in the profile). The branch is at about 0.23 s for the pass (MEASURED). What is left in the channel is under 0.5 s of 16.4 s (3%), so a further gain of 5% of the channel's original share is not available in the folders code. `master_replaced.connect` per photo belongs to this pass and cannot go without changing `MediaSource` (not this channel).

## Not done

- `store.append` is O(siblings) (`g_node_insert_before`) and `gtk_tree_store_get_path` is O(position): 0.1 s and 0.2 s here (few children per folder); a folder with thousands of children would cost more. A fix would detach the model while the branch is mirrored; not tried.
- `get_sidebar_name` of a folder entry calls `query_info` on the file system for each new row (and in the comparator for ties); not visible in the profile with 36k to 40k folders.

## Rerun

```
build-aux/bench/build.sh --overlay joe/bench-fingerprint NAME REF      # under /tmp/shotwell-bench.lock
OUT=DIR FINGERPRINT=1 docs/import-measurements/run-startup.sh run NAME up-1000000 1
build-aux/bench/build.sh --test NAME .
```

`build-aux/bench` was taken from `origin/joe/bench-fingerprint` into the worktree and is not committed.
