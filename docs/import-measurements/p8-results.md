# P8: does the cost of an import depend on the size of the library? (2026-11-30)

Question of `../import-pipeline-design.md` P8 and F18. Script: `p8.sh`. Raw summary: `p8-2026-11-30.summary.txt`.

Setup: build of `origin/wip/full` (the composite with PRs 53 to 58 and `joe/xxh3/04-parallel-hash`), benchmark container on Docker Desktop (arm64 VM, 18 CPUs, 64 GB), library monitor **on**, JPEG corpus (27 KB each, copied into the library). One library lives through the run; between the timed imports it is grown with 7,000 or 10,000 photo imports. Every import is a new launch of the application on the same data directory. The test import is 3,000 photos that are in no earlier import. **One run, no repeats.** The absolute numbers are not those of the 32 thread NVMe machine of Plan 13.

| Photos in the library before | wall of the 3,000 file import | files/s | main thread, ms per file | process CPU, ms per file |
|---:|---:|---:|---:|---:|
| 0 | 3.04 s | 985 | 0.68 | 6.9 |
| 10,000 | 3.62 s | 829 | 0.83 | 7.6 |
| 30,000 | 4.40 s | 682 | 1.10 | 7.9 |
| 60,000 | 6.33 s | 474 | 1.51 | 8.7 |
| 100,000 | 8.87 s | 338 | 2.40 | 9.6 |

The fill imports (7,000 to 10,000 files each, same table in the summary file) follow the same line: 977 files/s at 3,000, 684 at 33,000, 390 at 83,000.

**Result: P8 is not met, by a large margin.** The time per file is 2.9 times as much at 100,000 photos as in an empty library, and it grows about linearly with the size of the library. Two parts:

1. The main thread: 0.68 ms to 2.40 ms per file (+1.7 ms, about +0.017 ms per 1,000 photos). The busy fraction of the main thread is 0.67 to 0.81, so at 100,000 photos it is the limit: 2.4 ms per file is at most about 415 files/s.
2. The CPU of all threads: 6.9 to 9.6 ms per file (+39%). Not attributed yet.

What is not known: which code on the main thread and on the workers grows (candidates: the sorted collections and the views of the library, the monitor, the database); whether the fill order (the library is grown by imports, not made at once) matters; the same on mainline (does the growth come from the changes of the composite?). A profile of `test100000` with `PERF=3`-style recording, and the same run with the monitor off, are the next steps.

Consequence for the design: P8 and P10 (the main thread only commits, in batches) are not details. A cost per file that grows with the library is the largest one that is left at the size of a real library.

## Where it goes (profile of the main thread, same day)

`PERF_TEST=1 p8.sh` records the main thread of each test import (perf, `cpu-clock`, DWARF stacks; the VM has no PMU) and `MONITOR=0` runs with `--no-runtime-monitoring`. Reports of the import window only (start-up, which loads the library, is cut off; the load itself grows: `import_start_s` is 0.06 s with an empty library and 1.6 to 1.8 s with 100,000 photos) are in `p8-profiles/`. One run each; the samples are of one thread, the percentages are of the main thread's samples in the window.

| Library | Monitor | Wall of 3,000 files | `data_collection_add_many` (sorted list merge sort, view add) | `photo_monitor_candidates_for_unknown_file` | `library_photo_import_create` |
|---|---|---:|---:|---:|---:|
| 0 | on | 4.3 s | not in the top 70 | not in the top 70 | 10.8% |
| 100,000 | on | 7.8 s | 15.6% | 8.4% | 4.3% |
| 0 | off | 3.9 s | not in the top 70 | n/a | 11.7% |
| 100,000 | off | 5.1 s | 23.6% | n/a | 8.1% |

(The wall times of this table are with the profiler attached and are 20% to 40% above those of the table above.)

- With the monitor **off** the import is still slower at 100,000 photos (3.9 s to 5.1 s, +30%, against 4.3 s to 7.8 s, +80%, with the monitor on; the profiler is attached in both), so the monitor is **not** the main cause. It is a second cause when it is on: `fetch_by_matching_backing` for every created file (8%).
- What grows on the main thread that has a name: adding the imported photos to the library's sorted collections and views. `sorted_list_add_all` merge sorts with `thumbnail_exposure_time_ascending_comparator`, which asks every photo for its exposure time (`media_source_get_exposure_time_unix`, `g_time_zone_get_offset`, 5% of the samples on their own) on each batch. 15% to 24% of the main thread at 100,000 photos, none at 0.
- **Not explained:** most of the growth of the main thread (1.7 ms per file) sits under frames without symbols (the GLib main loop and libraries without debug info), so the two items above are about a third of it at most. The CPU of the workers (+39% per file) is not profiled.

## Correction, and the effect of the `SortedList` batch insert (same day)

**The corpus was one file size.** The photos of `lib60k` are one 27,542-byte JPEG with other dates, so every photo of the library had the same size, and the monitor's `fetch_by_matching_backing()` (it looks at the library photos that have the size of the new file) compared each new file with the whole library. A real library has many sizes. That part of the numbers above, and "the monitor is a second cause" in the profile section, are an artifact of the test data. `p8.sh` with `PAD=1` gives each staged file 0 to 8 KB of trailing zero bytes (ignored by the decoders), which spreads the sizes. Everything below uses it. The counter "main thread callbacks" does not include what the monitor does (finding F2 of the design), so it did not change with the fix of the corpus; the wall time did.

**`SortedList`.** Branch `joe/gitlab/sorted-list-merge-add` (sorts the new items by themselves and inserts them, instead of merge sorting the whole list for each batch). The build is `wip/full` with that change (`p8-sortadd`) against `wip/full` (`p8-full`). One run of each, except the two small sizes, which were run 5 times each and show the medians: no difference at small sizes. The first single run of the new build at 0 photos read 885 files/s (0.89x), which was noise: the same build varies by about 10% between single runs.

| Photos in the library before | files/s before | files/s after | after / before |
|---:|---:|---:|---:|
| 0 (median of 5 runs) | 989 | 984 | 0.99 |
| 10,000 (median of 5 runs) | 853 | 873 | 1.02 |
| 30000 | 769 | 814 | 1.06 |
| 60000 | 640 | 786 | 1.23 |
| 100000 | 539 | 732 | 1.36 |

The 3,000 file imports that follow the order of the dates (the fill imports, mostly at the end of the list) stay at 1,000 files/s with the change up to 93,000 photos (0.35 to 0.48 ms of main thread per file), against 760 files/s without it. The imports with dates unrelated to the order of the files (the test imports) are the hard case for a sorted list and go from 539 to 732 files/s at 100,000 photos.

After the change `sorted_list_*` and `data_collection_add_many` are not in the profile of the main thread at 100,000 photos (they were 15% to 24% of it). What is left in that profile was measured on the corpus of one size and has to be measured again on the padded one; the growth that is left (732 against about 990 files/s) is not explained.

## Profile of the new build on the padded corpus (same day)

`PAD=1 PERF_TEST=1 MONITOR=1 p8.sh p8-sortadd`, main thread of the 3,000 file import, import window only, library of 0 and of 100,000 photos (reports in `p8-profiles/padded-new.*`). With the profiler attached the import runs at 1,031 and 820 files/s (0.62 and 0.96 ms of main thread callbacks per file).

The main thread is on the CPU for 1.79 s (0.60 ms per file) with an empty library and 3.13 s (1.04 ms per file) with 100,000 photos: +0.45 ms per file. **No function of Shotwell accounts for that growth any more.** `sorted_list_*`, `data_collection_add_many`, `view_collection_add_sources` and the monitor's `candidates_for_unknown_file` are not in the top of the profile (they were 15% to 24% and 13% before the change and before the padding). `library_photo_import_create` went from 15% to 10% of the samples (smaller in absolute terms). The named entries that grow are in the kernel: syscalls (+0.06 ms per file), `futex_wake` (+0.04), softirqs (+0.045, absent at 0 photos) and `_raw_spin_unlock_irqrestore` (+0.05). Most of the samples are frames without symbols (GLib and libraries without debug info), so this says what is not there more than what is.

Not explained, and not looked at: the workers (CPU per file 6.8 to 8.1 ms between 0 and 100,000 photos), why the main thread makes more futex and softirq time with a bigger library (one candidate: more wake-ups of the workers when each step takes longer; another: a heap of 900 MB against 360 MB, the cache and the TLB), and whether this is the VM. A profile of the whole process with symbols for GLib would be the next measurement.

## Whole process profile (same day)

Why the earlier frames had no symbols: on arm64 (Docker Desktop VM) the libraries are built with pointer authentication, and the return addresses of a DWARF call chain keep the signature in their top bits, so they do not match any symbol. Frame pointer chains (`PERF_MODE=fp`, `perf record -g`; the kernel strips the bits; the libraries of Ubuntu 26.04 have frame pointers) resolve Shotwell, GLib, gdk-pixbuf and the Rust of glycin. `PERF_SCOPE=all` records the whole machine (`-a`; `-p PID` did not follow the worker threads in one of two runs, 1 thread of 50) and the thread names tell the processes apart. The same build as above (`p8-sortadd`), padded corpus, monitor on, one run at 0 and one at 100,000 photos, 3,000 file import, import window only. Reports in `p8-profiles/whole-process.*`.

CPU per imported file, by thread name (the numbers of Shotwell's own `process_cpu_s` counter, 6.74 and 8.07 ms per file, match the sum of the `pool-*`, `shotwell`, `zbus`, `gly-global-exec` and `import-*` threads):

| | 0 photos | 100,000 photos | growth |
|---|---:|---:|---:|
| worker threads (`pool-*`) | 5.76 ms | 6.59 ms | +0.83 |
| main thread (`shotwell`) | 0.62 ms | 1.07 ms | +0.45 |
| glycin loader threads (`blocking-*`) | 2.12 ms | 2.21 ms | +0.09 |

Where the growth of the workers is, by library: gdk-pixbuf (the scaling for the thumbnails; 58% of the worker CPU) 3.33 to 3.70 ms (+0.37, +11%), kernel 0.97 to 1.11 (+0.14), libc 0.45 to 0.57 (+0.12), exiv2 0.19 to 0.28 (+0.09), GLib and GIO 0.08 to 0.19 (+0.10). libjpeg went down by 0.03. That is a broad increase of about 10% to 15% of almost everything the workers do, and no function of Shotwell that does more work with a bigger library.

**A confound I cannot remove from this run.** The machine of the benchmark is a Docker Desktop VM that runs other containers (a database, an object store client, health checks). Their processes used 9.0 s of CPU during the import window at 100,000 photos (`mc` alone 4,488 samples, 2.4 cores) and 0.2 s of `mc` in the window at 0 photos; the other processes used about 10 s in both windows. With 17 workers on 18 CPUs (SMT), a different amount of other work on the machine changes the speed of every thread. A part or all of the +10% of the workers can be that and not the library. Repeating the runs, with nothing else running in the VM, would tell.

## On a quiet machine (the other containers of the Docker VM paused)

The runs above shared the machine with a database, an object store client and health checks (the profile of the whole process shows them using 9 s of CPU in one 4 s window). Everything in this section is with them paused. Three runs each of the two builds at 0 and 100,000 photos (`p8-full` is `wip/full`, `p8-sortadd` has the `SortedList` change; padded corpus, monitor on, medians):

| | 0 photos | 100,000 photos | 100,000 against 0 | main thread callbacks per file, 0 and 100,000 |
|---|---:|---:|---:|---:|
| `p8-full` | 917 files/s | 640 | -30% | 0.82 and 1.68 ms |
| `p8-sortadd` | 919 files/s | 842 | -8% | 0.80 and 0.87 ms |

The spread between runs of the same build is about 3%. The 20% to 25% remaining slowdown of the sections above was mostly the load of the other containers.

Upstream master with the bench harness on top (`up-base`, monitor off, one run): 362 files/s with 0 photos, 336 with 10,000, 293 with 60,000 and 205 with 100,000; main thread callbacks 1.36 to 5.99 ms per file. The same run with the `SortedList` change was stopped half way and is not used; the monitor-on runs were not made (upstream scans every known file per created file, so it would hide the change).

**Where the remaining 8% is (reasoning, not a measurement of the cause).** The wall time per imported file goes from 1.09 ms (919 files/s) to 1.19 ms (842 files/s): +0.10 ms. The import is limited by the main thread: its callbacks are busy 80% to 87% of the wall time, and the 17 workers are not (about 6.7 ms of worker CPU per file over 17 threads is 0.4 ms of wall time per file). The callbacks of the main thread grow by 0.07 ms per file (0.80 to 0.87), which is the size of the wall time difference. So the remaining slowdown is the main thread, and the growth of the CPU of the workers is hidden by the parallelism.

The profile of the whole process on the quiet machine (`PERF_MODE=fp PERF_SCOPE=all`, reports in `p8-profiles/quiet.*`) has the CPU per file at 0 and at 100,000 photos: workers 5.79 and 6.68 ms, main thread 0.61 and 1.07 ms, glycin loader threads 2.10 and 2.19 ms. These growths are about twice those of the runs without the profiler (the process CPU counter grows 0.76 ms per file without it and 1.44 ms with it; the import is 21% slower at 100,000 photos with the profiler and 8% without), so they give the places and not the amounts. The main thread: a third of its growth is under `g_signal_emit` (the handlers of the signals of the collections and the views, 0.17 to 0.38 ms), the rest is spread over GLib, the kernel (softirqs, 0.01 to 0.06 ms) and GTK. The workers: `libgdk_pixbuf` stays 58% to 62% of their CPU and no function grows by more than 0.06 ms; the growth is in many small entries of the kernel (`_raw_spin_unlock_irqrestore`, softirqs, extents lookups of ext4) and in `malloc`.

What stops a name from being put on the handlers: the functions of Shotwell itself are missing from the frame pointer call chains, because the binary is built without frame pointers (the libraries of Ubuntu have them). A build with `-fno-omit-frame-pointer` is the next step. Also: samples of the idle task (pid 0) have the name of the process that ran last on the CPU (`docker-init`, `docker` in these files) and have to be left out.
