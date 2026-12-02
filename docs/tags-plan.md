# Plan: tags in the test libraries, the tag table, and tags loaded when first used

For the engineer (or agent) who carries this out, and for the owner, who decided it on 2026-12-02. Background: `startup-2-notes.md` (the second start-up pass) and the last sections of `startup-time-notes.md` (the skip experiments and what is left). Harness rules: `../.agents.d/startup-measurement.md`, `../.agents.d/populating-libraries.md`, `../.agents.d/profiling.md`. Branch: `joe/startup2/tags`, from `joe/startup2/main`.

## Why

- **Tags are not in any start-up number yet.** The snapshots have no tags (`"tags": 0` in every fingerprint). Read from the code, each `Tag` builds at start-up a `ViewCollection` with a `ThumbnailView` for every photo it holds (`src/Tag.vala:338-358`), after looking up each photo by its source-id string, and every `Thumbnail` of the library page builds its sorted tag list (`src/Thumbnail.vala:73`). A library where most photos carry a few tags would build millions of views at start-up, perhaps more than the events (about 1 s for 1,000,000 views).
- **The tag table is a list in a string.** `TagTable.photo_id_list` holds the source ids of a tag's photos, comma-separated (`src/db/TagTable.vala:37-43, 204-225`). Every change rewrites the whole list (`set_tagged_photos`: about 11 MB for a tag of 500,000 photos), the database cannot count, join or look up by photo, and every load splits all the strings.
- **Hierarchical tags multiply memberships**: applying `/A/B/C` also attaches `/A/B` and `/A` (`AddTagsCommand`, `src/Commands.vala:1514`).

## Decisions (the owner's, 2026-12-02)

1. Tags are loaded **when first used** (a tag's page opened, or something asks for its photos); start-up reads only their names and counts.
2. The memberships move to a **join table** with an index each way:
   ```sql
   CREATE TABLE TagMembership (tag_id INTEGER, media_type INTEGER, media_id INTEGER,
       PRIMARY KEY (tag_id, media_type, media_id)) WITHOUT ROWID;
   CREATE INDEX TagMembershipByMedia ON TagMembership (media_type, media_id, tag_id);
   ```
3. The schema change is **one-way** (an older Shotwell refuses a newer schema, `src/db/Db.vala:75`): fine for the fork, as with XXH3; whether it goes upstream is a later question.
4. **The test library comes first**: it gives the baseline, the input of the migration at full size, and the tag part of the fingerprint.

## The sequence

Each step is one or more commits, each building and passing the unit tests, and each measured as the harness rules say (3 interleaved runs at least, the baseline in every comparison, `startup-table.py --max-host 150`, disturbed runs reported). **Done** says how each step is checked.

### A. The test library

1. **Tags in `seed-library.py`, in today's format** (`photo_id_list`: `thumb%016x` ids, each followed by a comma). Off by default, so the existing snapshots are reproduced as they are; `SEED_TAGS=light` or `heavy` through `startup.sh snapshot` and `run-startup.sh`. The distribution is a guess (there is no real library to measure; the owner's has no useful tags):
   - **light**: 100 flat tags; about 40% of the photos tagged, 1 to 3 tags each.
   - **heavy**: about 2,000 hierarchical tags of depth 3 (with their parents, as `AddTagsCommand` makes them); about 95% of the photos tagged, about 7 memberships each including parents.
   - In both: tag popularity heavy-tailed (Zipf), tags given to whole events (place and event tags) as well as to single photos (people), no name that is both `X` and `/X` (`Tag.init` merges such pairs).
   - The script prints what it made: tags, memberships, share of photos tagged, tags per photo, the largest tags, depths.
   **Done:** the printed statistics match the profile; a snapshot of 100,000 photos starts and its tag count is in the fingerprint.
2. **Snapshots** made by the baseline build (`s2-base`): `cv2t-tags-light-1000000`, `cv2t-tags-heavy-1000000`, and the same at 100,000 for quick checks. **Done:** `run-startup.sh list` shows them; one start-up of each completes.
3. **The fingerprint covers tags**: for each tag its name and photo count, and a hash of its memberships that does not depend on order, added to `startup_fingerprint` (benchmark code only). **Done:** two runs of each tagged snapshot print the same tag hash.
4. **The baseline with tags**: start-up of `s2-base` and `s2-all` on both tagged snapshots against the untagged one; a profile of `s2-all` on the heavy one; a skip experiment that leaves out the tags' views (the size of the prize of D). **Done:** a table in the notes, with seconds and peak RSS.

### B. The join table (storage only; nothing above `TagTable` changes)

5. **Schema 26**: create the table and its index; `upgrade_database` (`src/db/Db.vala`, after the block for 25) converts every `photo_id_list` into rows in one transaction (`thumb%016x` a photo, `video-%016x` a video, and the legacy form, a plain number, a photo id, which `unserialize_source_ids` still accepts; empty and repeated entries skipped, unknown ids kept as rows so that nothing is lost), then empties the column. **Done:** a unit test of the conversion (trailing comma, duplicates, unknown ids, videos, legacy numbers); the upgrade of the tagged snapshots made by `s2-base`, with its time.
6. **`TagTable` reads and writes the join table behind the same API** (`get_all_rows`, `add`, `remove`, `rename`, `create_from_row`, `set_tagged_sources`, all used only by `src/Tag.vala`): `get_all_rows` builds the same in-memory sets; `set_tagged_sources` inserts and deletes the difference instead of rewriting the list. **Done:** fingerprint equal (tags included) on the tagged snapshots upgraded by the new build and on snapshots made by it; start-up and the time to tag 1,000 photos with a large tag measured against the baseline.

### C. Snapshots of the new schema

7. **Tagged snapshots made by the build of B** (so that start-up is not measured with the one-time upgrade in it, as with `up-*` against `cv2t-*`). **Done:** listed, fingerprint equal to the old-format snapshots after their upgrade.

### D. Tags loaded when first used (changes what start-up builds: decided above)

8. **At start-up a tag has its name and its count** (one `GROUP BY` over the join table) and no view; it builds its `ViewCollection` the first time its photos are asked for (its page, a command, the metadata writer, the search). Every caller of a tag's photos is listed from the code first, and each one either triggers the build or reads the join table. **Done:** start-up measured on the tagged snapshots against C; opening a tag of 100,000 photos measured (target: well under a second); fingerprint: the tag counts and memberships equal, the views' part of it computed after forcing the build.
9. **A photo's tags from the index, for what is shown**: the thumbnails' tag text and the search bar's tag filter look the tags of a photo up through `TagMembershipByMedia` (or a map built in one pass), not through every tag's view. With the virtual library page this becomes "only for the rows on screen". **Done:** start-up and the search by tag measured; fingerprint equal.

## Findings so far

- **A.1 done (2026-12-02).** The generator makes the two profiles as planned (measured on a copy of the 1,000,000-photo database): light 100 tags, 43.9% of the photos tagged, 1.42 tags per tagged photo, the largest tag 116,000 photos, 1.1 s to generate; heavy 2,110 tags (10, 100 and 2,000 by depth), 95.6% tagged, 7.23 tags per tagged photo with the parents, the largest tags 375,000 and 330,000 photos, median 330, 6.9 million memberships, the database 468 to 622 MB, 2.6 s to generate. Snapshots `cv2t-tags-light-100000` and `cv2t-tags-heavy-100000` made by `s2-base`; the fingerprint counts their tags (100 and 2,105).
- **Tags cost far more than expected** (`s2-base`, 100,000 photos, monitor on, single runs, host quiet): no tags 0.96 and 0.97 s; light 1.41 s (+45%); **heavy 9.12, 8.22 and 7.99 s, about 9 times**. Profile of the heavy run (7.99 s): `Tag.init` 1.08 s (the tags' views, `notify_container_contents_added` 0.38 s), and **the library page 6.13 s**, of which `Thumbnail` construction 5.98 s: `update_tags` → `CheckerboardItem.set_tags` → `Tag.make_user_visible_tag_list` → `get_terminal_tags` 4.95 s, which for every tag of every photo finds its hierarchical parent from its path string (`enumerate_path_components` makes a `Gee.ArrayList` of the components; `Tag.for_path`, `fetch_by_name` and `exists` look the parent up in a map keyed by collated strings, normalising the Unicode and making a collation key each time). About 60 microseconds per photo, done whether or not the tags are shown. At 1,000,000 heavy-tagged photos that is of the order of 60 s: **a run of the heavy 1,000,000-photo snapshot will cross the 60-second line of the hang rule**; raise the timeout for it and say so.
- New candidates, which do not change what is built: a `Tag` keeps its parent (and its user-visible form) once the tags are loaded, instead of finding them from strings for each photo; the tag text of a thumbnail is made when the tags are shown (or, with the virtual page, for the rows on screen). Both are in `src/Tag.vala` and `src/Thumbnail.vala`/`src/CheckerboardItem.vala`, and come before D in the order of what pays most.

## Open questions (for the owner, not blocking A)

- **The dates of the seed**: every photo's date is drawn over 20 years, so the 30 photos of an event span years, not a day, and the events bunch in a few start months (3,000 to 4,000 events a month: the events branch's `TreeSet` costs 0.46 s because of it). A seed with a date per event would be closer to a real library but changes every baseline; decide before or after A.
- The distribution of tags is a guess; if a real tagged library becomes available, read its statistics (counts only) and adjust the profiles.
- Upstream: a join table needs the schema change upstream too; propose it only with the numbers of B and D.
- The virtual library page (the largest prize: about 3 s at 1,000,000 photos) is separate work; D.9 is written so that it fits it.
