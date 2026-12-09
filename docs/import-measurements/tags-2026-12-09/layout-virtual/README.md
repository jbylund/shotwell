Virtual layout prototype (branch joe/layout-virtual in the shotwell-layout worktree, build layout-v1), 300,000 photos
in six shapes (3:2 40%, 4:3 15%, 2:3 25%, 1:1 5%, 3:1 10%, 1:3 5%), made by `seed-mixed-shapes.py` on a copy of up-tags-heavy-300000
(snapshot up-mixed-300000). `layout-scroll-run.sh` scrolls through steps and prints the layout report.

- reflow: 77-114 ms (old) -> 2.5 ms (virtual).
- Height of the page: estimate 10,971,861..10,972,128 against 10,974,381 exact (-0.02%).
- Scroll position: at a fraction of the scroll range the row at the top is off from where it would be if every row were measured
  by 0 to 5,500 px (0.05% of the range, 30 of 60,000 rows).
- Pixel steps (+200, +500, -300): the item at the top moves by exactly the step.
- Scroll time per step (draw included) is the same as the old layout's, 4-28 ms.
- Screenshots at 0.5: virtual-0.5.png, old-0.5.png (thumbnails are not loaded in the headless run; the placeholders show the shapes).
