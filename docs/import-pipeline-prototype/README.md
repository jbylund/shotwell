# A prototype of the import pipeline: its ceiling (2026-11-30)

`proto.c` is the stand-alone program of section 9 of `../import-pipeline-design.md` ("A prototype before M6"): per file, in one worker, read once into one buffer in 1 MB blocks with XXH3-128 of each block (P1, P2), metadata from the buffer with gexiv2 `open_buf` (P3), one JPEG decode from the buffer at the smallest DCT scale with 512 px (P5), the three thumbnails 512, 360 and 128 px each made from the one before by area averaging (P5), libjpeg-turbo encode at quality 90 and the three files written (P16), optionally the copy of the file; one committer thread takes the results in file order (a reorder buffer, P11) and inserts 500 rows per transaction into a `PhotoTable` with the columns and the six indexes of the application (P10). There is no GUI, no duplicate check, no events, no tags and no cancellation. `run.sh` builds and runs it in the benchmark container; `matrix.sh` runs it with stages left out.

## Result

Corpus `real3k` (made by `../import-measurements/mk-real-corpus.py`: 3,000 real camera JPEGs from the corpus volume, 3.2 to 24 MP, 7.4 GB in all, only 4 distinct images, every file with its own hash and size), Docker Desktop arm64 VM with 18 CPUs, 3,000 files, 18 workers. The other containers of the VM were running.

| | files/s | |
|---|---:|---|
| the floor (`floorbench`: read once, XXH3, scaled decode, nothing else) | 767 (742 cold) | |
| **this prototype, everything** | **650 to 664** | **85% to 87% of the floor** |
| the import of the application (`wip/full`, with and without the `SortedList` change, monitor on, from an empty library) | 435 (427) | 57% of the floor |

So the prototype is 1.5 times as fast as the application on the same files, and the design's own target for P9 (at least 80% of the floor) is met. The gate of section 9 is passed: the speed case of the design is reasonable.

Where the time is (CPU per file, 18 workers, everything on): scaled decode 21 to 22 ms, resize 4.0 to 4.3 ms, read and hash 0.5 ms, encode of the three thumbnails 0.64 ms, write of the three files 0.10 ms, metadata 0.03 ms, commit 0.05 ms, the copy of the file into the library 0.4 ms. The decode is 80% of it, the resize 15%; everything the design is about (one read, the encodes in process, the writes, the database) is less than 5%. Leaving stages out changes nothing outside the noise of about 4% (625 to 660 files/s): the run is limited by the CPU of the decode. With `--copy` (7.4 GB written): 608 files/s. 16 workers: 598, 24: 642.

## What this does and does not show

- It shows that what is left of the application's 43% distance to the floor is not the decode (the application has the same scaled decode) but what is around it: the application spends about 31 ms of CPU per file in its own process, and the prototype 26 ms in all; the rest is the loaders of glycin (out of process encode), the scaling by gdk-pixbuf, the hand-off between the stages and the main loop. This run does not say which of these is how much.
- It does not show the quality of the thumbnails: sizes are the application's (512, 360, 128 best fit, JPEG 90) and area averaging is what a hyper downscale is, but the pixels have not been compared with those of the application (P5's test).
- The corpus has 4 distinct images and the work is the decode of large JPEGs. A RAW import (the preview of the file at a reduced scale) and files that are not JPEG are not modelled. Cold reads from a slow device (P14) are not modelled: the volume is fast and `evict` makes no difference here.
- The resize (4 ms) is a plain loop in floats; it is not optimized.
- A part of the cost of the application that the design assumes away (events, tags, the duplicate check, the monitor, the main loop) is not in the prototype. The prototype is a ceiling, not a forecast.

## Quality of the thumbnails (P5's test), same day

`quality-check.html` (self contained, 8 MB, not meant to be committed: it has pictures from Wikimedia Commons and camera samples) compares the thumbnails of the application (`wip/full` with the `SortedList` change) with those of the prototype for 17 photos of different scenes: 6 large JPEGs from Wikimedia Commons (CC0, public domain and CC BY-SA, credited in the page) and 11 camera RAW samples developed to full size JPEGs with `dcraw_emu`. 17 and not 30: Commons rate limited the downloads (a 10 minute wait for each), and the corpus has 11 RAW samples. The reference is the full size image, no DCT scaling, area averaged to the thumbnail size, not JPEG compressed. Mean absolute difference per colour channel, of 255, averaged over the photos:

| size | application against the reference | prototype against the reference | application against the prototype | JPEG quality 90 of the reference alone |
|---|---:|---:|---:|---:|
| 512 px | 3.53 | 3.63 | 2.80 | 2.68 |
| 360 px | 4.11 | 3.76 | 3.46 | 2.79 |
| 128 px | 4.15 | 3.96 | 4.49 | 3.31 |

Most of the difference is the quality 90 encoding, which the perfect reference has as well; what is left is about 1 of 255 for the application and for the prototype. Neither is systematically better; which is closer depends on the photo. Not identical to the pixel, and not within the 1 to 2 of 255 that section 2 of the design expects between two chains, which the baseline shows is not reachable with two separate JPEG encodes. The prototype and the application differ by one pixel in the short side for 18 of 51 thumbnails; the application's rule is not plain rounding (240.39 gives 241) and has to be read out of its code. Not checked: RAW previews, images with an embedded colour profile, CMYK and gray JPEGs.
Tools, in `quality-tools/`: `mkscenes.sh` (develops the RAW samples), `fetch_commons.py` and `credits.py` (the Commons images and their credits), `thumbcmp.c` (reference thumbnails and the pixel differences), `mkmap2.py` (pairs the application's thumbnails with the prototype's by file name), `compare.sh` (runs them) and `mkhtml.py` (the page). The application's thumbnails come from `p8.sh` with `TEST_SET=quality TEST_N=17 KEEP_THUMBS=1` and the prototype's from `OUT=... SET=quality run.sh`; the paths in the scripts are those of the scratch directory they were run in (`/q`), so they need a small edit to rerun.
