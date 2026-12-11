# Measuring start-up time

The start-up of the application against the size of the library: `docs/import-measurements/run-startup.sh` (the work is `startup.sh`, inside the benchmark container). Background and results: `docs/startup-time-notes.md`. The library has to look like a real one: `.agents.d/populating-libraries.md`. How to profile: `.agents.d/profiling.md`.

## Use it

```
docs/import-measurements/run-startup.sh list                            # the snapshots there are
docs/import-measurements/run-startup.sh snapshot BUILD NAME SIZE        # make one (minutes at 1,000,000 photos)
docs/import-measurements/run-startup.sh run BUILD NAME [REPEAT]         # one line per run: import_start_s
OUT=DIR MONITOR=0 PERF_STARTUP=1 IMAGE=shotwell-bench:p8dbg ...         # results folder, monitor off, a profile of the main thread
```

- **A snapshot is the same library for every build.** It is made once, by one build (`up-base50284cf0`, so the rows are the ones upstream writes), as 300 real imported photos plus the rows and files of `seed-library.py`. Every run copies it (hard links for the files, a copy of the database: about 1.4 s at 50,000 photos) and starts the build under test on the copy. Snapshots there now: `up-100000`, `up-500000`, `up-1000000` (made by upstream, with 30 photos to an event), and `test50k` for a quick check. Use the same snapshot for every build of one comparison.
- **`import_start_s`** is the time from the start of the process to the start of the one-file import that the run does: the library is read, the window and the pages are built, the monitor is on (`MONITOR=0` for the monitor off). It is not the time until a window is on the screen. `copy_s` is the copy of the snapshot and is not part of it.
- **Alone on the machine.** `run-startup.sh` takes `/tmp/shotwell-bench.lock` for every run, as the other benchmarks do (`flock`, or Python's `fcntl.flock` where there is no `flock`, as on a Mac). Do not run anything heavy while a measurement runs, and say in the notes if a run was disturbed. A build under test is built as in `.agents.d/profiling.md` and `library-size-handoff.md` (`build-aux/bench/build.sh`; upstream based changes with `--overlay joe/bench`).
- **At least 3 runs, builds interleaved, in rotating order**; the noise of `import_start_s` at 50,000 photos was 0.01 to 0.05 s (two runs of each of two builds), so at 500,000 and more a difference of 3% or more is not noise, but say what the spread was.
- **Profile of the start-up window:** `PERF_STARTUP=1 IMAGE=shotwell-bench:p8dbg`; the profile covers the main thread from the start of the process to the start of the import, which is the window itself (cut it with `perf report --time` from the first sample time to the first sample time plus `import_start_s` if you also profile the import).

## Caveats

- The test runs in a headless Wayland session, with no thumbnails of the seeded photos, with the database on the container's file system. It measures until the library is ready, not until a window is shown.
- **The number of events matters as well as the number of photos** (every event is a row of the sidebar). The seeded snapshots have 30 photos to an event (a library of 1,003,000 photos: 36,085 events). The start-up numbers of 2026-12-01 in `startup-time-notes.md` were measured on libraries that had also had test imports of 3,000 photos with scattered dates, about 1,000 new events each, so they have more events than a snapshot of the same size and are not exactly comparable to results of this harness.
- The snapshot's paths are absolute (`/work/startup-home/...`): one run at a time, which the lock makes sure of.
