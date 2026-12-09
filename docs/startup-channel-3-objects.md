# Channel 3: the photo and event objects, and the maps that find them

Read `startup-channels.md` first (the goal, the baseline, the tools, the rules, the stop conditions).

## What it is

The library is read from the database as rows and made into objects: `library_photo_init` takes **10.0%** of the main thread of the baseline at 1,000,000 photos (about 1.9 s of 19.1; inside it `media_source_update_indexable_keywords` 2.0%), `event_construct` 5.2% with `event_init` 3.1% and `event_new` 2.9% (33,325 events), `library_photo_source_collection_real_get_event_source_ids` 2.0%, `g_hash_table_lookup` 5.3% (the maps from id and from name to object), `g_str_hash` 3.1% (leaf), `g_pointer_bit_lock_and_get` 2.4% and `g_datalist_id_update_atomic` 2.0% (leaf: GObject data and reference counting), `_int_malloc` 2.0%, `g_malloc` 2.1%, and the database read itself: `sqlite3` is 5.4% of the leaf samples (reading 1,003,000 rows of a 451 MB file takes about 0.7 s for eight columns, measured with a script). A floor with every photo in memory and nothing derived is about 2 to 3 s (estimated, not measured), so this channel has the most clearly estimated room.

## Your files

`src/Photo.vala` (`LibraryPhoto`; note that the v2 import branch `joe/import-v2` rewrote 656 lines of this file: **your changes will have to be ported to it**, so keep them small and well separated), `src/Event.vala`, `src/db/` (`PhotoTable.vala`, `DatabaseTable.vala`), `src/MediaDataRepresentation.vala` and the photo and event collections (`LibraryPhotoSourceCollection`, `EventSourceCollection`), and the keyword indexing (`media_source_update_indexable_keywords`). Not yours: `src/core/` (channel 2), `src/folders/`, `src/sidebar/`.

## What may be tried (the same objects, built faster)

- The row to object path: how the rows are read (`get_all`, one statement or one for each row, how each column is read and converted), how the object is allocated and filled, what is computed for each photo that could be computed once or on first use **if the result seen by anything is identical** (the indexable keywords are a candidate: find out who reads them and when; if they are read at start-up, they are not optional).
- The maps: sized before they are filled, a better key (an integer id in place of a string), one map instead of two for the same lookup.
- Events: how an event finds its photos (`get_event_source_ids`), whether it is a scan of all photos for each event or one pass.
- **Work on other threads is allowed here more than in the other channels**: decoding the rows into plain structs on a worker thread while the main thread builds objects, for example, as long as the objects are made on the main thread in the same order and the result is identical.
- **Not** allowed: making the objects when they are first used.

## Done when

1. The profile of the channel on the baseline, in your notes.
2. The start-up at 500,000 and at 1,000,000 photos is shorter than the baseline's by a measured amount, with the **fingerprint equal** at 100,000, 500,000 and 1,000,000 photos. **The fingerprint covers only counts and one view's order**: add to it (additive, in your own commit on `joe/bench-fingerprint`'s code) a hash over **every photo's fields** (id, filename, size, timestamp, exposure time, event id, rating, flags, title, keywords) and over every event's (id, name, primary photo, photo count), so that your change is checked against all of the objects, and say so in your notes.
3. The unit tests pass.
4. The notes say what each part of the object construction costs, what you changed, what you did not, and the floor of the channel (the time to read the rows and to allocate 1,000,000 objects of the same size, with a small program).
