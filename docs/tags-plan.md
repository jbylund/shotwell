# Tags: facts and options

For the owner, to choose what to do about tags, and for whoever then carries it out. It keeps what is measured or read from the code apart from the options, and the options apart from the recommendation. Background: `startup-2-notes.md` (the second start-up pass) and the last sections of `startup-time-notes.md` (the skip experiments and what is left). Harness rules: `../.agents.d/startup-measurement.md`, `../.agents.d/populating-libraries.md`, `../.agents.d/profiling.md`. Branch: `joe/startup2/tags`, from `joe/startup2/main`. Every claim says whether it was measured or read from the code; the rest is marked as a guess.

## Facts

### How tags are stored and used (read from the code)

- **A tag is identified by its full path string.** `TagTable` has `id`, `name` (unique), `photo_id_list` and `time_created` (`src/db/TagTable.vala:37-43`). A hierarchical tag's `name` is its path with a leading `/`, such as `/Places/Oregon/Portland`; a flat tag has no `/`. So `/Places/Oregon/Portland` and `/Places/Maine/Portland` are already two tags; both show "Portland" (`Tag.get_user_visible_name` is the last part of the path). `Tag.init` merges a flat `X` with a root `/X`.
- **A tag's photos are a list in a string.** `photo_id_list` holds their source ids (`thumb%016x` for a photo, `video-%016x` for a video, and a legacy plain number for an old photo id, which `unserialize_source_ids` still accepts), each followed by a comma (`src/db/TagTable.vala:204-245`). Every change rewrites the whole list (`set_tagged_photos`: about 11 MB for a tag of 500,000 photos, at 22 characters an id). The database cannot count, join or look up by photo.
- **Parents are stored as memberships too.** Tagging a photo `/Places/Oregon/Portland` also attaches it to `/Places/Oregon` and `/Places` (`AddTagsCommand`, `src/Commands.vala:1514`; `ModifyTagsCommand`, `src/Commands.vala:2179-2186`).
- **The user sees and edits only a photo's terminal tags**: those with no child on the same photo (`Tag.get_terminal_tags`, used by `Tag.make_user_visible_tag_list` for the thumbnails). Editing a photo's tags (`ModifyTagsCommand`, `src/Commands.vala:2164-2192`) removes all its tags and adds the new list with their parents. So the parent memberships are bookkeeping the user cannot see or edit separately. "Oregon" alone on a photo is a terminal tag.
- **Removing a tag from photos removes its whole subtree from them** (read from the code; not tried in the running app). `Tag.detach` and `detach_many` (`src/Tag.vala:991-1038`) go through `get_hierarchical_children()`, which returns every descendant (every tag name with the path as a prefix, `src/Tag.vala:797-824`), and detach the photo from each one that holds it. `TagUntagPhotosCommand` (`src/Commands.vala:2225`) records what was detached and undo attaches it all again. So removing `Oregon` from a photo also removes `Portland` and `Eugene`. The reverse is not true: removing `Portland` leaves `Oregon` on the photo, and `Oregon` is then its terminal (visible) tag. (An earlier version of this plan said the children were left behind; that was wrong.)
- **At start-up, every tag builds a `ViewCollection` with a `ThumbnailView` for each of its photos** (`src/Tag.vala:338-358`), after finding each photo from its source-id string. A tag's page is made only when it is first opened (`create_page`).
- **Every `Thumbnail` of the library page builds its tag text in its constructor** (`src/Thumbnail.vala:73`: `update_tags` → `CheckerboardItem.set_tags` → `Tag.make_user_visible_tag_list`), whether or not tags are shown.
- **The sidebar shows tag names without counts** (`TagsBranch.get_sidebar_name` returns the visible name); a tag's count is asked for only one tag at a time, by the dialog that deletes a tag (`src/Dialogs.vala:10`).
- **Saved searches add no per-photo work at start-up**: their page is made when the entry is first selected (`src/searches/SearchesBranch.vala:102`).
- **Image metadata is written as strings**, not ids (`src/photos/PhotoMetadata.vala:1035-1043`): the visible names to `Xmp.dc.subject` and `Iptc.Application2.Keywords` (two different Portlands are both "Portland" there, today too), and the path with `|` to `Xmp.lr.hierarchicalSubject` (`Places|Oregon|Portland`, which keeps them apart). Import reads the same fields back.
- **Name matching**: the database's `UNIQUE` on `name` compares bytes, but the application looks tags up by collated strings (`string_collated_equals`), so two spellings of one name (a precomposed and a combining accent) can be one tag to the application and two rows to the database.
- **Schema changes are one-way**: an older Shotwell refuses a newer schema (`src/db/Db.vala:75`); upgrades are blocks in `upgrade_database` (the last is for 25).

### The test libraries (measured)

- **`seed-library.py` makes tags** with an optional fifth argument (`SEED_TAGS=light` or `heavy` through `run-startup.sh snapshot`), in today's format; without it the library is the one it always made. The distribution is a guess (there is no real tagged library to read; the owner's has no useful tags): tags of whole events and of single photos, popularity falling as 1 / rank.
  - **light**: 100 flat tags; 43.9% of the photos tagged, 1.42 tags per tagged photo (1: 28%, 2: 13%, 3: 3%); the largest tag 116,000 of 1,000,000 photos, median 2,455.
  - **heavy**: 2,110 hierarchical tags (10, 100 and 2,000 by depth); 95.6% tagged, 7.23 tags per tagged photo with the parents; the largest 375,000 and 330,000 photos, median 330; 6.9 million memberships; the database grows from 468 to 622 MB.
- **Snapshots** made by `s2-base`: `cv2t-tags-light-100000`, `cv2t-tags-heavy-100000` (the fingerprint counts 100 and 2,105 tags). Not made yet: the 1,000,000-photo ones.

### What tags cost at start-up (measured; `s2-base`, 100,000 photos, monitor on, single runs, host quiet)

| Snapshot | Start-up | Against no tags |
|---|---|---:|
| no tags | 0.96, 0.97 s | |
| light | 1.41 s | +45% |
| heavy | 9.12, 8.22, 7.99 s | about 9 times |

Profile of the heavy run (7.99 s; `import-measurements/tags-2026-12-02/`):

| Part | Seconds | What it is |
|---|---:|---|
| The library page | 6.13 | of it `Thumbnail` construction 5.98 s, nearly all `get_terminal_tags` (4.95 s): for every tag of every photo, its parent is found from its path string (`enumerate_path_components` makes a `Gee.ArrayList`; `Tag.for_path`, `fetch_by_name` and `exists` look the parent up by collated string, normalising Unicode and making a collation key each time). About 60 microseconds per photo. |
| `Tag.init` | 1.08 | the tags' views (`Tag` construction 0.86 s, of it `notify_container_contents_added` 0.38 s) |
| the rest | 0.8 | photos, events, window |

At 1,000,000 heavy-tagged photos that is of the order of 60 s (a guess, scaled from 100,000): a run of that snapshot would cross the 60-second line of the hang rule, so its timeout has to be raised and said so.

### L1 measured: the tag text made when a thumbnail is exposed (2026-12-02)

Branch `joe/startup2/tags-text-lazy` (588ee407, on `joe/startup2/tags`), build `s2t-lazy`, against `s2t-base` (the branch before it, with the extended fingerprint). Only the first half of L1 was needed: tags are **shown by default** (`display-photo-tags` is `true`, `data/gsettings/org.yorba.shotwell.gschema.xml:71`), so "only when shown" would not help, but a thumbnail's size depends only on whether it has a line of tags (every line of text without a newline has the height of the first one measured, `CheckerboardItemText`), so a thumbnail whose photo has tags gets a placeholder line and makes its list of tags when it is exposed, as it already did again then. The first thumbnail reads its tags, so the cached line height is measured from real text. Interleaved, 3 rounds, `--max-host 150` (`lazy-text-100000-lines.txt`, `lazy-text-1000000-lines.txt`):

| Snapshot | `s2t-base` | `s2t-lazy` | Change | Peak RSS |
|---|---:|---:|---:|---:|
| 100,000, no tags | 0.92 s | 0.88 s | -4% | 455 to 459 MB |
| 100,000, light | 1.28 s | 1.00 s | -22% | 571 to 517 MB |
| 100,000, heavy | 7.76 s | 2.04 s | **-74%** | 861 to 802 MB |
| 1,000,000, light | 14.23 s (18.23 12.96 14.23) | 10.38 s | -27% | 4,291 to 4,127 MB |
| 1,000,000, heavy | 82.0 s (84.21 79.85, one disturbed run of 86.65) | 21.82 s | **-73%** | 7,084 to 6,709 MB |

**The fingerprint is equal in every run**, including the new `geometry_hash` (the size of every item of the page before any is exposed: the placeholder leaves the layout as it was) and `tag_hash` (6,904,803 memberships in the heavy 1,000,000). The light baseline at 1,000,000 fell from run to run (18.2, 14.2, 13.0 s; the snapshot was new, so perhaps a cold page cache): its -27% is less sure than the spread of the fix's runs (9.9 to 10.5 s).

**On upstream** (master 50284cf0 with and without the same change, `joe/gitlab/thumbnail-tags-on-expose`, fork PR 71, labelled "upstream candidate"; builds with the overlay `joe/bench-fingerprint-tags`, which adds the tag and geometry hashes to the fingerprint; tagged snapshots made by upstream, `up-tags-light-100000` and `up-tags-heavy-100000`; `upstream-lazy-text-100000-lines.txt`): no tags 3.00 to 2.99 s; light 3.50 to 3.12 s (-11%); heavy 10.19 to 4.47 s (**-56%**); fingerprint equal in every run, geometry and tags included. Upstream keeps more of the tags' cost than the composite because it also connects two handlers to `Tag.global` for every thumbnail (fork PR 65) and has none of the start-up changes.

**The tags still cost a lot, and more than linearly**: untagged, 1,000,000 photos start in 8.3 to 9.0 s (`s2-all`); light tags add about 1.8 s and heavy tags about 13 s after this change (at 100,000: 0.1 and 1.1 s). Profile of `s2t-lazy` on the heavy 1,000,000 snapshot (one run, 22.73 s; `profile-lazy-text-heavy-1000000-kids.txt`):

| Part | Seconds | What it is |
|---|---:|---|
| `Tag.init` | 13.36 | |
| of it: `TagSourceCollection.notify_container_contents_added` | 5.03 | the maps from each photo to its tags: a `TreeSet` per photo (adds 1.92 s), a list per photo, hash lookups (1.04 s), for each of the 6.9 million memberships |
| of it: `MediaCollectionRegistry.fetch_media` | 2.68 | each membership's photo found from its source-id string |
| of it: the tags' views | 3.73 | `ViewCollection.add_many` 2.43 s and a `ThumbnailView` per membership 1.30 s |
| of it: `TagTable.get_all_rows` | 0.75 | the strings split into sets of strings |
| the window | 4.71 | the library page 2.10 s, about as without tags |
| photos, events, the rest | 4.7 | as without tags |
| peak RSS | | 6.7 GB against 3.5 GB untagged: the tags' views, maps and strings take about 3 GB |

What each option would take of the 13 s (read from the profile, not measured): L2 (no views until first use) the 3.7 s of views and much of the memory; S2 or S3 (numeric ids) most of the 2.7 s of `fetch_media` and the 0.75 s of splitting; S3 (about a third of the memberships) about two thirds of what is left of the maps (5.0 s) and of everything per membership; L3 (a photo's tags looked up for what is shown, not kept for every photo) the maps altogether.

## Options

They are of two kinds that can be combined: how tags are **stored** (S) and what is **built at start-up** (L). Each option lists what it gains, what it costs, and what it changes that a user could see.

### Storage

| | What | Gains | Costs and risks | Visible change |
|---|---|---|---|---|
| **S0** | Keep today's table | nothing to migrate | every change rewrites the list; no counts, joins or lookups by photo in the database; every load splits all the strings | none |
| **S1** | Join table of memberships, tags still named by path: `TagMembership (tag_id, media_type, media_id)`, primary key that order, `WITHOUT ROWID`, and an index `(media_type, media_id, tag_id)` | counts by `GROUP BY`; a tag's photos and a photo's tags by index; tagging inserts and deletes rows | schema 26 and a one-way migration; parents still found by parsing paths | none |
| **S2** | S1, and tags as a tree: `Tag (id, parent_id, name, time_created)` with a unique index on `(coalesce(parent_id, 0), name)` (SQLite treats every `NULL` as distinct in a unique index) | a parent is an integer; a rename or a move is one row; the path is built once at load by walking up the tree; the 60-microsecond lookup goes away | the same migration, which also splits every path into its parts; the rule for matching names (bytes or collation) has to be chosen for the new unique index | none (paths and metadata strings are built from the tree) |
| **S3** | S2, and only the terminal tags stored: a photo's ancestors are implied | about a third of the rows in the heavy profile (a guess: 2.4 of 7.2 per photo); a child without its parent cannot be stored; the stored set is the displayed set, so `get_terminal_tags` is not needed | a parent's count, page and search become its subtree's (one pass in memory, or a recursive query); the metadata written must stay byte-for-byte what it is today, or every file is rewritten; the migration drops each parent membership that has a descendant on the same photo (exactly the ones the user cannot see) | none, if removal keeps today's rules (see below): removing a parent already removes its subtree today |

**Queries under S3** (read from the design; the search case is measured in the next section): "Oregon" means Oregon and every tag below it. The recursion is over the tag tree (2,110 tags in the heavy profile), not over the photos, so it needs no recursive SQL: the application, which holds every tag in memory, expands Oregon to its subtree and asks `SELECT DISTINCT media_type, media_id FROM TagMembership WHERE tag_id IN (...)` (index ranges; `DISTINCT` because a photo in Portland and Eugene is in Oregon once). A recursive CTE over `Tag.parent_id` does the same in SQL, and a closure table (ancestor, descendant: about tags times depth rows, updated when a tag moves) makes it a plain join if pure SQL is wanted. Against S2: Oregon's photos are a range per tag of the subtree instead of one range; "is this photo in Oregon" (the search filter) is the photo's tags by index and a walk up their parents in memory instead of one lookup; Oregon's count is a `COUNT(DISTINCT ...)` over the subtree instead of a `COUNT(*)`, which only the delete dialog asks for. Tagging a photo writes one row instead of three. A guess: well under 0.1 s for a tag of 300,000 photos either way.

### Search under S3, and what today's filter costs (measured 2026-12-09, 1,000,000 heavy photos)

**What today does** (`src/SearchFilter.vala`): the text is lowercased and split on spaces; every word must match (AND) one of a photo's media keywords, event keywords, tag keywords (a tag's last path part) or face keywords. For each photo the predicate asks `Tag.global.fetch_for_source(source)` for its tags, so the per-photo test is a hash lookup and a walk over the tags' keywords.

**The design under S3:** the application matches each word to tag ids in memory (it holds every tag), one query expands each seed to its subtree and joins to the memberships, and the application builds one set of photos per word. The per-photo test becomes "is this photo in the set of word k". Typing a longer word asks again for that word only; earlier words can stay cached.

```sql
WITH RECURSIVE sub(w, id) AS (SELECT w, id FROM seed UNION
  SELECT sub.w, Tag.id FROM Tag JOIN sub ON Tag.parent_id = sub.id)
SELECT sub.w, m.media_type, m.media_id FROM sub CROSS JOIN TagMembership m ON m.tag_id = sub.id
```

`seed(w, id)` holds the tag ids each word matched. `Tag(id, parent_id, name, kw)` has an index on `parent_id`; `TagMembership(tag_id, media_type, media_id)` is `WITHOUT ROWID` with the primary key in that order, plus an index `(media_type, media_id, tag_id)` for "a photo's tags". Two details are needed for the speed, and a test must keep them: **`CROSS JOIN`** (it forces the join order; left to itself the planner scans the whole membership index, 85 to 750 ms whatever the word) and **no `DISTINCT`** (the application's set removes the duplicates, and `DISTINCT` cost 31 to 930 ms). The test is `EXPLAIN QUERY PLAN` showing `SEARCH m USING PRIMARY KEY (tag_id=?)`.

**The offline experiment.** The heavy 1,000,000-photo snapshot's `TagTable` was converted to `Tag` (2,110 rows) and a terminal-only `TagMembership`; 34.4% of today's memberships remain (the guess above was a third). Each search was timed in a native program (best of 7, the query plus reading every row into one hash set per word), on an aarch64 Docker VM with the other containers paused:

| Search | Seeds | Rows returned | Photos in the sets | SQL only | SQL plus sets |
|---|---|---|---|---|---|
| `s` | 2,110 | 2,375,965 | 955,530 | 103 ms | 214 ms |
| `05-03` | 31 | 273,431 | 271,164 | 12 ms | 24 ms |
| `05-03-05` | 1 | 264,825 | 264,825 | 11 ms | 23 ms |
| `00-00-04` | 1 | 144 | 144 | 0 ms | 0.2 ms |
| `zzz` | 0 | 0 | 0 | 0 ms | 0 ms |
| `seed 05-03` | 2,141 | 2,649,396 | 1,226,694 | 116 ms | 257 ms |

The worst cases are the two where a word matches every tag (`s`, and `seed`, which is in every synthetic tag name): the rows are the tree's ancestors counted again, 2.4 million for a million photos. A single tag, even one of 270,000 photos, costs about 25 ms. A real library probably has far fewer tags a short word matches (a guess: the names here are synthetic).

**Today's filter in the application**, for comparison: the build of `s2-base` (the code the snapshot was made with; its predicate is the one of mainline, which refuses this snapshot's schema 25) with the hook of branch `joe/tags-search-bench`, which types each text into the search box and times the call that sets it, then the time until the main loop is idle. One run on the same snapshot, containers paused (the load average was 10 when it started, so not quiet):

| Text typed | Filter call | Photos shown after |
|---|---|---|
| `zzz` | 3.3 s | 0 |
| `s` | 1.0 s | 1,000,000 |
| `05` | 264 s | 569,888 |
| `05-03` | 214 s | 271,164 |
| `05-03-05` | 207 s | 264,825 |
| `00-00-04` | 2.8 s | 144 |
| `seed 05-03` | 206 s | 271,164 |
| (cleared between searches) | 0.6 to 2.4 s | 1,000,000 |

An earlier smoke run on a busy host gave 3.4 s (`zzz`), 2.6 s (`s`) and 210 s (`seed 05-03`).

**What this says.**

- **The S3 query is not the expensive part.** At most 0.26 s for the two worst words, 25 ms for one tag. The lookup of today's predicate is not the expensive part either: `zzz` makes it for all 1,000,000 photos and takes 3.3 s with everything removed.
- **Both agree on which photos match**: 271,164, 264,825 and 144 photos, in the application and in the query. (For `s`, the application shows every photo because the file names match; the tag sets alone hold 955,530.)
- **A search that leaves part of the library took 200 to 260 s today, and the cause is found**: hiding the photos that do not match removes them from the view's list one at a time, and each removal searches the list from the start. About 97% of the main thread's time (profile of `05-03`, 103,000 samples) is `tiered_list_real_index_of` and its equality function (`g_direct_equal`, the PLT stub and three unresolved addresses next to each other that I take to be the same loop). `DataSet.remove_many` calls `list.remove_all(objects)`, `SortedList` passes it on to `TieredList`, which does not override it, so the default removes each item with `remove(item)`, which is `index_of` (a linear scan) and a shift. The scan has to pass every kept photo that comes before the one removed, so the cost is the sum of the distances of the removed items from the start: for items in the list's order and spread through it, as a filter hides them, removed × kept ÷ 2 comparisons (counted: 39.4 million for 14,600 of 20,000 items, which is that; in the reverse order it is removed × size ÷ 2). That fits all six slow runs at 2.1 to 2.2 ns per comparison, texts that differ five-fold in cost (`05`: 264 s, `05-03`: 214 s, `05-03-05`: 207 s, `seed 05-03`: 206 s, and the file-name text `seed_03`: 95 s, which has no tag in it). Removing everything (`zzz`) or nearly everything (`00-00-04`, 144 kept) is cheap for the same reason: the scan ends at the first item. So it is not a tag problem, and S3 neither adds to it nor removes it. It is not caused by the fork's `TieredList` either: mainline's `Gee.ArrayList.remove_all` has the same shape (a micro-benchmark with libgee 0.20.8, 73% of the items removed: 3.2 s at 100,000, 17.8 s at 200,000, 68.9 s at 400,000, about 430 s extrapolated to 1,000,000). The fix is one pass, and it is made and measured: `TieredList.remove_all` finds every position in one pass with a hash of the entries and calls the existing `remove_indexes()` once (fork PR #81, branch `joe/tiered-list/remove-all`, stacked on #62 and in the fork composite; the notes are in `docs/remove-all-notes.md` on branch `joe/remove-all-one-pass`). The list alone, 146,000 of 200,000 items removed: 8.1 s before, 15 to 18 ms after (3 runs each, interleaved), 82 to 89 ms for 730,000 of 1,000,000. In the application at 1,000,000 photos, the same texts that took 206 to 264 s take 2.1 to 2.8 s, with the same photos shown (`search-removeall-fix.txt`); what is left is the predicate over every photo (`zzz`: 3.1 s). Showing items again (`show_items`, `add_all`) was fast in these runs (clearing the text takes 0.6 to 2.4 s).
- **Not measured**: the search inside the application with S3 (it needs the schema, so it is the end-to-end check after the implementation); more than one run per text; a real library's tag names.

Files: `docs/import-measurements/tags-search-*` (the conversion, the timing, the variants, the native timing, the application runner with its `PERF=1` mode, and the libgee micro-benchmark) and `tags-2026-12-09/` (the raw outputs, the two perf reports `perf-tagtext.txt` and `perf-filename.txt`). The hook is branch `joe/tags-search-bench` (based on mainline, not for upstream); because mainline cannot read the fork's snapshots, the application numbers come from `s2-base` plus the same hook.

S1, S2 and S3 are one schema version each if done separately; S2 and S3 can share one version (one migration for users) with the code in two commits: the new storage behaving as today, then the parents dropped.

### What start-up builds

| | What | Gains (from the 100,000 heavy profile) | Costs and risks | Visible change |
|---|---|---|---|---|
| **L0** | As today | | 8 to 9 s at 100,000 heavy photos | |
| **L1** | Two small fixes: a `Tag` keeps its parent and its user-visible form once loaded; a thumbnail makes its tag text only when the tags are shown | most of the 5.98 s of `Thumbnail` construction (a guess until measured) | small, local to `src/Tag.vala`, `src/Thumbnail.vala`, `src/CheckerboardItem.vala`; works with S0 | none |
| **L2** | A tag is loaded when first used: at start-up only its name (the sidebar shows no counts); its view built when its page is opened or something asks for its photos | the 1.08 s of `Tag.init`, more with more tags | every caller of a tag's photos has to be found and made to build it or read the table; the first opening of a large tag costs (to be measured; target well under a second) | the first opening of a tag's page is slower |
| **L3** | A photo's tags from the index, only for what is shown (with the virtual library page: the rows on screen); the search bar's tag filter the same | the rest of the per-photo tag work | needs S1 or later; fits the virtual page, which is separate work | none |


### Where the 0.7 s of a search that hides everything goes (upstream + one-pass remove_all, 300,000 photos)

Timers in the app (`docs/import-measurements/tags-2026-12-09/search-where-the-time-goes.txt`), typical of three runs of `zzz` (total 735-765 ms):

| Step | ms | What it is |
|---|---|---|
| Text predicate over every photo | ~170 | keywords, event, tag and face lookups; measured alone over the photos, step by step: tags fetch +70, tags loop +60, the rest ~35 each |
| Rest of the per-view loop | ~160 | the other filters' checks, `is_visible`, adding to the hide list (the loop is 330-370 ms in all) |
| Mark each view not visible | ~55 | |
| Copy of the full set (`get_dataset_copy`) | ~70 | made on the first hide, 300,000 items |
| `remove_many` (the one-pass fix) | ~100 | |
| Notifications (`notify_items_hidden`, `notify_items_visibility_changed`) | ~170 | handlers in the page |

The notifications are one handler: `ViewTracker.on_items_hidden` (the media counts behind the search bar: a cast, two format lookups and a flag check per hidden view) takes ~135 ms; `CheckerboardPage.on_items_hidden` takes 9 ms and the visibility-changed signal 0.1 ms.

Taking the tracker handler apart (300,000 hidden views): the loop with no view touched costs 13 ms; reading each view's source adds 40 ms; the photo's format lookup and the flag check add about 25 ms each. Looking the format up once instead of twice changes nothing (151-160 ms before, 151-163 ms after). The time is touching 300,000 objects that are not in the cache, so a faster per-view body cannot cut it much; fewer passes over the views can.

A prototype that does the whole refilter in one pass (decide, mark the view, collect the shown list in order, count the shown for the media counts, swap the visible list; `fused-refilter-prototype.patch`, not complete: the page's anchor/cursor/hover reset and the changed-views argument of the signals are not done) measured on the same library, median of 2 runs each:

| Search | Before (ms) | One pass (ms) |
|---|---|---|
| `zzz` (hides all) | 717-777 | 389-429 |
| `05-03` (shows 8,787) | 715 | 421 |
| clear the search | 503 | 231-239 |
| `s` (hides nothing) | 255 | 301 |

The search that hides nothing gets slower (+45 ms) because the pass now also builds the shown list and counts every photo.

So the text predicate is under a quarter of the time; the removal is about 13%; the notifications are as large as the predicate. Clearing the search (`""`) takes about 520 ms: a 160 ms loop and 365 ms to show the items again.

### What the tag list costs when photos are trashed and restored (measured 2026-12-09, heavy tags, 300,000 photos, 10,000 trashed and then undone)

Probe timers in the headless bench (`bench/ops`, one run each, host quiet); the profile of the whole operation is in `trash-and-unselect-profile.md`.

- **Undo of the trash takes 3.5 to 4.0 s, and 2.27 s of it is rewriting the tags' id lists.** Restoring the photos attaches them to each tag (`Tag.attach_many`), and every call that adds views to a tag's `media_views` runs `on_media_views_contents_altered`, which calls `TagTable.set_tagged_sources` with the tag's whole id list. 10,000 photos made 5,391 calls (1,837 tags, and each tag's attach also walks up its parents, so a parent is written once per child) and wrote 44.9 million ids, about 8,300 per call. No single call is slow (none over 20 ms): the cost is the number of calls times the size of the list. The other parts of `add_many` are small (the sorted insert 7 ms, `items_added` 11 ms, the filter 3 ms), and the other tag notifications are 79 ms and 39 ms.
- **The trash itself takes 4.4 s, and the list is a smaller part of it**: the same 10,000 photos write 2.0 million ids in 134 ms (the batched `detach_many`, fork PR #87, removes the parents once), the tag notifications take about 350 ms, and about 650 ms of the tags' 1.1 s is not attributed. The events' share is 0.5 s to unlink and 0.4 s to relink and does not touch the tag table.
- **What this means for the options**: S1 (a row per tag and photo) replaces the list, so the 2.27 s goes away with it, and a coalescing patch (write each tag's list once per commit) would only help until then, so it is not built. Under S3 restoring 10,000 photos is an insert of their terminal rows, not a rewrite of every list that holds them. What S3 does not remove: the events' 0.5 s and 0.4 s, the tag notifications, and the progress monitor of the trash command.

## Decided (the owner, 2026-12-02)

- **The end state is S3**: tags as a tree, only the terminal tags stored, a photo's ancestors implied. (When this was decided it was thought that S3 changes what removing a parent tag from photos does. It does not: removing a parent already removes its subtree today, see the facts. Corrected 2026-12-08.)
- **Under S3 the stored set is the terminal set, kept so by the writers; readers tolerate a stray row** (the owner, 2026-12-08). A photo never has a tag and one of its descendants stored together. The database does not enforce it (a trigger would need the tag tree in SQL, and would fire on every bulk insert). Instead: (1) every write of a photo's tags (add, remove, modify, undo, redo, and reading metadata on import or reimport) leaves that photo's set terminal, in the same transaction: adding a tag deletes the rows of its ancestors for that photo (`tag_id IN (ancestors)`, which come from the in-memory tree), and removing a tag stores its parent unless the photo has another descendant of it; (2) queries use `DISTINCT` and subtree expansion, and display computes the terminal set from the tree, so a stray row cannot show a photo twice, change a count or show a parent next to its child; (3) the fingerprint tooling has an integrity query, a count of photos holding a tag and one of its descendants, which must be zero after every test; (4) the migration normalises once. No scheduled sweep: the only sources of a stray row are a bug in a write path and the migration, and a sweep would only hide the bug (one pass over every row, about 4.8 million at 1,000,000 heavy photos). If a leak is found and cannot be fixed at its source, repair in the background after the window is up, in batches, on its own connection (which depends on the journal mode, not looked at).
- **Removing a tag from photos keeps today's behaviour** (the owner, 2026-12-08). Removing a tag removes its whole subtree and leaves its parent, which becomes the photo's visible tag. Under S3 that means removing a child stores its parent unless the photo has another descendant of it (a photo also in `Eugene` keeps `Oregon` through `Eugene`), and undo puts back exactly what was removed. S3 is a performance change and must not change behaviour, so the fingerprint (each photo's visible tags) must be equal across a remove and its undo for a child, a parent and a sibling case, and the behaviour should be looked at in the running app before it is implemented. Whether removing the last child should instead remove the whole chain is a separate, later, behaviour-only decision: the stored data is the same under either rule, so it needs no migration, only a change to the remove command and its undo.
- **No tag counts at start-up.** The sidebar shows none today; if counts are wanted later, the sidebar shows the tags first and fills the counts in after the window is up, from a query (one pass over the memberships in photo order, or one `COUNT(DISTINCT ...)` per tag), rather than storing them. A query on another thread needs its own SQLite connection, and whether it can read while the main thread writes depends on the journal mode (not looked at).

## Recommendation (a proposal for the order, not a decision)

1. **L1 first.** It is small, changes nothing visible, works on today's storage, and the profile says it takes most of the heavy cost. Measure it at 100,000 and 1,000,000 heavy and light.
2. **Then the 1,000,000-photo tagged snapshots and the tag fingerprint** (each tag's name and count and a hash of its memberships; for S3, each photo's visible tags), so every later step can be checked.
3. **Then S2 with S3 in one schema version** (one migration for users), the code in two commits: the tree and the join table behaving as today, then the parents dropped from the memberships.
4. **Then L2 and L3**, L3 together with the virtual library page.

## Open questions

- **The `remove_all` of the view's list was quadratic; fixed in fork PR #81** (see the search section for the numbers), whatever S3 does. Independent of tags and of the schema. Left: whether to send it upstream (mainline's `Gee.ArrayList` has the same shape, so it would be a different change in `SortedList`, which is not written or measured). (It is in the fork's PR stack as #81 on #62, and in the composite.)
- Removing a parent from photos needs nothing new under S3: its subtree is removed today, and under S3 that is one range delete over the subtree's tag ids.
- Whether L2's slower first opening of a tag is acceptable, and how slow is too slow.
- Name matching in the new unique index: bytes, as the database does now, or the application's collation.
- **The dates of the seed**: every photo's date is drawn over 20 years, so the 30 photos of an event span years, not a day, and events bunch in a few start months (3,000 to 4,000 a month: the events branch's `TreeSet` costs 0.46 s because of it). A date per event would be closer to a real library but changes every baseline.
- The tag distribution is a guess; if a real tagged library becomes available, read its statistics (counts only) and adjust the profiles.
- Upstream: any of S1 to S3 needs the schema change upstream too; propose it only with numbers.
