Screen of operations on the photos page, 300,000 photos in six shapes with heavy tags (snapshot up-mixed-300000), fork
composite e1881d31 plus a probe hook (branch bench/ops in ../shotwell-ops, not pushed; `layout-scroll-run.sh` with OPS=1).
sync = the call; idle = until the main loop was idle again. One run, headless, thumbnails not loaded. Raw lines:
composite-operations-screen.txt.

| operation | sync ms | idle ms |
|---|---|---|
| select all | 631 | 1,178 |
| unselect all (300k selected) | 1,276 | 1,280 |
| select range first..middle (150k) | 335 | 586 |
| unselect all (150k selected) | 542 | 546 |
| cursor to item, drag band over a screen, select 10k | 0.5 / 0.7 / 14 | under 30 |
| zoom (72, 200, 128) | 85-93 | 100-133 |
| sort by 1 / 2 / 3 / 4 | 579 / 68 / 194 / 169 | 589 / 78 / 210 / 181 |
| sort order toggle | 0-23 | 0-33 |
| filter flagged on / off | 113 / 143 | 116 / 198 |
| set rating on 10k / undo | 861 / 526 | 875 / 539 |
| add tag to 10k / undo | 27 / 42 | 35 / 42 |
| trash 10k | 52,209 | 52,266 |
| undo trash 10k | 3,224 | 3,282 |
| switch to events directory (about 10k events) | 298 | 302 |
| switch to an event page (300 photos) | 13 | 16 |
| switch to a tag page (123,939 photos) | 517 | 523 |
| open the photo page for the first photo / back | 252 / 191 | 258 / 208 |
