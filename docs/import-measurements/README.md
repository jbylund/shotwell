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

## Populating a library for an experiment (for agents)

When an experiment needs a library of a given size (library-size curves, the monitor's scan, the cost of a sorted collection), **do not fill it with imports**. A fill of 100,000 photos takes hours on the upstream import and measures nothing you asked about. Seed the database.

1. **Use `seed-library.py` (`p8.sh` with `SEED=1`).** One real import of 300 photos lets the build write its own rows; the script then copies those rows up to N, with hard links of a template JPEG as the files. The columns are the build's own, so it works for every build without knowing its schema. It takes seconds for 100,000 photos.
2. **Make the seed look like a real library on every property the code under test looks at.** Check each against a database a real import wrote (`select count(distinct filesize), count(distinct event_id), min(exposure_time), max(exposure_time) from PhotoTable`), not against what you think it is:
   - **file sizes**: the same spread as the real library (8,192 sizes). The monitor looks up an unknown file by size, so with 4,096 sizes instead of 8,192 the import at 100,000 photos was **2 times as slow** (632 against 1,206 files/s). A seed with one size is worse (P8 first run).
   - **dates** (`exposure_time`): spread over the years the real one has, in an order unrelated to the order of the rows; the sorted collections react to it.
   - **MD5s**: unique (the known-file index loads them); **events**: a realistic number; **timestamp** (file mtime) equal to the row's, or the monitor sees every file as changed.
   - The files must exist with the sizes and mtimes of the rows, or the monitor takes the photos offline. Hard links of a few thousand variants do this without the disk space.
3. **Validate the seed against the properties of a real library, not against a fill.** The libraries that p8.sh fills from the corpus are **not** realistic: 60,000 of 103,000 photos have the date 1990-01-01, one event holds 10,000 photos, and there are 12 folders. The sorted collections hardly have to sort them, so a curve on a filled library is flat (v2: -20% from 0 to 100,000 photos) where one on a library with spread dates is not (v2 seeded: about -57%). Compare the distributions of the seed with a real user's library (dates by year, photos per event, photos per file size, folders, which columns are null) and, if you also run a fill, say how it differs. A seed that matches a fill is not a proof that it is right. Seed rows copy the build's own sample row: a column that the build leaves null (the v2 import writes no MD5) stays null.
4. **Say what the seed does not have** (here: no thumbnail files for the seeded photos) and do not use it for an experiment that reads them.
5. **One seed for every build of a comparison**, and the same test files for every build. Interleave the builds and repeat at least 3 times; one 3,000 file run includes ramp-up and tail.
