# Import measurements, 2026-11-30

Scripts behind section 13 of `../import-performance-plan.md`. They were run in the benchmark
container of `build-aux/bench/` (image `shotwell-bench`, plus a layer with `libjpeg-dev`, and one
with `linux-perf` for the profiles) on a 32 thread machine (16 cores, SMT), NVMe.

- `scenario.sh BUILD FILLERS OUT_PREFIX`: one headless import with the library monitor **on** (the
  harness of `build-aux/bench/run-in-container.sh` turns it off with `--no-runtime-monitoring`).
  `FILLERS` empty files are created in the library folder first. The source is mounted at
  `/photos`. Environment: `EVICT=1` evicts the source from the page cache first (needs
  `build-aux/bench` mounted at `/bench`), `PERF=1` records the process tree with perf (system-wide
  call graphs, needs `--privileged`), `PERF=2` records the main thread only with DWARF unwinding,
  `PERF=3` records the process tree with DWARF call stacks (libc and exiv2 have no frame pointers; a big file), `INPLACE=1` imports files that are in the library folder already (no copy, as for a library that is imported in place), `TIMELINE=1` writes the CPU use every 0.25 s, `KEEP_THUMBS=1` keeps the thumbnails and the
  database of the run.
- `timeline.py`, `sampler.py`: the CPU timeline and a per process CPU sample.
- `buckets.py`, `tids.py`, `stacks.py`, `callers.py`: reports on a perf data file (CPU by thread
  type, by thread, inclusive by function for the main thread, callers of a function).
- `cmp.c`, `cmp.py`, `pick.py`, `sbs.c`, `tags.py`: compare the thumbnails and the tags of two runs
  that kept their output (pixel difference, dimensions, a side by side picture of the worst photo).
- `leafcallers.py`, `openers.py`: who calls the hot code in libc, and who calls an exiv2 open, from a DWARF perf file. `dbdiff.py`: compare the databases of two runs (the equivalence check).
- `readscale.py`: cold read speed of a set of files by buffer size and thread count.
- `touched.py`: which part of a file a metadata or preview read leaves in the page cache.

The corpora were hard links of files of a real library (the originals are never opened for
writing; the sources are mounted read-only). They are not in the tree.
- `floorbench.c`: the floor, measured: per file, read it once in 1 MB blocks, XXH3 it, and decode the JPEG (or the embedded preview of a RAW file) at the smallest scale that covers a 512 x 341 thumbnail, on N threads. Nothing else. Build: `gcc -O2 floorbench.c -I<repo>/vapi -I<repo>/third-party/xxhash $(pkg-config --cflags --libs glib-2.0 libraw) -ljpeg -lpthread`; run: `floorbench jpg|raw|full THREADS EVICT LISTFILE`; for `jpg`, `FLOOR_STEPS` (a sum of 1: scale the decode to the three thumbnails and encode each as the import does, 2: write the three thumbnails as files, 4: copy the source file) and `FLOOR_COPY_DIR` add the work the import does for a JPEG to the floor, which is read, hash and decode and nothing else without them; `full` also copies each file into `$FLOOR_COPY_DIR` and develops each DNG file (libraw demosaic and a quality 90 JPEG), which is what the import does to a RAW file: the floor of a RAW import.

## P8 runs, thread samples and main-thread profiles

- `p8.sh BUILD OUT SIZE`: the P8 scenario (a library of SIZE photos seeded by `seed-library.py`, then a test import of `TEST_N` files of `TEST_SET`); its header lists the environment. `PROBE_TEST=1` writes the process's memory every second and the machine's vmstat and stat around the import; `THREADS=1` (with `PROBE_TEST` or `PERF_TEST`) samples each thread's CPU, state and wait channel every 50 ms (`threads.py`); `STACKS=1` takes `eu-stack` snapshots of every thread; `PERF_TEST=1` records the main thread (`PERF_SCOPE=main`) or the machine (`all`), with `PERF_STACK` bytes of stack per DWARF sample.
- `pairs.sh OUT N SPEC...`: N runs of each spec (`LABEL=BUILD` or `LABEL=BUILD:VAR=VALUE,...`), the order rotated each run, each under the bench lock; `REPO` is the repository, `IMAGE` the image (`shotwell-bench:p8`), `PRIV=1` adds `--privileged` for perf. It prints `@lanrun progress` lines, so it runs as a lan_runner job, and ends with `pairs-summary.py`.
- `pairs-summary.py DIR`: medians of files/s, main thread ms per file and busy share, CPU per file, peak memory and bytes written, with the exact rank test of `rank.py` for each.
- `threads-import.py DIR`, `threads-report.py FILE`: from the thread samples, in the import's window: the machine's idle share and the CPUs of the workers and of the main thread. `stacks-report.py DEPTH FILE...`: the snapshots grouped by their top frames.
- `mainmerge.py WINDOW_RE SCRIPT[@SECONDS]...`: several runs' `perf script --show-mmap-events` of the main thread, each cut to its import (`@wall_s`), merged: what the main loop ran, self and inclusive time, and with `MAINMERGE_BELOW=FUNC,...` what runs below a function (GLib's signal frames left out, so the handlers show).
- `prof-image/Dockerfile`: `shotwell-bench:p8prof`, the image with perf, elfutils and the debug symbols of glib, libc, libgee, cairo, pixman, gexiv2 and exiv2 (the archive had none under the names tried for SQLite and GTK 4). Main-thread profiles need an x86_64 host: on arm64 the return addresses carry pointer authentication bits, and perf's DWARF unwinding stops after a few frames.

How to populate a library for an experiment: `.agents.d/populating-libraries.md`.
