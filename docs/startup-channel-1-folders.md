# Channel 1: the folders branch of the sidebar

Read `startup-channels.md` first (the goal, the baseline, the tools, the rules, the stop conditions).

## What it is

At start-up the folders branch of the sidebar processes every photo of the library: `folders_branch_on_media_contents_altered` takes **15.2%** of the main thread of the baseline at 1,000,000 photos (about 2.9 s of 19.1), and with it `folders_branch_construct` 2.6%, `sidebar_tree_associate_children` 2.1%, `gtk_tree_store_get_path` 3.1% of all samples (leaf), `g_canonicalize_filename` 2.0% (leaf: the path of a photo is canonicalised), `gee_hash_map_lookup_node` 3.8% of which a part is its lookups. The sidebar has 10,373 rows at 100,000 photos (a row for each folder and for each event); the folders are a large share. Read from the profile, not yet from the code: the branch looks at the path of each photo, finds or makes the folder entry for it with a map lookup, and adds the entry to the tree.

## Your files

`src/folders/` (`FoldersBranch.vala` first), the sidebar branch and tree code it uses (`src/sidebar/`; the iterator change of `Tree.vala` is in the baseline, draft PR 66, and a test of the tree is being written on `joe/sidebar-iters-tests`: use it if it is on `origin` when you need it). Not yours: `src/core/`, `src/Photo.vala`, `src/Event.vala`.

## What may be tried (the same rows, built faster)

- Find out first, from the code, **what the branch builds and what depends on it** (the counts of a folder, the selection, drag and drop, "show in folder", the paths a folder gives). Write it down before changing anything; the result must be the same tree.
- One pass over the paths and a map from folder to entry, instead of a lookup, a canonicalisation or a `get_path` for each photo; building the entries of a folder in a batch; not asking the tree model for a path that the code already knows (`gtk_tree_store_get_path` is a cost that grows with the position); sorting the folders once.
- Anything that does the same work in fewer operations. **Not** allowed: building the rows later or only when a folder is opened.

## Done when

1. The profile of the channel on the baseline, in your notes.
2. The start-up at 500,000 and at 1,000,000 photos is shorter than the baseline's by a measured amount, with the **fingerprint equal** (the sidebar rows and their hash are the check for this channel: it is the whole of the folders tree) at 100,000, 500,000 and 1,000,000 photos.
3. The sidebar test of the tree passes if it exists, and the unit tests pass.
4. The notes say what the branch builds and what depends on it, what you changed, what you did not, and what the floor of the channel looks like (the time that a single pass over 1,000,000 paths needs, measured with a small program or by reasoning from the profile).
