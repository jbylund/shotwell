Where the half second of a search goes at 300,000 photos (composite e1881d31 plus timers, build comp-phases; the
timers are in a bench commit on the worktree shotwell-cb-comp-after, not pushed). Raw lines: composite-search-phases.txt.

`refilter_all()` for "Seed 03-04" (hides 295,678, keeps 4,322): total 410-520 ms, of which
- the loop over the views, with the predicate: 410-490 ms
- replace the visible set (`replace_with_sorted`): 1-6 ms
- notify hidden: 9 ms; selection, counts, shown, visibility signals: under 1 ms.
A walk over the views that only reads `is_visible()`: 54-59 ms. The predicate pass alone, warm: 380-390 ms
(1.3 us per photo); clearing the search (all pass, text empty): 172-190 ms (0.6 us per photo).

Inside the text predicate (two passes, 600,000 calls, so halve; the timers add about 30 ns each, 5 per call):
rating, flag and media type checks 154 ms; event keywords 82 ms; tag lookup (`Tag.global.fetch_for_source`, a hash
lookup per photo) 116 ms; face lookup 9 ms; the substring tests of the words 104 ms.
