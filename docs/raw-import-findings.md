# Where the time of a RAW and of a RAW+JPEG import goes (2026-12-01)

Investigation only; nothing was changed. The build is `joe/import-v2` at `b34a1a17` (v2 is the import) built with `-fno-omit-frame-pointer`, plus the uncommitted changes that another session had in the worktree at that moment (they clean up the copies of a failed or cancelled import; they do not run in a successful import). Corpora `raw600` (545 imported, 14 GB) and `rawjpeg600` (273 pairs imported). `p8.sh` with `PERF_TEST=1 PERF_MODE=fp PERF_SCOPE=all`, `perf record -a` at 499 Hz (`cpu-clock`), samples of the threads called `import-work` classified by the frames of their stacks (`import-measurements/raw-stage-profile.py`, Shotwell symbols resolved by mounting the build volume in the perf container).

**Caveat on every number below.** Other containers were running (curl, psql, grpc, and while this was written a second `p8.sh` run). The fractions *inside* the worker threads are trustworthy; how busy the machine was, and anything about waiting, is not.

## Per file, from the benchmark's own counters

| | wall | CPU of the process | per file | of 18 CPUs |
|---|---:|---:|---:|---:|
| `raw600` | 5.2 s | 56.6 s | 104 ms | 61% |
| `rawjpeg600` | 8.2 s | 26.3 s (+ the glycin loader, below) | 96 ms | 18% (machine shared) |

The main thread is 5% and 1% busy: it is not the limit in either.

## RAW: where the worker threads spend their time (25,857 samples)

| stage | share |
|---|---:|
| libraw `unpack()` of the development (DNG: lossless JPEG decode, `getbithuff`, `ljpeg_*`) | 19.6% |
| libraw `dcraw_process()` and `make_mem_image()` of the development | 14.2% |
| thumbnails from the embedded preview (`raw_reader_real_scaled_read`) | 21.2% |
| writing the library files (kernel `write`), the rest of `write()` | 6.3% |
| development: exiv2 `save_file` of the metadata into the developed JPEG | 3.0% |
| development: other | 2.6% |
| development: JPEG encode in the glycin writer | 2.2% |
| sniff and metadata (`prepare_for_import`) | 1.7% |
| not in any stage (kernel samples with no frame, libraw `fcol`, frames with no symbol) | 28.2% |

What it says:

- **The development of the DNG files is the largest cost**: about 34% of the worker samples in libraw alone, for the 164 of 545 files that get the SHOTWELL developer (no embedded preview big enough for EMBEDDED); the other 381 get EMBEDDED, which is only an extraction. With the metadata save and the encode it is about 40% of the worker CPU, from 30% of the files. Doing it only when the photo is first shown would take it out of the import.
- **The thumbnails are bound by decoding the embedded preview**: 84% of that stage is `jpeg_read_scanlines` (at the smallest DCT scale that has the pixels, so it is already the cheap decode). The scaling and the rest are 9% (`gdk_pixbuf_scale`) and 5% (`glycin_reader_scale_down`) of the stage. Making them with `ThumbnailMaker` would take out only that remainder, about 3% of the worker CPU: **not a large lever for RAW**.
- **No second decode of a DNG for its thumbnails**: no sample of the thumbnail stage is inside `LibRaw::unpack` (0 of 5,542; libraw other than the preview extraction: 0.3%). The suspicion that a file without a preview is decoded once for the thumbnails and once for the development is **not confirmed**: a preview that is too small for the development is still big enough for the thumbnails.
- **The JPEG encoder is small**: 2.2%. Replacing glycin's writer for the developed JPEG with the libjpeg shim would give about that.
- **exiv2's second pass over the developed JPEG** (open the file, write the metadata, save) is 3.0% of the worker CPU, plus its opens: small.
- The machine was 61% used in the steady part (about 11 of the 17 workers busy at any time, flat for 4.7 s and then a 0.5 s tail), so the import is **not CPU-bound and not a tail effect** in this run. What the other workers wait for was **not determined**: candidates are cold reads of 14 GB (`EVICT=1` evicts the staged files; the VM's disk is cached by the host, so "cold" is not a real disk), the writes of the same size, the 4 reader threads, and the other containers. Not tested because the machine was not quiet (see below).

## RAW+JPEG pairs: the camera JPEG is the cost (10,772 worker samples)

| stage | share of the worker threads |
|---|---:|
| thumbnails of the pair, `generate_for_untransformed_photo()`: of which `gdk_pixbuf_scale` (BILINEAR from the full size picture) 72% | 82% |
| rest of `write()` (copy, kernel writes) | 12.7% |
| sniff and metadata | 2.0% |

- **Four fifths of the pair import is the thumbnails of the JPEG**: the JPEG is decoded **at full size** (24 MP in the loader process of glycin: its threads were 16.9% of all samples of the machine against 10.3% for the workers, so about 62% of the CPU of a pair import is outside the process) and then scaled by `scale_simple` in the worker, three times. A JPEG import decodes at 1/8 scale and scales by the area average; that is what the 509 → 598 files/s of the JPEG case came from. This is the **largest confirmed lever of the two cases**: both the decode in the loader and the scaling in the worker would go.
- It also says why pairs are slow whatever the machine does: the thumbnails are made by the one code path that did not get the DCT scaling.
- By reading the code (not measured): the camera JPEG is copied from the disk (`g_file_copy`, `copy_file_range` is in the profile), read again for its dimensions and metadata (`read_developed_backing_photo()`), decoded for the thumbnails by the loader, and read again on the main thread by `add_backing_photo_for_development()`, which is not given the prepared development. The thumbnails are then regenerated in the background if the photo does not show the image they were made from. These were not counted with a tracer.

## Not done

- A floor for RAW (`floorbench` for RAW: read, hash, libraw `unpack_thumb`) to know the ceiling, and the split between reading and writing: needs a quiet machine.
- The sweep of `SHOTWELL_HASH_THREADS` (4, 8, 16) and `SHOTWELL_IMPORT_WORKERS` on `raw600`, to find what the idle workers wait for: the same.
- How much faster the pair thumbnails get if they are made from the bytes of the JPEG: needs the change.
- The 28% of RAW worker samples that are in no stage: half are frames that perf did not name (libraw and libjpeg without symbols), a third kernel `_raw_spin_unlock_irqrestore` (where the samples of a VM land after interrupts), 8% `LibRaw::fcol` (inside the development, outside the frames that name it). A build of libraw with symbols would classify them.
