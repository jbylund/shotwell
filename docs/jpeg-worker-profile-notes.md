# Profile of the JPEG folder import: where the ~31 ms per photo go (2026-11-27)

Measured on the Mac (arm64, Docker Desktop VM with 18 vCPUs and 64 GB; atlas was unreachable, so no x86 numbers). Scripts, raw results and the image recipe are in `docs/jpeg-worker-profile/`.

## Setup

- Build: `joe/import-perf/08-pair-thumbnails-in-worker` (e4158e2b, on upstream b4963d49) + `joe/bench` (58b8ff83), glycin 2.2.6, built as `jp-pt08` with `-Dbuildtype=debugoptimized -Dc_args=-fno-omit-frame-pointer`.
- Input: the 6,000 unique real JPEGs (3.14 GB) in the volume `shotwell-bench-camera-realuniq`, imported with `--benchmark-import` (the folder import, copy into the library), unthrottled, 17 import workers. This is a mixed corpus, not a camera card: mean 1.77 MP; 1,584 files under 0.05 MP (about 100 px), 3,099 at 0.05 to 1.5 MP (mostly 640 x 480), 593 at 1.5 to 5 MP, 461 at 5 to 10 MP, 263 over 10 MP (12 MP) (`docs/jpeg-worker-profile/results/corpus-dims.txt`).
- Profiler: `perf record -e cpu-clock -F 999 -g` on the whole process tree (the glycin loader processes are children of shotwell). The VM has no hardware counters, so these are timer samples. Image `shotwell-bench:perf` = `shotwell-bench:latest` + `linux-perf` (`perf-image/Dockerfile`; on Ubuntu 26.04 `linux-tools-generic` has no `perf`).
- Warm = every file read once before the import (page cache). Cold = cache evicted first, as the harness does. 3 plain + 3 perf runs of each. The Mac was not quiet: load average 5 to 17 from other containers during the runs (the figure rises with my own earlier runs), so absolute wall times are noisy; the CPU shares are stable.

## Baseline (harness counters, medians of 3 runs; range in brackets)

| | warm | cold |
|---|---|---|
| wall | 24.2 s (23.5 to 24.5) | 26.9 s (25.9 to 28.2) |
| process CPU (shotwell only), user + sys | 175 s (169 to 179) | 192 s (186 to 203) |
| `worker_prepared_file_import` (wall busy) | 289 s = 48 ms per photo | 315 s = 52 ms |
| `worker_thumbnail_writer` (wall busy) | 82 s = 13.7 ms | 94 s = 15.7 ms |
| feeder (`worker_prepare_files_job`) | 10.6 s (md5 7.6 s) | 20.9 s (md5 16.7 s: cold reads wait for the disk; first run) |
| main thread in import callbacks | 16.3 s | 19.5 s |

Wall time of the cold runs is longer because the serial feeder waits for the disk (md5 is 16.7 s against 7.6 s warm); the per-photo worker CPU is the same in both.

## Where the CPU goes (perf, 3 runs each, ms of CPU per photo)

Every sample is placed in exactly one stage (`docs/jpeg-worker-profile/stages.py`: the first matching function in the stack, leaf to root). Kernel frames are not resolved, so kernel time inside a call (page faults, copies) is counted in the user function that made it.

| Stage | warm mean (min to max) | share |
|---|---|---|
| shotwell: scale the full-size image to 720 px (`scale_simple` HYPER, inside `glycin_reader_real_scaled_read`) | 10.79 (10.65 to 10.88) | 25.5% |
| shotwell: scale that image to 512, 360 and 128 px (3x `scale_simple` HYPER, `ThumbnailCache.generate_for_photo`) | 8.28 (8.15 to 8.35) | 19.6% |
| loader process: JPEG decode (zune_jpeg) | 8.11 (7.97 to 8.19) | 19.2% |
| loader process: JPEG encode (jpeg_encoder, 3 per photo) | 3.42 (3.38 to 3.44) | 8.1% |
| loader process: memory and shared-memory copies (libc, kernel) | 3.17 (3.13 to 3.23) | 7.5% |
| shotwell main thread (collections, database, UI) | 1.77 | 4.2% |
| shotwell: other (glycin client threads, GLib) | 1.67 | 3.9% |
| shotwell: write thumbnails (client side of the encode, files) | 1.27 | 3.0% |
| shotwell: md5 of the source (feeder) | 1.18 | 2.8% |
| shotwell: copy to the library | 0.91 | 2.2% |
| shotwell: exiv2 metadata read | 0.54 | 1.3% |
| loader: other | 0.52 | 1.2% |
| shotwell: glycin frame to pixbuf | 0.30 | 0.7% |
| everything else (prepare, sniff, import job, writer job, feeder) | 0.32 | 0.8% |
| **Total CPU, all processes** | **42.2 (41.6 to 42.6)** | |

Cold: 46.0 ms (43.6 to 47.7), same shares within about 1 point.

- Shotwell's own process is 30 ms per photo, the two glycin loader processes (one decodes, one encodes) 12 to 15 ms.
- The decode loader burns about 2.9 cores, the encode loader about 1 core, shotwell about 7 cores; the 17 workers and about 15 active loader threads share them.
- **CPU against wall.** An import job is busy 48 ms of wall time. In that time it has 20.9 ms on-CPU in shotwell, plus the loader's decode on its behalf (8.1 ms decode + about 3 ms of copies), so about 32 ms of CPU. That is the "31 ms per photo" of the earlier notes: it is CPU, not waiting. The other 16 ms of wall time are queueing for the loader threads and for cores on the shared VM. The thumbnail writer job is busy 13.7 ms of wall time for 1.4 ms of CPU in shotwell plus 3.4 ms of encode in the loader.
- The feeder is not the bottleneck when warm (10.6 s of 24 s, 1.5 ms CPU per photo); the main thread uses 12 to 16 s.

## What this says

1. **45% of all CPU (19 ms per photo) is gdk-pixbuf `scale_simple(HYPER)`, not codec work.** `ThumbnailCache.generate_for_photo()` scales the decoded image to 2 x BIG = 720 px with HYPER (via `GlycinReader.scaled_read()`, which decodes at full size and scales; glycin ignores the requested scale for JPEG), and then scales that 720 px image to LARGE (512), BIG (360) and MEDIUM (128), again with HYPER, all with `scale_up = true`, so even a 100 x 75 photo is upscaled to 720 px first. The symbols inside libgdk_pixbuf are stripped, so this is identified by the call stack (`glycin_reader_real_scaled_read` and `thumbnail_cache_generate_for_photo`, 64 s and 53 s of the 120 s in libgdk_pixbuf in the first cold run), not by function name.
2. Codec work is 35% (14.7 ms): decode 8.1, encode 3.4, buffer copies 3.2. It runs in the glycin loaders and is not Shotwell code.
3. md5, copy, exiv2, database and main thread together are 17% (about 7 ms). Nothing there is worth chasing before 1 and 2.

## Candidates, with gain per line (estimates)

Microbenchmark of the scaling alone (`docs/jpeg-worker-profile/scalebench.vala`, synthetic RGB pixbufs, best of 7, one process): the five variants weighted by the corpus size mix. The benchmark's current chain (A) costs 8.5 ms per photo where perf shows 19.1 ms, so it underestimates by 2.2x (page faults on glycin's shared-memory frame, 17 busy threads, cache effects); the ratios below are applied to the measured 19.1 ms.

| Variant | weighted ms | vs current | est. CPU saved per photo (of 42) |
|---|---|---|---|
| A current: HYPER full to 720, then HYPER 720 to 512, 360, 128 | 8.5 | 100% | |
| B BILINEAR for the first step only | 6.1 | 71% | about 5.5 ms (13%) |
| C HYPER full to 512, then HYPER 512 to 360 and 128 (drop the 720 step) | 4.6 | 54% | about 8.8 ms (21%) |
| D BILINEAR everywhere | 4.0 | 47% | about 10 ms (24%) |
| E BILINEAR full to 512, then HYPER 512 to 360 and 128 | 3.2 | 38% | about 11.8 ms (28%) |

1. **Drop the 720 px intermediate (variant C), about 6 lines in `ThumbnailCache.generate_for_photo()`:** read the image once, scale it once to LARGE, and make BIG and MEDIUM from LARGE. About 8.8 ms of CPU per photo (21% of the import's CPU), about 1.5 ms per line. HYPER stays, so the thumbnails stay very close, but not byte-identical, to today's (BIG and MEDIUM are made from a 512 px image, not from 720 px). Variant E (a BILINEAR first step, as `generate_for_untransformed_photo()` already uses for RAW+JPEG pairs) would save 11.8 ms but changes the pixels more. Shotwell code. Needs a thumbnail comparison on real photos before it is proposed.
2. **Stop scaling up small photos to 720 px first.** 78% of this corpus is under 1.5 MP, and `for_best_fit(.., scale_up = true)` upscales them to 720 px before cutting them down to 512, 360 and 128. Skipping the upscale step is part of variant C's saving for small files; kept separate because it changes the LARGE thumbnail only when the photo is smaller than 512 px. Shotwell code, about 2 lines; not measured on its own.
3. **Decode and encode in the loaders (14.7 ms, 35%):** only glycin can change this (DCT-domain scaled decode for JPEG, as libjpeg-turbo's `scale_denom` does, would cut both the decode and the 720 px scale for large photos; the jpeg-encoder `simd` feature measured 10 to 15% faster on atlas on 2026-11-09). Not Shotwell code and not a line count; the benefit is small for this corpus and larger for 12 to 24 MP photos.

## Confidence and limits

- High: the shares of the stages. Three warm runs agree within 2%, three cold ones within 5%, and the plain runs' counters agree with perf.
- Medium: the gain of candidate 1. It is a ratio from a synthetic benchmark applied to a profile that is 2.2x slower than the benchmark, and it has not been run in the real import.
- Not measured: x86 (the earlier atlas notes found decode 1.4 to 1.7x and encode about 10x slower than libjpeg-turbo there, so the codec stages would be a larger share); a corpus of real 12 to 24 MP camera JPEGs (here 263 files at 12 MP; HYPER and decode costs rise with size, but the benchmark's HYPER cost grows only about 2.5x from 0.3 MP to 12 MP); kernel time (unresolved: no kernel symbols in the VM); wall-time gain (the VM is shared and runs at about 11 of 18 cores, so a CPU saving would not give the same wall saving); the glycin loader processes have no frame pointers, so only their leaf functions are attributed.
- No one-line obvious bug found. The nearest thing is that `scale_up = true` makes small photos do extra work; it looks intended.

## Repeat

```
cd docs/jpeg-worker-profile
docker build -t shotwell-bench:perf perf-image                      # once
# build (from the bench-5-glycin worktree, where build.sh is):
build-aux/bench/build.sh --overlay joe/bench jp-pt08 joe/import-perf/08-pair-thumbnails-in-worker \
    -Dbuildtype=debugoptimized -Dc_args=-fno-omit-frame-pointer
WARM=1 ./run-profile.sh plain jp-pt08 warm-plain-1                  # counters (JSON in results/)
WARM=1 ./run-profile.sh perf  jp-pt08 warm-perf-1                   # perf.data, script.gz
python3 -I stages.py results/warm-perf-{1,2,3}.script.gz            # the stage table
python3 -I analyze.py results/warm-perf-1.script.gz                 # by thread, library, symbol
./corpus-dims.sh > results/corpus-dims.txt                          # corpus histogram
docker run --rm -v "$PWD:/w" -w /tmp shotwell-bench:perf bash -c \
    'valac --pkg gdk-pixbuf-2.0 -X -lm /w/scalebench.vala -o /tmp/scalebench && /tmp/scalebench'
```
Leave out `WARM=1` for the cold-cache runs.
