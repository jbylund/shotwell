# Import v2 on rhonas: readers and workers, and what limits a RAW import

Measured 2026-12-08 and 2026-12-09 on rhonas (x86, 32 CPUs, 123 GB of memory, one NVMe disk, Ubuntu 26.04). Each fact
says whether it is measured, read from the code, or a guess.

## How it was measured

- Build: the fork composite at ee69c79a (`joe/fork-composite`; import v2 with the glycin encode), in the benchmark
  image, `build-aux/bench/run.sh --mode unthrottled --no-decode-bound`. The readers are set with
  `SHOTWELL_HASH_THREADS`, the workers with `SHOTWELL_IMPORT_WORKERS`.
- Every run reads its set cold, from the disk: the device reads are the size of the set, every run.
- A sync in Docker before each run; the order of the cells rotated each round; no other job on the host.
- The short sets: real3k (3,000 real JPEGs, 7 GB), raw600 (14 GB), rawjpeg600; readers 4, 8, 16 x workers 16 to 64, 4
  rounds. The long sets: real16k (16,000 files made by `mk-real-corpus.py` from the same JPEGs as real3k, 37 GB),
  raw1500 (1,500 RAW files of 18 cameras, 35 GB) and rawjpeg1500 (the same RAW files, each with a JPEG beside it);
  readers 4, 6, 8, 10 x workers 24 to 64, 3 rounds, one set at a time, each after one warm-up run that is not
  counted. Each long run takes 19 to 27 s.

The short sets are too short to choose the counts: real3k takes 3.4 s, so the start and the last files are a large
part of each run, and readers made no difference on them that was larger than the noise. The long sets show it.

## The long sets (measured; mean of 3 runs, s)

real16k (16,000 files):

| | w24 | w32 | w40 | w48 | w64 |
|---|---:|---:|---:|---:|---:|
| r4 | 21.68 | 23.08 | 22.80 | 22.96 | 22.69 |
| r6 | 20.80 | 21.32 | 20.82 | 20.82 | 20.69 |
| r8 | 19.93 | 19.62 | 19.54 | 19.64 | 19.97 |
| r10 | 20.13 | 19.20 | **19.13** | 19.39 | 19.61 |

raw1500 (1,500 RAW files):

| | w24 | w32 | w40 | w48 | w64 |
|---|---:|---:|---:|---:|---:|
| r4 | 24.36 | 24.61 | 24.37 | 24.32 | 24.69 |
| r6 | 24.00 | 24.24 | 23.71 | 23.95 | 24.04 |
| r8 | 24.65 | 24.32 | 24.36 | 24.24 | 24.28 |
| r10 | 24.42 | 24.46 | 24.32 | 24.34 | 24.38 |

rawjpeg1500 (1,500 RAW+JPEG pairs):

| | w24 | w32 | w40 | w48 | w64 |
|---|---:|---:|---:|---:|---:|
| r4 | 26.99 | 24.57 | 24.41 | 25.45 | 25.01 |
| r6 | 24.46 | 23.83 | 24.69 | 25.44 | 24.60 |
| r8 | 26.46 | 25.69 | 25.26 | 24.19 | 25.81 |
| r10 | 25.62 | 24.32 | 25.88 | 26.69 | 24.97 |

The CPU of the container during the import (measured; mean of the five worker counts, s):

| | r4 | r6 | r8 | r10 |
|---|---:|---:|---:|---:|
| real16k | 485 | 519 | 554 | 571 |
| raw1500 | 404 | 560 | 628 | 650 |
| rawjpeg1500 | 104 | 125 | 145 | 170 |

What they say:

- **JPEG files: the readers matter, the workers less.** From 4 readers to 10, real16k goes from about 22.8 s to 19.1
  s (-16%; 700 to 836 files/s). The gain is almost gone between 8 and 10 (2%). With 8 or 10 readers the knee of the
  workers is at 32 to 40; 24 is about 4% slower and 64 about 2%. A guess: more readers keep more requests in the
  disk's queue, which an NVMe disk needs for its full speed (a plain read of the set takes 13.5 s at 2.9 GB/s).
- **Today's defaults are 4 readers and 48 workers** (read from the code: `READ_THREADS = 4`, `get_work_threads()` is
  1.5 per processor). At those, real16k takes 22.96 s, 20% longer than 19.13 s at 10 readers and 40 workers. The
  comment on `READ_THREADS` says 4 threads give 6 GB/s from a cold NVMe disk; that was measured on another machine
  (commit 059fd057), and on rhonas 4 are not enough.
- **RAW files: neither count matters.** raw1500 takes 24.3 s in every cell (62 files/s), and raw600 took 9.4 s in
  every cell of the short sweep (64 files/s). The rate is the same at 2.5 times the files, so it is not a tail of
  slow files at the end: something limits the rate itself. rawjpeg1500 takes about the same time for its 1,500 RAW
  files (60 pairs/s), with a quarter of raw1500's CPU.
- **More readers cost CPU that buys nothing on RAW files.** From 4 readers to 10, the CPU rises 18% on real16k, 61% on
  raw1500 and 63% on rawjpeg1500, and the time of the two RAW sets does not move.

## Possible targets

### 1. What limits a RAW import to about 62 files/s on rhonas

Measured: on raw1500 at 4 readers the container uses 400 s of CPU in 24.3 s, about 16 of the 32 processors; a
plain read of the set takes 8.9 s; the main thread's callbacks are busy 41% of the wall time (mean of 60 runs). On
rawjpeg1500 the main thread is busy 12% of the time and the CPU is 4 to 7 processors, and the rate of RAW files is the
same. So it is not the processors, the disk or the main thread. The pipeline does use the counts: its peak of files
being worked on is about 3.2 x the workers, and its peak of files being read is 3 x the readers + 1 (measured,
`stage_most` in the run's JSON).

Not known. The guesses, in the order to test them:

- a point in the workers' path of a RAW file that one thread at a time goes through (a lock around libraw, exiv2 or
  gexiv2, or a call that waits for glycin's loader processes);
- the byte budget (2 GB, `SHOTWELL_HASH_AHEAD_MB`; about 80 RAW files): at 8 readers and 40 workers its peak was 1.49
  GB, so it was not full in that run, but it may be full in others;
- the hand-over to the main thread, or the order in which outcomes are delivered.

The libjpeg encode moved raw1500 by -7.5% at the same counts (target 5): the developed files are part of it.

First step: an off-CPU profile of the workers on rhonas during raw1500, and one run each with a larger budget and
with a smaller set of cameras (only the files that are not developed), to see which files set the rate.

### 2. The main thread's work for each RAW file

Measured, mean of the 60 runs of each set, ms of the main thread for each file:

| Probe | real16k | raw1500 | rawjpeg1500 |
|---|---:|---:|---:|
| `main_imported_signal` (`BatchImport.imported` and its handlers) | 0.05 | 0.84 | 0.21 |
| `main_process_prepared_file` (`ImportCommit.commit()`) | 0.08 | 0.67 | 0.27 |
| `main_gtk_frame` | 0.15 | 2.50 | 0.95 |
| `main_display_imported_timer` | 0.13 | 1.73 | 0.42 |
| `main_pipeline_delivery` | 0.12 | 1.01 | 0.35 |
| `main_flush_ready_sources` | 0.07 | 0.80 | 0.20 |

A RAW file costs the main thread 10 to 17 times what a JPEG file costs, in each probe; a RAW file with a JPEG beside
it costs 3 to 6 times. Read from the code: `commit()` decides the file's case and makes its rows, and `imported` hands
each observer the source and its preview (`ImportHandOver`, `user_preview`). Guesses why a RAW file costs more: its
preview is larger, so the handlers that draw or scale it take longer; its `Photo` has a development, so making the
photo and its rows does more; the probes also count the time the main thread is not running (below), which is larger
when the workers use more of the processors.

The main thread is not what limits the rate today (target 1), so taking this time off may not raise the files/s by
itself. It is still time of the main thread during an import, which shows as stalls of the window.

### 3. The main thread waits during a RAW import

Measured: on raw1500 the main thread's callbacks take 10.0 s of wall time but 5.8 s of CPU (mean of 60 runs), and
the main loop has 122 stalls of more than 20 ms, 5.2 s in all; on real16k, 36 stalls and 1.1 s. Half of the main
thread's time in its callbacks is spent not running: waiting for a lock, for the disk, or for a processor. Not known
which.

### 4. The CPU that more readers add

Measured above: 4 to 10 readers add 66 to 246 s of CPU, which buys 16% on JPEG files and nothing on RAW files. A
reader reads and hashes its file; the added work may be the readers' own (waiting by spinning, or reading the same
bytes twice), the kernel's for more requests in flight, or the workers', which get files sooner. To find before the
default number of readers is raised for JPEG files: a profile at 4 and at 10 readers on raw1500.

### 5. The JPEG encode of a RAW development

Measured in the same runs: 136 encodes in raw1500 took 118 s with glycin (0.87 s each, against 0.36 s on raw600 with
fewer files in flight). `joe/jpeg-encode-libjpeg` encodes with libjpeg; it is in the fork composite from 956c7a13.

The composite before (ee69c79a, glycin) and after (956c7a13, libjpeg), at 8 readers and 40 workers, the two builds
alternated, one warm-up run per set not counted (measured, mean ± sd, s):

| Set | Runs each | glycin | libjpeg | Change | Container CPU | Time of one encode |
|---|---:|---:|---:|---:|---:|---:|
| raw1500 | 5 | 24.12 ± 0.13 | 22.31 ± 0.14 | -7.5% (t = 21) | 685 to 630 s | 0.71 to 0.11 s |
| rawjpeg1500 | 5 | 21.87 ± 1.76 | 22.10 ± 0.79 | no difference (t = -0.3) | 156 to 154 s | no encodes |
| real16k | 3 | 19.54 ± 0.23 | 19.60 ± 0.30 | no difference (t = -0.3) | 562 to 557 s | no encodes |

The 136 files that are developed (the Pixel 4a's and others whose preview is too small) are the only ones that are
encoded, and their encodes take 82 s less CPU. That moves the whole import of raw1500 by 1.8 s, with the same counts,
so the developed files are part of what sets the rate of target 1 (measured). A guess: the import waits for its
longest files, the developments, more than the counts show.

## The number of workers on rhonas

The rule for an owner build: the highest knee of any set, plus 1 or 2. Only real16k has a knee (32 to 40 workers at 8
or 10 readers); the RAW sets have none in 24 to 64. So 40 to 42 workers, with 8 to 10 readers. The readers are the
larger change (target 4 first).

## In the tools

- `import_workers` in the run's JSON is `Workers.thread_per_cpu_minus_one()`, the size of Shotwell's general thread
  pool (31 on rhonas), not the import's workers. The import's counts are not in the JSON; `stage_most.working` and
  `stage_most.reading` show them only through their peaks.
