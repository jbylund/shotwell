Start-up of the fork composite (6f52467e) on 1,000,000 photos with no tags (snapshot `up-1000000`), by phase, 2026-12-09.
Probe: branch `bench/photo-cost` (../shotwell-mem, local, not for PRs): `bench_mark(label)` prints the time since the first mark and the RSS; one run.
`import_start_s` of that run: 9.65 s (other runs of the same build: 9.52 to 10.74 s). Heavy tags: 100,000 photos 2.19 s, 300,000 6.4 s, 1,000,000 23.4 s (the same build, `up-tags-heavy-*`, one to two runs).

| Phase | Time | RSS |
|---|---|---|
| rows read (`PhotoTable.get_all`) | 0.75 to 1.05 s | +632 MB |
| `LibraryPhoto` objects made | 0.28 s | +1,198 MB |
| added to the global collection | 2.0 s (ordinals 0.29, source-id map 0.23, by-file loop and 2 connects 0.40, base signal 0.71, membership 0.26) | +1,100 MB |
| `Event.init` | 1.2 to 1.4 s | +434 MB |
| `Folders.Branch` (field of the window) | 0.65 s | +258 MB |
| `Events.Branch` (field) and its graft | 0.30 s and 0.58 s | +74 MB |
| 1,000,000 `Thumbnail` views made | 0.5 s (`get_dimensions` 100 ms, `get_name` 66, `get_comment` 37, constructor chain 187) | +496 MB |
| views added (`add_many`: data set 0.11, `notify_items_added` 0.52, membership 0.37) | 1.0 s | +80 MB |
| after the page is built, until the window is done | 0.95 s (not attributed) | |

Five per-photo signal connects remain (`editable_replaced`, `raw_development_modified`, `master_replaced` three times). Switching all five off in the probe (behaviour broken; two runs each, alternating): `import_start_s` 10.71, 10.32 s -> 8.92, 9.05 s; RSS after the window 4.40 -> 3.51 GB; `Folders.Branch` 0.68 -> 0.23 s.

The snapshot has 33,325 events and 6,721 folders at 1,000,000 photos and one import id.

Raw lines of the run (BENCH_MARK):

BENCH_MARK before ThumbnailCache              t=   0.00 s  (+  0.00 s)  rss=   68 MB (+   68 MB)
BENCH_MARK before LibraryPhoto.init           t=   0.00 s  (+  0.00 s)  rss=   69 MB (+    1 MB)
BENCH_MARK photo init: start                  t=   0.00 s  (+  0.00 s)  rss=   69 MB (+    0 MB)
BENCH_MARK photo init: rows read              t=   0.76 s  (+  0.76 s)  rss=  701 MB (+  632 MB)
BENCH_MARK photo init: objects made           t=   1.04 s  (+  0.28 s)  rss= 1899 MB (+ 1198 MB)
BENCH_MARK add_many: start                    t=   1.17 s  (+  0.13 s)  rss= 1907 MB (+    8 MB)
BENCH_MARK add_many: internal_add_many        t=   1.46 s  (+  0.29 s)  rss= 1915 MB (+    8 MB)
BENCH_MARK add_many: notify_items_added       t=   1.68 s  (+  0.22 s)  rss= 1997 MB (+   82 MB)
BENCH_MARK   contents_altered: start          t=   1.68 s  (+  0.00 s)  rss= 1997 MB (+    0 MB)
BENCH_MARK   contents_altered: by_file loop + connects t=   2.09 s  (+  0.41 s)  rss= 2527 MB (+  530 MB)
BENCH_MARK   contents_altered: removed part   t=   2.09 s  (+  0.00 s)  rss= 2527 MB (+    0 MB)
BENCH_MARK   contents_altered: base signal done t=   2.83 s  (+  0.73 s)  rss= 3027 MB (+  500 MB)
BENCH_MARK   contents_altered: filesizes joined t=   2.83 s  (+  0.00 s)  rss= 3027 MB (+    0 MB)
BENCH_MARK add_many: notify_contents_altered  t=   2.83 s  (+  0.00 s)  rss= 3027 MB (+    0 MB)
BENCH_MARK add_many: membership_changed       t=   3.10 s  (+  0.27 s)  rss= 3057 MB (+   30 MB)
BENCH_MARK photo init: added to global        t=   3.11 s  (+  0.02 s)  rss= 3049 MB (+   -8 MB)
BENCH_MARK before Video.init                  t=   3.14 s  (+  0.02 s)  rss= 3033 MB (+  -16 MB)
BENCH_MARK before Upgrades.execute            t=   3.16 s  (+  0.02 s)  rss= 3034 MB (+    1 MB)
BENCH_MARK before Event.init                  t=   3.16 s  (+  0.00 s)  rss= 3034 MB (+    0 MB)
BENCH_MARK add_sources: start                 t=   3.16 s  (+  0.00 s)  rss= 3034 MB (+    0 MB)
BENCH_MARK monitor: before thaw               t=   3.34 s  (+  0.18 s)  rss= 3034 MB (+    0 MB)
BENCH_MARK monitor: after thaw                t=   3.34 s  (+  0.00 s)  rss= 3034 MB (+    0 MB)
BENCH_MARK before Tag.init                    t=   4.52 s  (+  1.18 s)  rss= 3466 MB (+  432 MB)
BENCH_MARK before FaceLocation.init           t=   4.52 s  (+  0.00 s)  rss= 3466 MB (+    0 MB)
BENCH_MARK before Face.init                   t=   4.52 s  (+  0.00 s)  rss= 3466 MB (+    0 MB)
BENCH_MARK before LibraryWindow               t=   4.69 s  (+  0.17 s)  rss= 3466 MB (+    0 MB)
BENCH_MARK   field: library branch made       t=   4.69 s  (+  0.00 s)  rss= 3467 MB (+    1 MB)
BENCH_MARK   field: tags branch made          t=   4.69 s  (+  0.00 s)  rss= 3467 MB (+    0 MB)
BENCH_MARK   field: folders branch made       t=   5.34 s  (+  0.65 s)  rss= 3725 MB (+  258 MB)
BENCH_MARK   field: faces branch made         t=   5.34 s  (+  0.00 s)  rss= 3725 MB (+    0 MB)
BENCH_MARK   field: events branch made        t=   5.64 s  (+  0.30 s)  rss= 3735 MB (+   10 MB)
BENCH_MARK   field: camera branch made        t=   5.64 s  (+  0.00 s)  rss= 3735 MB (+    0 MB)
BENCH_MARK   field: saved_search branch made  t=   5.64 s  (+  0.00 s)  rss= 3735 MB (+    0 MB)
BENCH_MARK   field: import_roll branch made   t=   5.64 s  (+  0.00 s)  rss= 3735 MB (+    0 MB)
BENCH_MARK   window: ctor body start (fields built) t=   5.64 s  (+  0.00 s)  rss= 3735 MB (+    0 MB)
BENCH_MARK   window: sidebar tree made        t=   5.64 s  (+  0.00 s)  rss= 3736 MB (+    1 MB)
BENCH_MARK   window: library/cameras/searches grafted t=   5.64 s  (+  0.00 s)  rss= 3736 MB (+    0 MB)
BENCH_MARK   window: events grafted           t=   6.22 s  (+  0.58 s)  rss= 3800 MB (+   64 MB)
BENCH_MARK   window: import roll grafted      t=   6.22 s  (+  0.00 s)  rss= 3800 MB (+    0 MB)
BENCH_MARK   window: folders grafted          t=   6.26 s  (+  0.04 s)  rss= 3812 MB (+   12 MB)
BENCH_MARK   window: faces+tags grafted       t=   6.26 s  (+  0.00 s)  rss= 3812 MB (+    0 MB)
BENCH_MARK   window: sidebar finished         t=   6.26 s  (+  0.00 s)  rss= 3812 MB (+    0 MB)
BENCH_MARK   window: before create_layout     t=   6.26 s  (+  0.00 s)  rss= 3812 MB (+    0 MB)
BENCH_MARK add_sources: start                 t=   6.26 s  (+  0.00 s)  rss= 3812 MB (+    0 MB)
BENCH_MARK view creation loop done            t=   6.79 s  (+  0.53 s)  rss= 4306 MB (+  494 MB)
BENCH_MARK add_many: start                    t=   6.86 s  (+  0.07 s)  rss= 4316 MB (+   10 MB)
BENCH_MARK add_many: internal_add_many        t=   6.97 s  (+  0.11 s)  rss= 4344 MB (+   28 MB)
BENCH_MARK add_many: notify_items_added       t=   7.51 s  (+  0.54 s)  rss= 4374 MB (+   30 MB)
BENCH_MARK add_many: notify_contents_altered  t=   7.51 s  (+  0.00 s)  rss= 4374 MB (+    0 MB)
BENCH_MARK add_many: membership_changed       t=   7.89 s  (+  0.37 s)  rss= 4396 MB (+   22 MB)
BENCH_MARK monitor: before thaw               t=   7.94 s  (+  0.06 s)  rss= 4396 MB (+    0 MB)
BENCH_MARK monitor: after thaw                t=   7.97 s  (+  0.02 s)  rss= 4396 MB (+    0 MB)
BENCH_MARK   MainPage ctor end                t=   7.97 s  (+  0.00 s)  rss= 4396 MB (+    0 MB)
BENCH_MARK   window: create_layout done       t=   8.92 s  (+  0.95 s)  rss= 4398 MB (+    2 MB)
BENCH_MARK   window: load_configuration done  t=   8.92 s  (+  0.00 s)  rss= 4398 MB (+    0 MB)
BENCH_MARK after LibraryWindow                t=   8.92 s  (+  0.00 s)  rss= 4398 MB (+    0 MB)
BENCH_MARK before done                        t=   8.92 s  (+  0.00 s)  rss= 4398 MB (+    0 MB)
BENCH_MARK add_sources: start                 t=   9.05 s  (+  0.13 s)  rss= 4465 MB (+   67 MB)
BENCH_MARK add_sources: start                 t=   9.05 s  (+  0.00 s)  rss= 4465 MB (+    0 MB)
BENCH_MARK add_sources: start                 t=   9.06 s  (+  0.01 s)  rss= 4465 MB (+    0 MB)
BENCH_MARK monitor: before thaw               t=   9.21 s  (+  0.15 s)  rss= 4465 MB (+    0 MB)
BENCH_MARK monitor: after thaw                t=   9.21 s  (+  0.00 s)  rss= 4465 MB (+    0 MB)
