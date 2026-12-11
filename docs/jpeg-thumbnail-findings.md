# What we found about the thumbnails of a JPEG import (2026-11-30)

Measured on real photos with the import of the application, in the benchmark container (Docker Desktop, arm64 VM, 18 CPUs, library monitor on, an empty library to start with). Most of it comes from the work behind `import-pipeline-design.md` and `import-pipeline-v2-plan.md`; the commits are on the branch `joe/import-v2` of the composite worktree. Numbers are medians of 3 runs unless it says otherwise; the spread between runs of one build is about 3%, and between single runs of a build up to 10%.

## 1. The corpus decides what is measured

`lib60k` (the library built for the page switch work) is 60,000 copies of one **357 x 233 JPEG of 27 KB**. Decoding and scaling it costs next to nothing, so everything that was measured on it (the growth of the cost of an import with the size of the library, the sorted list, the monitor) is about the fixed cost of a file, and says nothing about a decode bound import. The floor of reading, hashing and decoding it is 43,000 files/s against 900 for the import. Use real photos for anything about thumbnails: `real3k` is 3,000 real camera JPEGs of 3.2 to 24 MP from 4 source images (`docs/import-measurements/mk-real-corpus.py`); its floor for read, hash and decode alone was measured at about 767 files/s (`floorbench`), and the import started at 420 to 435. (That floor leaves out the scaling, the encode, the writes and the copy; with them it is about 500 to 600 files/s on the same machine, section 6.)

A corpus of one file size also made the monitor look like a second cause of a slowdown with the size of the library (it looks up the library photos of the size of each new file, and all of them had it). Files with 0 to 8 KB of different trailing bytes (`PAD=1` in `p8.sh`) do not have the problem.

## 2. Where the CPU of an import of real photos goes

Profile of the old import (`PERF_MODE=fp PERF_SCOPE=all`, whole machine, import window only), 30.9 ms of CPU per file in the process and 2.6 ms in the processes of glycin's loaders:

| | ms per file |
|---|---:|
| JPEG decode (`jpeg_read_scanlines`, libjpeg-turbo at a reduced DCT scale) | 21.6 |
| gdk-pixbuf scaling of the thumbnails (`gdk_pixbuf_scale`, HYPER) | 4.9 |
| file writes (stdio, kernel) | 1.2 |
| `fread` of the file again for the decode | 0.8 |
| the hand over of each thumbnail to glycin (`gly_creator_create`) | 0.6 |
| the encode of the three thumbnails in glycin's loader threads, in other processes | 2.6 |
| hash threads / main thread | 0.6 / 0.4 |

The decode is entropy decoding of the whole bitstream of a 24 MP file and is 73% of the worker; the DCT scale only makes the rest of it cheap. It is the floor: 18 CPUs at 21.6 ms is 833 files/s, and everything else comes on top. What can be taken away is everything around it.

## 3. What was changed, and what it gave

3,000 real photos, `real3k`, all imported on every run:

| Change | files/s | CPU per file |
|---|---:|---:|
| the old import (`wip/full` with the `SortedList` batch insert) | 420 to 435 | 31.3 ms |
| the thumbnails are encoded in the worker by libjpeg-turbo, 4:4:4, not by a glycin loader | 504 | |
| the 360 and 128 px thumbnails are scaled by an area average in C, not by pixbuf | 520 | |
| the first, largest downscale (`GlycinReader.scaled_read`) as well | **579** | **27.9 ms** |

(The same encode with libjpeg's default 4:2:0 chroma was 529 files/s; the 5% are the price of thumbnails that look as before.)

### The encode (`shotwell_jpeg_encode`, `vapi/jpeg-scaled-shim.h`)

`ThumbnailCache.save_thumbnail()` went through `JfifWriter` and a glycin creator: the pixels are copied to a loader process, encoded there, copied back. Encoding in the worker removes the 2.6 ms of the loaders and the 0.6 ms of the hand over, and **the loaders also limited how many encodes ran at once**: the import got 18% faster for a saving of 3.2 ms of 33 (a CPU model alone says 10%). Only thumbnails use it; the exports and the developed JPEGs of RAW files keep their encoder.

**The old thumbnails are not subsampled (4:4:4).** libjpeg's default is 4:2:0, which made the files 20% smaller (46.6 KB against 58.5 KB at 512 px) and 0.3 of 255 further from a perfect reference. With `comp_info[0].h_samp_factor = v_samp_factor = 1` the new thumbnails differ from the old ones by 0.01 of 255 on average and have the same size in bytes (58,490 against 58,494). The sampling was found by reading the SOF marker of both; it is worth doing before changing an encoder.

### The scaler (`shotwell_scale_area`)

gdk-pixbuf's HYPER is an area average. An area average in C (the vertical pass first, along whole rows, which the compiler vectorizes; the horizontal pass on the rows that are left) does the chain 512 -> 360 -> 128 in **1.1 to 1.5 ms against 3.3 to 3.8 ms** for one thread (`docs/import-pipeline-prototype/resize-bench.c`) and gives pixels that are 0.6 to 1.9 of 255 different from HYPER on average (largest difference 8 to 19).

**There are two scalings and the first one is the largest.** The chain in `ThumbnailCache.generate_for_photo()` was the one that was replaced first (+2.6%); the profile after it still showed `gdk_pixbuf_scale_simple` at 3.3 ms, from `GlycinReader.scaled_read()`, which scales the DCT scaled decode to the size of the first thumbnail. Replacing that one as well gave the rest (520 -> 579). When a function that was replaced still shows in the profile, look for another call of it: `scale_simple` has 16 calls in `src/`.

The scaler is in `GlycinReader.scale_down()` and not in `ThumbnailCache` because `GlycinSupport.vala` is compiled alone by the jfif and raw developer tests, which do not contain `ThumbnailCache`; the first version did not build them.

### The decode is already at the floor

`shotwell_jpeg_decode_scaled` picks the smallest of 1/1, 1/2, 1/4 and 1/8 whose long side has at least the pixels of the largest thumbnail (512). Not tried: libjpeg-turbo can also scale by M/8 for other M, which would land nearer to 512 and make the first downscale cheaper (the decoded image of a 6000 px photo is 750 px wide; of a 3200 px one, 1600). It would change the pixels of the thumbnails.

## 4. Quality: how to check that a thumbnail did not get worse

`docs/import-pipeline-prototype/quality-check.html` and `quality-tools/`. 17 photos of different scenes (6 from Wikimedia Commons, credited in the page, 11 camera RAW samples developed to JPEG), the thumbnails of the application before and after, against a **reference** made from the full size image with no DCT scaling, area averaged to the thumbnail size, not JPEG compressed. Mean absolute difference per colour channel, of 255:

| size | old import | after the changes above | old against new | the quality 90 encode of the reference alone |
|---|---:|---:|---:|---:|
| 512 px | 3.53 | 3.40 | 1.74 | 2.68 |
| 360 px | 4.11 | 3.62 | 2.09 | 2.79 |
| 128 px | 4.15 | 3.61 | 2.30 | 3.31 |

- The sizes are the same to the pixel on all 17 photos. (The rule of the application for the short side is not plain rounding: 240.39 gives 241. The prototype's differs from it in one pixel in 18 of 51 thumbnails.)
- **Compare with the baseline of the encode alone.** Most of the 3.5 is the JPEG quality 90 encoding, which a perfect thumbnail has as well; what is left is about 1 of 255.
- The new thumbnails are nearer to the reference than the old ones because the reference is an area average and so is the new scaler.
- Not covered: RAW previews, embedded colour profiles, CMYK and gray JPEGs, images that are not scaled down.

## 5. Things that went wrong, so they are not repeated

- **A batch add that leaked references.** `SortedList.add_sorted_batch()` passed `list.get()` straight to the comparator (which takes `void*`) and into an array; Vala does not give the reference of such a temporary back, so every comparison took one. The existing code of the file holds it in a local. It was found by the fork's own `sorted-list` test of reference counts, not by the unit test written for the change, which only checked the order. Check reference counts of GObjects that are handled through generics.
- **A profile of the main thread only.** `perf record -p PID` followed 1 thread of 50 in one of two runs; `-a` (the whole machine) and the thread names are reliable, and the other containers of the machine are in it (they used 9 s of CPU in one window and changed the speed of every thread by 10%): pause them for a measurement that has to be compared.
- **Frames without symbols on arm64.** Shotwell's own functions and the DWARF unwound frames did not resolve: pointer authentication keeps the signature in the top bits of the return addresses. Frame pointer chains (`perf record -g`, the kernel strips the bits) work for the libraries of Ubuntu; Shotwell itself needs `-Dc_args=-fno-omit-frame-pointer`.
- **A claim written into a page before it was checked** (which side rounds how); the data said otherwise.

## 6. The floor with the work of the import in it (2026-12-01)

The 767 files/s of section 1 is the floor of reading, hashing and decoding. `floorbench jpg` can add the other work of a JPEG import (`FLOOR_STEPS`: 1 scale and encode the three thumbnails, 2 write them, 4 copy the source), and then, cold cache, 18 threads, on a noisy machine: 678 to 690 files/s with the decode only, 604 to 629 with the thumbnails, 464 to 548 with the writes and the copy; the import measured 538 files/s the same day at 26.1 ms of CPU per file against 26.6 to 27.1 ms for the floor with the same work. Even the decode-only floor keeps only 15.5 to 16.1 of the 18 CPUs busy at 18, 27 or 36 threads, so the 14.0 busy CPUs of the import are not 25% of idle capacity: they are 1 to 2 CPUs, most of it the ramp-up and the tail of a 4 to 5 s run. The 650 and 690 files/s targets were not reachable for this job on this machine; the import is at its floor to within the noise.
