Search at 300,000 photos (up-tags-heavy-300000, headless, 2 runs x 2 repeats, medians), the fork composite
before (abea36ee: #85 layout, #86 cursor) and after (e1881d31: + TieredList.add_all, #83 one-pass refilter, #84 properties):

| search | shown | filter before | filter after |
|---|---|---|---|
| "Seed 03-04" | 4,322 | 1,156 ms | 455 ms |
| "00-01-19" | 28,511 | 1,128 ms | 435 ms |
| "zzzz" | 0 | 1,112 ms | 423 ms |
| "s" (hides nothing) | 300,000 | 292 ms | 342 ms |
| clear the search (idle) | 300,000 | 716 ms | 256 ms |

Raw lines: composite-search-before-after.txt. Builds comp-before / comp-after (the composite plus the two search hook commits).
