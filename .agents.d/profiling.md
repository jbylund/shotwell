# Profiling and measuring

- **Use an image with debug symbols and `perf`.** The benchmark image (`build-aux/bench/Dockerfile`) installs `linux-perf` and the `-dbgsym` packages of GLib, GTK and SQLite. Without them the frames of the GLib main loop and of SQLite are unnamed, and most of the growth of a profile sits under them. Debug files are read only by `perf report`; they do not change the speed of a run. If a profile shows `[unknown]` frames of a library, add its `-dbgsym` package to the Dockerfile instead of working around it.
- **Profile the thing you measure.** `p8.sh` with `PERF_TEST=1` records the test import (`PERF_SCOPE=all` for the worker threads too). Take the profile at the size where the effect is large, and a plain run at the same size to compare.
- **Ablate before you explain.** Switch one suspect off (`MONITOR=0`, one seed property changed) and re-measure; a share in a profile is not a share of the wall time.
- **A claim is measured, read from the code, or a guess**, and says which. Interleave builds, 3 runs at least. See `populating-libraries.md` for the library.
