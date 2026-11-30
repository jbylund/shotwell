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
  `TIMELINE=1` writes the CPU use every 0.25 s, `KEEP_THUMBS=1` keeps the thumbnails and the
  database of the run.
- `timeline.py`, `sampler.py`: the CPU timeline and a per process CPU sample.
- `buckets.py`, `tids.py`, `stacks.py`, `callers.py`: reports on a perf data file (CPU by thread
  type, by thread, inclusive by function for the main thread, callers of a function).
- `cmp.c`, `cmp.py`, `pick.py`, `sbs.c`, `tags.py`: compare the thumbnails and the tags of two runs
  that kept their output (pixel difference, dimensions, a side by side picture of the worst photo).
- `readscale.py`: cold read speed of a set of files by buffer size and thread count.
- `touched.py`: which part of a file a metadata or preview read leaves in the page cache.

The corpora were hard links of files of a real library (the originals are never opened for
writing; the sources are mounted read-only). They are not in the tree.
