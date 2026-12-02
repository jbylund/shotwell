# Channel 2: the collections and the views of the pages

Read `startup-channels.md` first (the goal, the baseline, the tools, the rules, the stop conditions).

## What it is

When the library is read, every photo is added to the collections (`LibraryPhoto.global` and the sets that follow it) and to a view for each page that exists at start-up, with one `Thumbnail` object for each photo in a page: `data_collection_real_add_many` takes **22.1%** of the main thread of the baseline at 1,000,000 photos (about 4.2 s of 19.1), `view_collection_monitor_source_collection` 11.4%, `view_collection_filter_altered_items` 6.1%, `view_collection_add_sources` 5.2%, `view_collection_is_in_filter` 2.4%, `view_collection_on_view_filter_refresh` 2.1%, `sorted_list_real_add_all` 2.3%, the first page 3.1%. In libgee: `gee_tree_map_real_has_key` 1.4%, `gee_tree_set_fix_up` and `gee_tree_set_add_to_node` 1.9% (a red-black tree is built or searched for each photo, in `data_collection_real_add_many`), `gee_hash_map_resize` 1.0% and `gee_hash_set_resize` 0.7% (maps and sets that grow one resize after another), `gee_hash_set_real_add` and `gee_hash_map_real_set` 1.4%, iterators 2.5% (`view_collection_filter_altered_items` and `view_collection_is_in_filter` iterate). The seven sorting commits of the baseline have already made the sort cheaper; **what is left is the bookkeeping around it**.

## Your files

`src/core/` (`DataCollection.vala`, `DataSet.vala`, `ViewCollection.vala`, `DataView.vala`), the page and the thumbnail construction (`src/MediaPage.vala`, `src/CheckerboardPage.vala`, `src/Thumbnail.vala`, `src/library/LibraryPhotosPage` and friends), `src/SortedList.vala`. Not yours: `src/folders/`, `src/sidebar/`, `src/Photo.vala`, `src/Event.vala`, `src/db/`. `SortedList.vala` is also being changed by another session that is working on a tiered list as its store (`joe/tiered-list/optimise`): **do not change the structure of `SortedList`**; you may call it differently.

## What may be tried (the same collections and views, built faster)

- Read `data_collection_real_add_many` and what it does for each photo: which collections hold the photo (a hash set, a tree set, a sorted list), whether one of them is filled again by each view, whether sets and maps could be **sized before they are filled** (`Gee.HashMap` and `HashSet` grow by resizing: 1.7% of the samples), whether a tree set can be a hash set or a sorted array where nothing needs its order, whether a `has_key` before a `set` can be one call, whether the filter of a view is evaluated twice (`view_collection_filter_altered_items` and `view_collection_is_in_filter` for photos that every filter accepts).
- Adding in bulk: one `add_many` to a view instead of a notification for each photo, one iteration for all the views of a collection.
- **Not** allowed: leaving a page's view empty until the page is shown, or building the `Thumbnail` objects later. If you find a view that nobody can see at start-up and that is built for nothing, **report it with the evidence** and let the owner decide.

## Done when

1. The profile of the channel on the baseline, in your notes (items, shares, seconds).
2. The start-up at 500,000 and at 1,000,000 photos is shorter than the baseline's by a measured amount, with the **fingerprint equal** (the size and the order hash of the open page's view, the counts) at 100,000, 500,000 and 1,000,000 photos. The fingerprint covers one view: if you change how other views are built, extend the fingerprint to them (additive; say so).
3. The unit tests pass (`DataCollection`, `ViewCollection` and `SortedList` have tests; add one for what you change).
4. The notes say what each collection and view is for, what you changed, what you did not, what is built for nothing, and the floor of the channel (the time to add 1,000,000 objects to a hash set, a sorted list and a view with a small program).
