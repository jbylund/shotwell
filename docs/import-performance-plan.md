# Import performance plan

Status: proposal. All findings come from reading the code and have not been measured. Phase 0 exists to measure them.

See also `import-pipeline-design.md`: the properties a from-scratch import pipeline should have (one read per byte, metadata once, one scaled decode, bounded memory, constant cost per file), with references to the measurements in section 13, and a migration path from this plan.

## 1. Goal

When importing raw photos, keep the bottleneck resource busy all the time, and decode each raw file at most once.

Disk IO and decoding run at the same time in a pipeline, so the slowest of the two sets the pace:

```
T_import ≈ max( T_read_source,  T_write_dest,  Σ decode_cpu / N_cpus )
           + one file's time through the pipeline
           + batched DB commit time
```

If the source and the destination are on the same device, the read and write terms are added together, because they share bandwidth.

"Decode at most once" covers the full raw decode, i.e. the full-resolution development step. With the default developer (`CAMERA`, which falls back to `EMBEDDED`), import should need **zero** full raw decodes. Thumbnails and the developed image both come from the JPEG preview that is embedded in the raw file. One full raw decode is needed only when the developer resolves to `SHOTWELL`. That happens when the user picks it, or when the largest embedded preview is smaller than `MIN_EMBEDDED_SIZE` (1024 px, [Photo.vala:210](../src/Photo.vala#L210)).

### Scope

**Raw formats.** One benchmark import contains all of these formats together:

| Format | Brand | Why include it |
|---|---|---|
| `.orf` | Olympus / OM System | Primary body: OM-1. LibRaw must be recent enough to support the OM-1; Ubuntu 26.04 has LibRaw 0.21.5. |
| `.nef` | Nikon | Primary body: D600 (24 MP). |
| `.cr2` | Canon (bodies up to about 2018) | Primary body: SL1 (100D, 18 MP) or SL2 (200D, 24 MP). Both write CR2. |
| `.cr3` | Canon (2018 and later) | All current Canon bodies. It uses a different container (ISO-BMFF), so the metadata and preview path is different. |
| `.arw` | Sony | The largest share of full-frame mirrorless users. |
| `.raf` | Fujifilm | Large user base. Demosaicing X-Trans files is slow, so these files test the CPU-bound path. |
| `.rw2` | Panasonic | Large user base among Micro Four Thirds and video users. |
| `.dng` | Pentax, Leica, phones, converted files | Phone DNGs often have small embedded previews, so they test the `SHOTWELL` development path. |

Also include RAW+JPEG pairs from the three primary bodies.

**Source device: an SD card.**

- The D600, SL1 and SL2 use UHS-I cards. The OM-1 supports UHS-II.
- In practice, the reader often limits the speed more than the card does. Built-in laptop readers and USB 2 readers deliver about 20–40 MB/s. Good UHS-I readers deliver about 80–90 MB/s. UHS-II readers deliver about 250 MB/s.
- One raw file is about 15–30 MB, so at 40 MB/s the source supplies only 1–3 files per second. **When the embedded preview is used, reading from the card is expected to be the bottleneck.**
- The most important rule is therefore: read each source byte exactly once, sequentially, in large blocks.
- Measure your own reader one time, with a cold cache: `dd if=<file on card> of=/dev/null bs=4M`. Use the result to set the throttle tiers in 3.5.

**Library location** (the destination of the copy). This is the directory that Shotwell copies imported files into: *Preferences → Library location*, `~/Pictures` by default. Its speed is the `T_write_dest` term. On an internal SSD, the write term is very small. If the library is on a network host, the network becomes a second IO limit: gigabit Ethernet gives about 110 MB/s, and Wi‑Fi is often much less. The design gives the destination its own IO stage, so it works with both. The benchmark uses a local container volume.

**Import paths.** The main path is *File → Import From Folder* (`FileImportJob`), which the user normally uses. Section 12 covers the second path: importing from the camera page in the sidebar (`ImportPage` and gPhoto, including SD cards that appear as a "mass storage camera"). It comes after the folder-import work.

**Out of scope for now:** video and non-raw formats. Several of the fixes below help those cases too.

## 2. Current pipeline

For each raw file, imported with copy-to-library, default developer, no JPEG sibling:

| # | Where | Thread | Work |
|---|---|---|---|
| 1 | `PrepareFilesJob.prepare_file` ([BatchImport.vala:1813](../src/BatchImport.vala#L1813)) | **one feeder thread for the whole batch** | `md5_file` reads the whole source file (**source read #1**). exiv2 parses the metadata and computes the hash of the embedded thumbnail. |
| 2 | `PreparedFileImportJob.execute` ([BatchImport.vala:1965](../src/BatchImport.vala#L1965)) | N‑1 workers | `LibraryFiles.duplicate` copies the file (**source read #2** and one destination write). |
| 3 | `Photo.prepare_for_import` → `PhotoFileInterrogator` ([Photo.vala:1159](../src/Photo.vala#L1159)) | worker | `RawSniffer` runs libraw `open_file` and `adjust_sizes_info_only`, and exiv2 parses the metadata again. `md5_file` reads the copied file (**destination read #1**). This read is unnecessary. `exif_only_md5` is always null ([BatchImport.vala:1839](../src/BatchImport.vala#L1839)), so the check that skips the hash ([Photo.vala:1191](../src/Photo.vala#L1191)) is never true. |
| 4 | `ThumbnailCache.generate_for_photo` ([ThumbnailCache.vala:311](../src/ThumbnailCache.vala#L311)) | worker | libraw opens the file again and runs `unpack_thumb` (cheap). If that step fails, it does a full `unpack` and `process`. |
| 5 | `on_import_files_completed` → `photo.set_raw_developer(d, false)` ([BatchImport.vala:1072](../src/BatchImport.vala#L1072)) | **GTK main thread** | `is_raw_developer_available` reads the metadata and the previews. `develop_photo(EMBEDDED)` ([Photo.vala:669](../src/Photo.vala#L669)) extracts the preview, writes a JPEG, and writes the metadata into that JPEG. |
| 6 | `import_developed_backing_photo` ([Photo.vala:638](../src/Photo.vala#L638)) | **main thread** | Runs the interrogator on the new JPEG with `GET_ALL`. `JfifSniffer` → `GlycinSniffer.sniff` then does a **full JPEG decode** to get the dimensions only ([GlycinSupport.vala:152](../src/photos/GlycinSupport.vala#L152)), followed by an exiv2 parse and an md5 of the JPEG. |
| 7 | `set_raw_developer` → `get_prefetched_copy()` ([Photo.vala:844](../src/Photo.vala#L844)) | **main thread** | **Full JPEG decode #2.** The result is discarded right away by `discard_prefetched()` ([Photo.vala:875](../src/Photo.vala#L875)). |
| 5′ | Same as step 5, when the developer resolves to `SHOTWELL` | **main thread** | **Full-resolution libraw demosaic**, then a JPEG encode, then steps 6 and 7. |
| 8 | RAW+JPEG pairs: `add_backing_photo_for_development(CAMERA, bpr)` with `notify=true` ([BatchImport.vala:1058](../src/BatchImport.vala#L1058)) | main thread | It looks like this calls `notify_altered`, which schedules `generate_thumbnails` on the main loop: another full JPEG decode, which overwrites thumbnails that already exist. Verify this. |

Other observations:

- Duplicate detection (`Photo.is_duplicate` and the related lookups in `process_prepared_files`) queries the database on the main thread, once per file.
- About N‑1 workers copy at the same time. On an SD card these reads interleave, which can lower sequential throughput.
- `import_workers` limits outstanding jobs to N‑1 ([BatchImport.vala:428](../src/BatchImport.vala#L428)), and that limit covers import jobs and thumbnail-writer jobs together.

### Hypotheses for Phase 0 to confirm or reject

- **H1:** Main-thread work (steps 5–8) limits throughput to about one core, and the UI stalls while it runs.
- **H2:** For imports larger than the page cache, the source file is read twice from the SD card (steps 1 and 2). This doubles the IO-bound term.
- **H3:** When a body's embedded preview is smaller than 1024 px, the `SHOTWELL` path (5′) costs much more than anything else, and all of it runs on the main thread. For each body, check the largest preview with `exiv2 -pp <file>`. Nikon and Canon DSLRs usually embed a large preview, but verify this.

## 3. Phase 0 — benchmark harness and profiling

This phase is the base for everything else. Do not change the pipeline until it is in place.

### 3.1 Build environment: Ubuntu 26.04 container

Ubuntu 26.04 provides almost all dependencies. These versions were checked with `apt-cache policy` in `ubuntu:26.04`:

| Dependency | Required by `meson.build` | Ubuntu 26.04 |
|---|---|---|
| gtk4 | ≥ 4.22 | 4.22.4 ✅ |
| glycin-2 | any | 2.1.5 ✅ |
| libraw | ≥ 0.13.2 | 0.21.5 ✅ |
| webkitgtk-6.0, libportal-gtk4, gee, valac, meson | — | ✅ |
| **gexiv2-0.16** | ≥ 0.15.0 | **0.14.6 ❌** |

Build gexiv2 from source in the image, pinned to a tag or commit. The upstream Flatpak manifest does the same: it builds gexiv2 from git `main` ([flatpak/org.gnome.Shotwell.json](../flatpak/org.gnome.Shotwell.json)).

Deliverables:

- `build-aux/bench/Dockerfile`, based on `ubuntu:26.04`. It installs the build dependencies, builds gexiv2, and installs weston, dbus, exiv2 (the CLI) and libraw-bin.
- `build-aux/bench/build.sh`: builds Shotwell with `-Dbenchmark=true` (see 3.3) in a build directory inside the container.

On macOS, Docker runs an arm64 Linux VM. Keep the corpus and the library on a container volume, not on a bind mount from macOS, because virtiofs makes IO measurements meaningless.

### 3.2 Headless run

- Run Shotwell (GTK4) under `weston --backend=headless`, or under `xvfb-run` if the X11 backend works. Wrap it in `dbus-run-session`.
- Set `GSETTINGS_BACKEND=memory`. Use a fresh `--datadir` for each run, and pass `--no-runtime-monitoring`.
- **Risk:** glycin decodes images in a bubblewrap sandbox, and that sandbox may fail in an unprivileged container. Raw decoding uses libraw directly, but JPEG sniffing and decoding go through glycin. Test this early. If it fails, find a container configuration that lets bubblewrap create namespaces, or a glycin option to run without the sandbox.

### 3.3 Benchmark entry point

Add a developer-only mode. Enable it with a meson option `benchmark` (default `false`), so that it is not visible to users. Use a CLI flag `--benchmark-import DIR`. The mode does these steps:

1. Turn off the welcome dialog, and start the library window as normal.
2. Queue one `BatchImport` with `FileImportJob(DIR, copy_to_library = true)`.
3. When the import is complete, write one JSON object to stdout, then exit. Exit with status 0 only if every file imported correctly.

The JSON contains:

- the wall time, the file count, and the bytes imported;
- the time for each stage, totalled across threads, together with the wall time when each stage was active;
- the time spent in main-thread import callbacks;
- these counters, held in atomic integers and compiled in only when `benchmark` is enabled:
  - full raw decodes (`RawReader.unscaled_read`, and the non-thumbnail path of `scaled_read`)
  - libraw opens
  - embedded-thumbnail extractions
  - full glycin decodes (`GlycinReader`, `GlycinSniffer`)
  - JPEG encodes
  - exiv2 parses and writes
  - bytes read from the source directory
  - bytes read from the library directory
  - bytes written

Code already wrapped in `#if MEASURE_IMPORT` can become part of this mode.

### 3.4 Corpus

- Collect sample files from raw.pixls.us for each format in the scope table, checking the licence of each file. Use your own files from the OM-1, D600 and SL1/SL2 as the primary samples. Include:
  - at least one file whose embedded preview is smaller than 1024 px, so that the `SHOTWELL` path is tested (phone DNGs are likely candidates);
  - RAW+JPEG pairs from the primary bodies.
- `make-corpus.sh SEED N` makes N files by copying the samples in turn. Each copy must be **unique**, or duplicate detection skips it. To make it unique, change an EXIF tag, for example `exiv2 -M"set Exif.Photo.ImageUniqueID <n>"`. Also set a different `DateTimeOriginal` for each copy, so that the events are realistic.
- **Size:** choose N one time, so that the *baseline* import takes about 60 s in the SD-throttled mode on the reference machine. At 40 MB/s, 60 s is about 2.4 GB, which is roughly 100–150 files. After that, do not change N, so that results stay comparable.
- Do not keep the corpus in git. Write a manifest of the sample URLs with their checksums, and cache the generated corpus in CI. Your own camera files stay local, outside the manifest, unless you choose to publish them.

### 3.5 Simulating an SD card

CI cannot use a real card. Run the benchmark in these modes:

| Mode | Read cap | What it measures |
|---|---|---|
| `unthrottled` | none | CPU and main-thread efficiency. The cost of decoding appears here. |
| `sd-slow` (**the default for the ~60 s target**) | 40 MB/s | A typical built-in or USB 2 card reader. The most common real case. |
| `sd-fast` | 90 MB/s | A good UHS-I reader. |
| `sd-uhs2` | 250 MB/s | An OM-1 card in a UHS-II reader. At this speed, CPU work can become the bottleneck again. |

When you know your reader's measured speed (see Scope), use it for `sd-slow`.

To apply the cap, use `docker run --device-read-bps`, cgroup v2 `io.max`, or `dm-delay`/`dm-throttle` on a loop device. Find out which of these works with buffered reads in the CI environment. If none works, add a rate limiter that only the benchmark uses, at the single read stage from Phase 2.

From time to time, also run the benchmark by hand with a real SD card. To get cold-cache numbers, run `echo 3 > /proc/sys/vm/drop_caches` before each run. This needs privileges. In CI, use the byte counters instead.

### 3.6 Lower bound, measured in the same run

The harness also measures:

- `T_read`: the time for `cat corpus/* > /dev/null` at the same throttle level, with a cold cache when possible;
- `T_decode`: the libraw decode time for each file in the `SHOTWELL` subset (use `dcraw_emu` from `libraw-bin`), divided by N_cpus.

It reports `efficiency = max(T_read, T_write, T_decode) / T_import`. The target is ≥ 0.85.

### 3.7 Profiling

- Use the stage timers and counters first. They work everywhere, CI included.
- For hotspots, use `perf record -g` plus flamegraphs, or `sysprof`, which understands the GLib main loop. Run these on a real Linux host or in a privileged container. `perf` does not work well under Docker Desktop.
- Add sysprof marks at the stage boundaries, so that each thread's timeline shows its stages.

### 3.8 CI job

- Build the image, generate or restore the corpus, and run the benchmark in the `unthrottled` and `sd-slow` modes. Store the JSON as an artifact.
- **Fail the job** on the deterministic counters, not on wall time:
  - full raw decodes ≤ the count of files that need `SHOTWELL` development (after Phase 1; zero for the default developer)
  - full glycin decodes during raw import = 0 (after Phase 1)
  - source bytes read ≤ 1.05 × corpus bytes (after Phase 2)
  - destination re-reads = 0 (after Phase 2)
  - main-thread time per file ≤ a small budget, for example 5 ms (after Phase 3)
- **Report, but do not fail on,** wall time and efficiency. Optionally, fail on a large drop against a stored baseline.

## 4. Phase 1 — quick wins

These changes are small and independent, so they can be measured one at a time. Section 8 maps each one to a merge request.

1. **Stop the second hash of the copied file.** Change the check at [Photo.vala:1191](../src/Photo.vala#L1191) to depend on `full_md5` only. `thumbnail_md5` can be null legitimately (when the file has no EXIF thumbnail), and `exif_md5` is never set. As an alternative, pass a "precomputed" flag. Confirm that `RawSniffer` and `JfifSniffer` then use their fast paths.
2. **Stop the prefetch decode during import.** Give `set_raw_developer` a parameter, or add a separate import-time path, so that it does not call `get_prefetched_copy()` or `discard_prefetched()`.
3. **Get the size of the developed JPEG from its header.** In `import_developed_backing_photo`, sniff with `NO_MD5`, which uses `JfifSniffer.fast_sniff` (a SOF marker parse). Check whether `BackingPhotoRow` needs an md5. It appears not to.
4. **Move development off the main thread.** Do the `EMBEDDED` or `SHOTWELL` development in `PreparedFileImportJob`, working on the `PhotoRow` and `BackingPhotoRow` before the `LibraryPhoto` exists. The main thread then only inserts the rows. This removes steps 5–7 from the main thread.
5. **Stop the extra thumbnail generation for pairs.** Use `notify=false` when the camera JPEG is attached at import.
6. **Do one decode for SHOTWELL development.** When development is necessary, make the thumbnails from the same developed pixbuf. Do not do a separate thumbnail read.
7. **Get JPEG dimensions without a decode** in other places too. `GlycinSniffer.sniff` currently decodes a full frame. It applies to JPEG imports, not raw imports, but it is cheap to fix together with item 3.

Expected effect: H1 and H3 go away. Throughput should then be limited by the worker pool or the source IO. Measure after each item.

## 5. Phase 2 — single-read pipeline

Read each source file once. Produce everything else from that one buffer.

```
scan ─▶ READ (IO pool, per source device) ─▶ hash while reading ─▶ duplicate check (in-memory index)
                                                   │
                          ┌────────────────────────┴────────────────────────┐
                          ▼                                                 ▼
             WRITE to library (IO pool, dest device)        ANALYZE (CPU pool, N threads)
                                                            exiv2 from buffer, libraw open_buffer,
                                                            dims/metadata/preview → PhotoRow,
                                                            thumbnails, backing JPEG bytes
                          │                                                 │
                          └──────────────▶ WRITE thumbs + backing ◀─────────┘
                                                   │
                                                   ▼
                                COMMIT (main thread, batched DB txn + collections)
```

- **Read stage:** 1–2 threads for an SD card, with large sequential reads (1–4 MB). The md5 is computed while the data is read, so it adds no IO. A byte-budget semaphore, for example 1 GB in flight, gives backpressure. [threads/Semaphore.vala](../src/threads/Semaphore.vala) already exists.
- **Duplicate index:** at the start of the import, load the md5 values of all library, trash and offline photos into memory. Remove the per-file database queries from `process_prepared_files`. Keep the current behaviour for trashed and offline duplicates (untrash, mark online).
- **RAW+JPEG pairs:** read and process both files of a pair as one unit.
- **Bindings needed:**
  - `GRaw`: bind `libraw_open_buffer`.
  - gexiv2: `open_buf`, which already exists.
  - glycin: load from bytes. Check that the API exists.
- **Fallback if the buffer APIs are a problem:** write first, then analyze from the destination file while it is still in the page cache. The source is still read once, but the IO and CPU stages are joined more closely.
- When files are imported in place (no copy), the read stage does the hash and analysis, and there is no write stage.

**Status (2026-11-30):** C1 exists (`open_buffer` is in `vapi/libraw.vapi`, and `PhotoMetadata.read_from_buffer` is the exiv2 side). `ByteBudget` (`src/threads/ByteBudget.vala`, from the camera pipeline work) is the byte-budget part of C4 but cannot be cancelled. C2 to C6 are not built; the import still reads each file 2.3 times (section 13.3). Measurements of the current pipeline, and what they change in this plan, are in section 13.

## 6. Phase 3 — scheduling and main thread

- Use separate pools: an IO pool for each device (source, destination) and a CPU pool of N threads. Replace the shared N‑1 limit.
- The main thread does only batched commits: one DB transaction per batch, plus `import_many` and event generation, which is already batched in `flush_ready_sources`. It must not do decodes, file IO or per-file database queries.
- **Ordering:** give each file a sequence number at scan time. A reorder buffer before commit keeps the display order the same as now (the order the user selected).
- **Cancellation:** keep the current cleanup behaviour. Delete partial copies and remove inserted rows on abort (`ReadyForImport.abort`, `import_failed`).

## 7. Phase 4 — optional

- **Defer `SHOTWELL` development:** run it at low priority after the import, or when the photo is first viewed. The code supports on-demand development already ([Photo.vala:3438](../src/Photo.vala#L3438)). This makes the import itself IO-bound even for bodies with small previews. The cost is a slower first view. Make it configurable.

## 8. Upstreaming strategy

Upstream is GNOME GitLab (`GNOME/shotwell`). The aim is a series of small merge requests (MRs). Each MR must be reviewable on its own, be tested, and either change no behaviour or change it in one narrow way that is easy to check.

### 8.1 Rules for every MR

- **One concern per MR.** Do not mix a refactor and a behaviour change in the same MR.
- **Measured.** The MR description gives the benchmark counters and times before and after the change (from the harness in Phase 0), even if the harness itself is not upstream.
- **Tested in the repo's own style.** Tests in [test/meson.build](../test/meson.build) are small executables. They compile the real source files, through symlinks in `test/<area>/`, together with stub files for the rest of the application, and they are registered with `test()`. [test/jfif/](../test/jfif/) is the model to follow. New components must be written so that this works: their dependencies are explicit, and they do not need `AppWindow`, the database singletons or `LibraryPhoto.global`.
- **Small test data.** Upstream will not want 25 MB raw files in git. Unit tests use small files: tiny DNGs, which we generate, plus the JPEGs that already exist in `test/`. Tests that need real camera raws stay in the benchmark harness. This is an open question for the maintainers.
- **Start with an issue.** Before the first code MR, open an issue that contains the Phase 0 measurements and an outline of this plan, so that the maintainers can agree on the direction, in particular the parallel pipeline and the feature switch.

### 8.2 MR sequence

**Track A — measurement.** No behaviour change. It may stay out of tree if upstream declines it.

| MR | Content | Tests |
|---|---|---|
| A1 | Counters and stage timers behind `-Dbenchmark=true` (default off), plus `--benchmark-import` | Build with the option on and off in CI |
| A2 | `build-aux/bench/`: Dockerfile, corpus script, headless runner, throttle modes | The CI job in 3.8 |

**Track B — fixes in the current pipeline.** Each MR is independent and has value on its own.

| MR | Content (Phase 1 item) | Tests |
|---|---|---|
| B1 | Skip the second hash when the md5 is already known (item 1) | Unit test: a sniffer with `NO_MD5` does not read the whole file. Benchmark: destination bytes read drop by 1× |
| B2 | JPEG dimensions from the header, in the backing-JPEG sniff and in `GlycinSniffer` (items 3, 7) | Extend `jfif-support-test`: the header dimensions equal the decoded dimensions for every test JPEG, including EXIF-rotated and progressive JPEGs |
| B3 | No prefetch decode on the import path (item 2) | Benchmark counter: glycin decodes per raw file drop by 1 |
| B4 | `notify=false` for RAW+JPEG pairs at import (item 5) | Benchmark counter. Manual check that the pair's thumbnails are still correct |
| B5a | Refactor: extract the development logic into a pure function, roughly `develop(raw_path, developer) → (BackingPhotoRow, bytes)`, with no `Photo` instance. No behaviour change | New unit test on small DNG samples: the output is the same as the current path |
| B5b | Call that function from the worker thread at import, not from the main thread (items 4, 6) | Benchmark: main-thread time per file. Equivalence test (8.3) |

**Track C — new pipeline components.** Each MR adds one component with unit tests. A component is not used, or is used only behind a switch, until C6.

| MR | Component | Tests |
|---|---|---|
| C1 | `GRaw.Processor.open_buffer` binding | Decoding from a buffer gives the same pixels as decoding from the file |
| C2 | A reader that reads the file once in large blocks and computes the md5 while it reads | Its hash equals `md5_file`. Reads count once. Cancellation |
| C3 | In-memory duplicate index | The results equal the `PhotoTable` duplicate queries on a test database (follow the `DatabaseTable` test) |
| C4 | Pipeline primitives: bounded queue, byte-budget semaphore, reorder buffer | Pure logic tests: ordering, backpressure, cancellation, error propagation |
| C5 | `PhotoAnalyzer`: buffer → `PhotoRow`, thumbnails and backing bytes | Golden-equivalence test against the current `prepare_for_import` output on test files: same dimensions, orientation, md5s, metadata fields |
| C6 | A new `BatchImport` scheduler built from C1–C5, selected by a hidden setting or the environment variable `SHOTWELL_IMPORT_PIPELINE=v2`. The default stays v1 | The equivalence test in 8.3 |
| C7 | Make v2 the default | Equivalence test, plus one release cycle of use |
| C8 | Remove the v1 code | — |

Phase 4 (deferred development) comes after C8, as a separate proposal.

### 8.3 Equivalence test (the main aid for reviewers)

The harness imports the same corpus into two fresh libraries, one with pipeline v1 and one with v2, and then compares them. Differences in IDs and timestamps are allowed. These must be identical:

- the `PhotoTable` and `BackingPhotoTable` rows;
- the library file tree, with the bytes of each file;
- the thumbnails (compared with a small tolerance, or byte for byte if the encoding is deterministic);
- the event and tag assignment;
- the duplicate handling, for a second import of the same corpus and for a corpus that contains duplicates inside the batch.

This test is what makes C6 and C7 safe to review. It shows that the new scheduler changes the order of work and the use of resources, but not the result.

## 9. Behaviour to preserve

- Duplicate detection semantics: the full md5, the thumbnail md5, and duplicates inside the same batch (`imported_full_md5_table`).
- Pairing of RAW+JPEG files and the `CAMERA` developer choice.
- Tombstone resurrection, and the import-roll and event assignment.
- Thread safety: libraw is safe per instance. Check the exiv2/gexiv2 initialization under concurrent use, and the thread affinity of SQLite.
- Memory: limit the bytes in flight. Raw buffers plus developed pixbufs (24 MP × 3 bytes ≈ 72 MB) add up quickly on N cores.
- The serialized access to gPhoto cameras. The camera path must keep a read stage of 1 thread.

## 10. Success criteria

- Default developer, `sd-slow` mode: **efficiency ≥ 0.85** against `T_read`. Source bytes read about 1× the corpus. Zero full raw decodes.
- `SHOTWELL` developer, `unthrottled` mode: **one full raw decode per file**, and CPU use close to N cores while decoding.
- `sd-uhs2` mode: the import stays IO-bound, or CPU use is close to N cores.
- The UI stays responsive during the import, with main-thread time per file inside the budget.
- Every MR in section 8 is merged with its tests, and the equivalence test passes for v2.

## 11. Open questions

- What is the measured read speed of your SD reader? It sets the `sd-slow` cap.
- How large are the embedded previews on the OM-1, D600 and SL1/SL2? Check with `exiv2 -pp`. If a preview is under 1024 px, that body takes the `SHOTWELL` path.
- Will upstream accept the benchmark option (A1) and the harness (A2), or should they stay out of tree?
- What test data does upstream accept for raw-specific unit tests?
- Is the Canon body an SL1 or an SL2? Both write CR2, so the answer does not block anything.

## 12. Camera import path (ImportPage and gPhoto)

This is related to upstream issue [GNOME/shotwell#4934](https://gitlab.gnome.org/GNOME/shotwell/-/issues/4934), "Event Loop in Import Page is Quadratic in Time" (2021). Its report: with about 5000 photos on an SD card shown as a "mass storage camera", previews load more slowly the longer the loop runs. The time goes into `spin_event_loop`, and that time grows with each call.

### 12.1 Current behaviour (from reading the code; not measured)

1. **Preview pass, before the user clicks Import** (`ImportPage.load_previews_and_metadata`, [ImportPage.vala:1446](../src/camera/ImportPage.vala#L1446)). The pass runs on the **main thread** and handles one file at a time. For each file:
   - `GPhoto.load_metadata` requests the EXIF data. If that fails, `get_fallback_metadata` parses the file on the card with exiv2.
   - `GPhoto.load_preview` requests a preview. If that fails, it reads the metadata again, extracts the embedded preview, and decodes it to a pixbuf.
   - For RAW+JPEG pairs, it also loads the metadata of the associated JPEG.
   - `import_sources.add(...)`, then `spin_event_loop()` ([ui.vala:36](../src/util/ui.vala#L36)), which processes every pending event.

   **Hypothesis (H4):** each add triggers view or collection work whose cost grows with the number of items already shown. That makes the pass O(n²).
   **Hypothesis (H5):** for raws on a mass-storage card, the gPhoto EXIF and PREVIEW requests fail, so every file takes the fallback path. That means two or more exiv2 parses per file, read from the card.
2. **Import** (`CameraImportJob.prepare`, [ImportPage.vala:555](../src/camera/ImportPage.vala#L555)). `GPhoto.save_image` copies each file from the camera into the library. It runs inside the single `PrepareFilesJob` feeder thread, so the copies are serial, and the hash of each file runs after its copy. After that, the import uses the same `BatchImport` pipeline as folder import, with `copy_to_library = false`. Phase 1, B6 and B7 therefore help this step. They do not change step 1.

There is only **one copy**. `prepare()` asks `LibraryFiles.generate_unique_file` for the final path in the library, `save_image` writes the file directly to that path, and `prepare()` returns `copy_to_library = false`, so `BatchImport` does not copy the file again. The waste in this path is in the reads:

- The card is probably read at least twice: once in the preview pass (the metadata and preview areas, or the whole file if the fallback reads it) and once by `save_image`.
- After the copy, `PrepareFilesJob.prepare_file` reads the new library file again to compute its md5. That read usually comes from the page cache, but it runs one file after another, after each copy, on the same single feeder thread. At 250 MB/s this can add about 40% to the card time (2.4 GB hashed at about 600 MB/s is about 4 s, against 9.2 s of card time).
- Before the import, duplicates are detected only by the preview md5 and EXIF data (`ImportPreview.is_already_imported`). A duplicate that this check misses is found only after it has been copied, by its full md5. The copy is then deleted (`on_import_job_failed`), so its copy time was wasted.

### 12.2 Plan

- **D0 — benchmark mode:** `--benchmark-camera-import DIR`. It opens DIR as a gPhoto mass-storage camera (port `disk:DIR`), runs the preview pass, selects all files, imports them, and exits. The JSON contains:
  - the duration of the preview pass, and the time for each file against its index (the curve from #4934);
  - the count of gPhoto requests and fallbacks;
  - the existing import counters.

  Use corpus sizes of about 100, 1000 and 5000 files to show how the time scales. The first task is to find out whether gPhoto's disk port works in the container without udev or gvfs.
- **D1 — remove the quadratic cost:** add the previews to the view in batches, for example every 50–100 ms, instead of adding one and spinning the event loop after each file. Find the per-add cost with a profile, and fix it at its source if that is possible.
- **D2 — move the preview pass to a worker thread:** run the gPhoto requests and the preview decodes in a worker. The main thread only adds batches of finished items. gPhoto access must stay serialized for each camera, so this is one worker for each camera, not a pool.
- **Target for both paths:** each byte is read from the card once and written to the library once, and the md5 is computed while the data is copied (Phase 2), not by a second read afterwards.
- **D3 — avoid reading the card twice:** for mass-storage cameras (the `disk:` port), consider importing through the folder-import path (`FileImportJob` on the mount point). The preview pass would then read only the metadata and preview areas, with exiv2. Check what behaviour this loses, for example camera-specific file naming, and the protection against deleting files from the camera.

Each D item is its own MR, with the same rules as section 8.1. D1 is the fix for #4934, so it can be proposed upstream as soon as it is ready.

## 13. Measurements since the first draft (2026-11-30)

Everything here was run in the benchmark container (section 3) with the composite of the fork
(the performance branches, the XXH3 stack, and the changes of section 13.1), on a 32 thread
machine (Ryzen 9 9950X, 16 cores with SMT), NVMe, 126 GB of memory, the library monitor **on**. The
scripts are in `docs/import-measurements/`. "Measured" and "estimated" are kept apart; an estimate
has not been run.

### 13.1 The JPEG import, 31 s to 4.2 s

Corpus: 3,000 JPEGs (2,878 imported, the rest are duplicates by hash), about 16.5 MP, 1.9 MB each,
into an empty library. The numbers are wall time of the import.

| Change | Wall | Photos/s |
|---|---|---|
| Starting point (find_match fix only, see below) | 31 s | 91 |
| Decode JPEG thumbnails with libjpeg at a reduced DCT scale | 6.1 s | 474 |
| Hand the hierarchical keywords from the worker to the main thread | 5.6 s | 516 |
| Make the thumbnails from the largest one, no 720 px image (HYPER) | 4.24 s | 679 |
| Same with BILINEAR for the two smaller sizes (not merged) | 4.16 s | 692 |

- **The monitor.** `FileInfoMap.find_match()` scanned every file the monitor knows for each file
  created in the library folder. With 117,000 files in the library folder the same import took
  125.7 s instead of 31.5 s, 108 s of it in `find_match()` (36 ms per call, nearly every call a
  full scan). The harness missed it because it runs with `--no-runtime-monitoring`, and its
  "main thread busy" figure only counts the import callbacks. Fixed by an id and a size/mtime
  index (fork PR 53). A side by side run of the old scan and the new lookup on the same state
  found a real difference (stale ids in `id_map`) before it was merged.
- **Decode.** glycin ignores the requested scale for JPEG, so every thumbnail decoded 16 MP. A
  perf profile of the process tree: kernel 42% (page faults and zeroing for the full size buffers),
  the pixbuf scale loop 26%, the glycin decode 18%. libjpeg-turbo at the smallest scale that still
  has the pixels of the thumbnail (1/8 for a 512 px thumbnail of a 5184 px photo) never builds the
  full image (fork PR 54). Thumbnails differ from the old ones by 1.3 to 2.1 out of 255 per
  channel on average (95th percentile 3.8) and have the same dimensions. Fork only: it decodes
  outside glycin's sandbox.
- **The 720 px image.** `generate_for_photo()` made an image of twice BIG that nothing stores, and
  scaled the three sizes from it. Now 512 px comes straight from the reader, and each smaller
  size from the one before it. The sizes are still worked out through the 720 px fit, so they do
  not change (the first version, which computed them from the original, changed 450 of 2,878
  photos by 1 px). Fork PR 54.
- **The metadata re-read.** On the main thread, `postprocess_imported_media()` opened every
  imported file again with exiv2 for `has_hierarchical_keywords()`: 26% of the CPU of the main
  thread (a DWARF profile of that thread alone; exiv2 has no frame pointers, so the plain call
  graph stops at its boundary). The worker already has the metadata and hands the flat keywords
  over in `PhotoImportParams`, so the hierarchical ones go the same way (fork PR 55). The tags are
  identical on photos with hierarchical and flat keywords. Main thread busy: 71% to 30%.
- **Where the CPU goes now** (JPEG, 4.3 s run, share of all CPU): libjpeg decode 42%, pixbuf
  scaling 18%, the glycin loader (three JPEG encodes per photo) 14%, kernel on the workers 15%
  (copying 5.6 GB into the library, and perf's own overhead), exiv2 2.5%, main thread 2%. The
  machine is about 90% busy in the import window with no lulls (0.25 s samples); the idle seconds
  around a benchmark run are the container start, weston and the cleanup.
- **BILINEAR instead of HYPER** saved 11 to 13% of the wall time while the 720 px image existed,
  and 4% (4.33 s to 4.16 s) after it was gone, because it now only affects the 360 and 128 px
  sizes (about 1 out of 255 difference). Not merged.
- **Microbenchmarks understate costs under load.** The scale step cost about 6 ms per photo
  alone on one core and about 16 ms in the run; the likely cause is SMT and cache contention (not
  verified). Measure a change in the full import.

### 13.2 The RAW import is feeder bound

Corpus: 400 files of a real library chosen with a fixed seed (200 NEF, 150 CR2, 50 ORF; 8.19 GB,
about 20 MB each), default developer, copy into the library. Cold = the source evicted from the
page cache (0 cached bytes, checked with `fincore`).

| | Wall | Files/s | GB/s | Shotwell CPU |
|---|---|---|---|---|
| cold, 2 runs | 9.1 to 9.9 s | 40 to 44 | 0.83 to 0.90 | 95 to 102 s |
| warm, 2 runs | 8.2 to 8.3 s | 48 to 49 | 0.99 | 106 to 109 s |

- **The feeder job runs for 92 to 93% of the wall time** (9.2 s of 9.9 s cold). The workers are
  about two thirds busy and the CPU use dips to 20 to 35% in places: they wait for the feeder.
  `worker_prepare_files_job` is a single thread (`feeder_workers = new Workers(1, false)`).
- **What the feeder does** (perf, cold run, the busiest thread): 5.1 s of CPU in 9.2 s, so it also
  waits. Of that CPU 72% is kernel (`_copy_to_iter` 27%, `kernel_init_pages` 26%, the zeroing of
  newly allocated page cache pages) and 16% libc, and the XXH3 itself (`content_hasher_update`) is
  **6%**. Hashing is nearly free; moving the bytes through one thread's `read()` calls is not.
- **Reading is not what limits it.** The same 200 files, cold, one thread, 64 KB reads: 3.4 GB/s.
  1 MB reads 3.6 GB/s; with `FADV_SEQUENTIAL` 4.0 GB/s; 2 threads 4.8; 4 threads 6.1; 8 threads
  6.6; 16 threads 6.75 GB/s (the limit of the disk). Warm, one thread: 29 GB/s. In the import the
  feeder gets 1.28 GB/s cold and 2.3 GB/s warm for the read and the hash together: it competes
  with 31 busy workers for cores, memory bandwidth and page allocation.
- **The workers**: 102 s of Shotwell CPU for 400 files is about 255 ms per RAW file, against
  about 35 ms per JPEG. At about 25 busy threads that is about 100 RAW files/s, so once the feeder
  is fixed the workers are the next limit.
- **Peak memory** was 2.5 to 3 GB for 400 files, not tested at scale.
- **Estimates for the whole library** (about 1.09 TB: 108,040 JPEG 242 GB, 19,721 NEF 369 GB,
  15,002 CR2 358 GB, 4,820 ORF 70 GB, about 47 GB of video, zip and other; RAW is 73% of the
  bytes). Feeder bound as it is: 39.5k RAW at about 45/s is about 15 minutes, plus the JPEGs, about
  **17 minutes**. With the feeder fixed, the workers (about 14,000 CPU seconds) are the limit:
  about **9 to 10 minutes**. The disk alone is 1 TB at 6.7 GB/s, about 2.6 minutes. None of this
  was run.

### 13.3 Reads per file (Phase 2 goal: 1)

`proc_self_io` of the RAW runs: `rchar` is **2.30x** the source bytes (18.9 GB for 8.19 GB), the
reads from disk (`read_bytes`) are **1.00x** cold and 0 warm. The second read is served from the
page cache here because 8 GB fits; with a library much larger than memory the copy could read from
disk again (hypothesis H2, **not tested** above the page cache). The 2.3x is:

| Read | Count per file | Cost |
|---|---|---|
| Hash (feeder) | 1 whole file | 8.8 ms warm |
| Library copy (worker) | 1 whole file | 61 ms |
| exiv2 opens of the file | 5.1 | 13 ms each, 13% of the worker time |
| libraw open / thumb, exiv2 preview, exiv2 write | 2 / 1 / 1 | under 14 ms each |

The five exiv2 opens (about 1 to 2 MB each, about 0.3x) are, from the code and not traced:
`BatchImport.vala` (feeder), `RawSniffer`, `is_raw_developer_available`, and two in the RAW
development. A metadata read only touches the front of the file (page cache residency after an
exiv2 read of a cold file, upper bounds that include readahead, 10 files per type): NEF 1.0 MB of
17.9 MB, CR2 1.05 MB of 25.2 MB, ORF 1.9 MB of 14.4 MB, JPEG 80 KB of 1.4 MB. A preview extraction
touches 2.3 MB on average for NEF (one file reached 17 MB), 5.1 MB for CR2, 1.9 MB for ORF. So the
whole-file reads are the hash and the copy only; the metadata does not need more.

### 13.4 What this changes in the plan

- **The Phase 2 design stands**, and it is better than hashing while copying and deleting the
  duplicate afterwards: holding the file in memory until the hash and the duplicate check have
  passed means no duplicate is ever written and no file is read twice. It needs a streaming path
  for files larger than the byte budget (the library has MTS files of 2 GB and zips of 6.8 GB); the
  plan does not say what to do with them.
- **Size the read stage by device.** One or two threads for an SD card as written; 4 to 8 for NVMe
  (section 13.2).
- **Parse the metadata once** is worth its own Phase 1 item: five opens per RAW file are 13% of the
  worker time and 0.3x of the reads, and today only C5 (`PhotoAnalyzer`) fixes it.
- **The efficiency criterion** (section 10, at least 0.85 against `T_read`): the cold RAW import
  is at about 0.25 (an estimate that takes `T_read` as 2.4 s, the single thread cold read of the
  sample; the harness's own `T_read` was not run).
- **C2 and C4 come first**, as separate components, and the first use is the existing feeder: a
  reader that reads in large blocks and hashes while it reads (C2), and the primitives that bound
  how far the reading runs ahead of the workers (C4: `ByteBudget`, a bounded queue, a reorder
  buffer). That removes the serial feeder as the limit for RAW without waiting for C6. A byte
  budget is needed because the feeder will then run ahead of the workers, and a file hashed long
  before it is copied may be gone from the page cache by then (the second read from disk).
- **The monitor needs its own check.** The harness runs with `--no-runtime-monitoring`, so
  anything the library monitor costs is invisible to it (section 13.1). `docs/import-measurements/
  scenario.sh` runs with it on and a library folder that already holds many files.

### 13.5 The parallel hash stage, and what limits the RAW import now (2026-11-30)

The feeder (`PrepareFilesJob`) now has three kinds of threads (branch `joe/xxh3/04-parallel-hash`,
on top of C2 `BlockReader` and C4 `BoundedQueue`/`ReorderBuffer`, which come from their own
branches): a dispatcher that looks at the files in order and queues them, 4 hash threads that read
each file once with `BlockReader`, hash it and read its metadata, and the job's own thread, which
collects the prepared files in file order and hands them over in groups, also on a timer when the
next file is slow (`ReorderBuffer.take_until`). A `ByteBudget` (2 GB, `SHOTWELL_HASH_AHEAD_MB`)
limits the bytes of files that are hashed and not yet started, so the second read (the copy) stays
in the page cache; a prepared file gives its bytes back when its copy starts or when it is dropped.
`SHOTWELL_HASH_THREADS` sets the number of hash threads.

**Same result.** The old and the new code import the same rows (path, XXH3, thumbnail XXH3, size,
dimensions, orientation, exposure time, flags, rating, title) on three corpora: the 400 RAW files;
300 JPEGs with 50 duplicates of them inside the batch (300 imported, 50 rejected, the same winners);
and the same with every 7th file failed and every 11th skipped (244 imported, 106 failures).

**It helps little**, 400 RAW files, cold cache, 2 runs each:

| Hash threads | Wall | Shotwell CPU | Feeder job |
|---|---|---|---|
| old code | 9.9 / 9.1 s | 102 / 95 s | 9.2 / 8.6 s |
| 1 | 9.3 / 9.2 s | 102 / 97 s | 8.7 / 8.8 s |
| 2 | 8.9 / 8.9 s | 127 / 126 s | 8.2 / 8.2 s |
| 4 | 8.8 / 8.8 s | 127 / 124 s | 6.2 / 6.4 s |
| 8 | 8.7 / 8.7 s | 127 / 126 s | 6.0 / 6.1 s |

Warm: 8.3 s before and after (the feeder job 7.6 s to 5.2 s). The feeder is no longer the limit, as
planned, and the wall time moves by 5 to 7%. The Shotwell CPU rises by 25% from 2 threads on, with
the same work: more threads are busy at once, and with SMT and contention on page allocation
(`native_queued_spin_lock_slowpath` is 14% of the hash threads) the CPU time of a thread is longer.

**Why: the import is limited by total CPU.** The CPU of the machine is 80 to 90% busy for the
whole import (0.25 s samples). A profile of the process tree, as a share of all CPU: kernel 56%
(`kernel_init_pages`, `_copy_to_iter`, locks), libc 18%, the glycin loader process 11% (its
threads are 38.7% of all samples), gdk-pixbuf 10%, exiv2 1.2%. By thread: the import workers 52.8%,
the glycin loader 38.7%, the hash threads 5.8%, the main thread 2.0%. The 255 ms of Shotwell CPU
per RAW file of section 13.2 left out the loader; with it the import needs about 230 CPU seconds
for 400 files (the timeline gives that, not measured directly), about 50 files/s on 26 busy
threads. So the estimate of section 13.2 (100 RAW files/s once the feeder is fixed) was wrong: the
workers were already at their limit.

**What the workers do** (harness counters, per RAW file, wall time in the job, 4 hash threads):
`raw_scaled_read` **446 ms**, 72% of the 618 ms of `worker_prepared_file_import` (178.5 s of 247 s);
5.1 `exiv2_read_file` of 17.5 ms (89 ms, 14%); `library_copy` 62 ms; `worker_prepare_file` 47 ms (the
hash and the metadata of the feeder, now on the hash threads); `glycin_encode_jpeg` 3 x 9.7 ms;
`exiv2_write_file` 16 ms; `exiv2_preview_extract` 5 ms; `libraw_unpack_thumb` 1.6 ms. The loader
threads are decoding JPEG (`zune_jpeg`: `decode_mcu_block` 9.9%, `ycbcr_to_rgb` 4.1%,
`decode_mcu_ycbcr_baseline` 2.4% of the loader's samples, and `kernel_init_pages` 13.4%): the
embedded preview of the RAW file is decoded at full size to make 512, 360 and 128 px thumbnails,
the same cost the JPEG import had before fork PR 54. `raw_scaled_read` does not go through
`GlycinReader.scaled_read`, so the libjpeg decode at a reduced scale does not reach it.

**What this changes.**
- The next lever for RAW is `raw_scaled_read`: decode the embedded preview (bytes in memory) at the
  smallest DCT scale that still has the pixels of the largest thumbnail, as fork PR 54 does for JPEG
  files. In the JPEG import that was a factor of 5. Not built or measured for RAW.
- Parse the metadata once (5.1 opens per file, 14% of the worker time) is second.
- The hash stage starts to matter when the workers are cheaper: the feeder alone takes 6.2 s of
  the 8.8 s for 400 files (about 65 files/s), so after the workers get a factor of 2 the feeder is
  the limit again. It is the prerequisite for the single-read pipeline, not a speed-up by itself.
- Thread count: 1 thread gives the old behaviour with the new code; 4 is about as good as 8
  (6.1 GB/s for 4 threads in section 13.2). A slow source (an SD card) wants 1 or 2.

### 13.6 The preview of a RAW file at a reduced scale (2026-11-30)

`raw_scaled_read` (section 13.5) was the embedded JPEG preview decoded at full size by glycin,
copied, and then scaled down. It now goes to libjpeg at the smallest DCT scale that keeps the pixels
of the thumbnail, from the bytes in memory (fork PR 58, on PR 54's shim). The same 400 RAW files,
into an empty library, 2 runs each:

| | before | after |
|---|---|---|
| wall, cold cache | 8.85 s (45 files/s) | 3.57 s (112 files/s) |
| wall, warm cache | 8.29 s (48 files/s) | 2.90 s (137 files/s) |
| `raw_scaled_read` per file | 446 ms | 25 ms |
| Shotwell CPU | 128 s | 60 s |
| peak memory | 2.8 GB | 0.6 GB |

The database rows are identical; the thumbnails have the same dimensions and differ by 2.0 / 1.4 /
1.4 out of 255 per channel on average at 512 / 360 / 128 px (worst picture 7.6, looked at by eye:
the same).

**The feeder is the limit again**, as section 13.5 said it would be: the feeder job runs 3.1 s of
the 3.6 s (cold). So the hash threads count now: with the new decode, cold, 2 runs each, 1 thread
4.6 / 4.5 s (87 files/s), 2 threads 3.8 s, 4 threads 3.5 s (114 files/s), 8 threads 3.4 s (117
files/s), 16 threads the same. Four to eight threads is the plateau; the dispatcher and the
collecting thread (the parts that are in order) are what is left of the feeder at 2.6 s.

**Estimate for the whole library** (about 108,000 JPEGs at about 680/s and about 39,500 RAW files at
about 114/s, the two rates measured on samples, added as the import is limited by total CPU): about
2.7 minutes for the JPEGs and about 5.8 for the RAW files, so **about 8.5 minutes** against the 17
of section 13.2. Not run; the samples were 3,000 JPEGs and 400 RAW files, a cold cache for the RAW
ones, and nothing in the library monitor.

What is left in the RAW import, from the counters of section 13.5 (per file, wall time of the job,
before this change, so it is not the profile of the new build): 5.1 exiv2 opens (89 ms), the copy
into the library (62 ms), the three thumbnail encodes in the glycin loader (29 ms), the metadata
write into the developed JPEG (16 ms). A profile of the new build has not been made.

### 13.7 The new composite, and an import in place (2026-11-30)

The composite as it stands (PR 51, fork PRs 53, 54 with the thumbnail chain, 55, 58, the C4 and C2
components and the hash stage), the same 400 RAW files, cold cache.

**The benchmark copies; an import of files that are in the library folder does not.**
`PrepareFilesJob` sets `copy_to_library && !is_in_library_dir`. The default benchmark copies every
file into the library (`library_copy` 86 to 94 ms per file, 43% of the worker time), which is not
what an import of `~/Pictures` into a library at `~/Pictures` does. `scenario.sh` has `INPLACE=1` for
it (the sample is copied into the library folder first, outside the timed part, and evicted).

| | wall | files/s | Shotwell CPU |
|---|---|---|---|
| copy into the library | 3.57 / 3.56 s | 112 | 60 / 64 s |
| in place | 2.31 / 2.29 s | 174 | 35 / 35 s |

In place `rchar` is **1.21x** the source (9.9 GB for 8.19 GB) and the disk is read 1.00x: the hash is
the one whole-file read, and the other 0.2x is metadata and preview reads. The goal of section 13.3
(1x) is nearly met for this case. Hash threads, in place, 2 runs each: 2 threads 159 files/s, 4 177,
8 183, 16 182.

**The profile is flat, and the import is limited by CPU.** In place, share of all CPU: libc 29.8%,
kernel 28.5% (`_copy_to_iter` 6.7%, `kernel_init_pages` 5.7%), libjpeg 21.6% (the decode of the
preview), gdk-pixbuf 7.3%, exiv2 3.9%, glycin 3.1%. By thread: import workers 72.1%, hash threads
11.4%, glycin loader 11.1%, main thread 3.6%. The machine is 78 to 86% busy for the import, the
dispatcher is idle (0.07% of the samples) and each of the 4 hash threads is about 55% busy, so the
feeder is not what limits it, even though the feeder job runs 2.0 s of the 2.2 s.

**Where the libc time comes from** (DWARF call stacks of the whole tree, `PERF=3`; 17.1% of the
samples have a leaf in libc, and the caller was found for 44% of those): exiv2
`PreviewManager::getPreviewProperties` 5.3% (gexiv2 runs it at every open, and it copies each
embedded preview to read its size), `PhotoPreview.flatten` (`g_memdup2`) 3.8%, `gdk_pixbuf_copy` in
`raw_scaled_read` 3.4%, `LibRaw::dcraw_make_mem_thumb` 3.0%, the glycin writer's `g_memdup2` 2.7%.
The other 56% had no caller in the stack. **Suspected, not verified**: `ContentHasher.update()` passes
`data[0:length]` to the XXH3 binding, which may copy every 1 MB block; the hash threads spend 13% of
their samples in libc against 6% in the hash itself.

**Four exiv2 opens per RAW file, by caller** (the samples inside `gexiv2_metadata_open_path`, 6.1%
of all samples): the RAW sniffer in `prepare_for_import` 48.3%, `is_embedded_development_available`
31%, the hash thread's `prepare_file` 18.8%, the sniff of the developed JPEG 2.1%. `RawReader` caches
its metadata per instance, but the four use four readers. Sharing one would save about 4% of the CPU,
not the 14% of the worker time that the wall time of the counters suggests.

**Embedded previews of the sample** (`exiv2 -pp`): NEF 160x120, 570x375, sometimes 1632x1080, and the
full size (3872x2592 to 6016x4016); CR2 160x120, 660x441 and 5184x3456; ORF 160x120 and 3200x2400
or 1600x1200. The 570x375 and 660x441 ones have the pixels of a 512 px thumbnail.

**An experiment that did not work: thumbnails from the smallest preview that is large enough**, read
through the exiv2 metadata of the reader. In place, cold, 2 runs each: 153 files/s against 176 (the
metadata open on that reader costs more than the decode saves: `raw_scaled_read` 38 to 41 ms against
28 ms). The pixels differ much more than for the change of section 13.6: mean difference 0.4 out of
255 at the median but 8.1 at the 95th percentile and 11.9 for the worst picture at 512 px. Not kept.
It would need the thumbnail list of libraw, or the metadata of the sniffer, and a decision about the
quality of the thumbnails.

**What is left**, each an estimate: share the metadata (about 4% of the CPU), avoid a copy of the
blocks in the hash (up to 1.5%, if that is what it is), a libjpeg encode for the three thumbnails
(3 to 6%, the glycin loader being 11% of the samples), and the libc time that has no caller (up to
about 10%). The profile is flat; the next 10 to 20% costs several changes.

### 13.8 Reading the metadata once, and the whole picture (2026-11-30)

**Four opens of a RAW file became two** (`joe/xxh3/04-parallel-hash`, second commit). The thumbnail
hash is only used by the duplicate check to find a row that has no full hash at all
(`PhotoTable.get_duplicate_stmt` guards the thumbnail terms with `xxh3 IS NULL AND md5 IS NULL` when
a full hash is given). `LegacyHashes.has_photos_without_full_hash()` is one query when the library
is opened; while no such row exists the feeder no longer opens the file for the thumbnail hash, and
`Photo.prepare_for_import()` makes the same hash from the metadata its sniffer reads. The sniffer's
metadata (`PhotoImportParams.metadata`) also goes to `prepare_raw_development_for_import()`, so the
development does not open the file again. A library of about 104,000 photos had none of those rows.

| | before | after |
|---|---|---|
| RAW in place, cold (400 files) | 2.26 s, 177 files/s, 34 s CPU | 2.04 s, 196 files/s, 30 s CPU |
| RAW copied, cold | 3.50 s, 114 files/s, 59 s CPU | 3.26 s, 123 files/s, 51 s CPU |
| 2,878 JPEGs, copied | 4.28 s, 672 files/s | 4.17 s, 690 files/s |

Skipping only the feeder's open (an experiment, not kept) gave 178 to 189 files/s in place, so the
sniffer's metadata going to the development is worth about the other 4 to 5%. The same experiment
showed that the libc time of the hash threads (15% of their samples) was that open: without it they
are kernel 90% and the hash 9%. The suspicion that `ContentHasher.update()` copies each block was
wrong: Vala compiles `data[0:length]` to `data + 0` and a length, no copy.

**The opens that are left** (call stacks, 2.02 per RAW file and 2.01 per JPEG file): RAW in place:
the RAW sniffer 96.6% of the open time and the sniff of the developed JPEG 3.2% (another file, 80 KB);
JPEG copied: the read of `LibraryFiles.duplicate()` that names the folder by date 73% and the sniffer
27%. The RAW file is opened once. The opens are 4.1% of all CPU samples for RAW (6.1% before) and 0.5%
for the JPEG corpus. What is left in them is gexiv2 reading the size of each embedded preview at every
open (it copies them); a patch that makes it lazy would be about 4% more, not tried.

**The same results as the title problem showed**: the equivalence check (database rows, thumbnails)
passes on the RAW sample, on 300 JPEGs with 50 duplicates in the batch and on the same with failures
injected, and 2 or 3 titles of the 2,878 JPEGs differ between any two runs of either build: some
titles get a `lang="x-default" ` prefix in one run and not in the next. It is not caused by this
change; it is in jbylund/shotwell#59.

**Throughput, from the start of the work to now.** Every number is the median of 2 or 3 runs, in the
benchmark container, an empty library each time, the library monitor on. The corpora are 3,000 JPEGs
(2,878 imported, about 16.5 MP) and 400 RAW files (8.2 GB); RAW is cold cache. A dash is not measured
for that change.

| Change | JPEG, copied | RAW, copied | RAW, in place |
|---|---|---|---|
| The monitor scan fixed (PR 53); the starting point of the JPEG column | 31.5 s, 91 files/s | | |
| Not fixed, with 117,000 files in the library folder | 125.7 s, 23 files/s | | |
| libjpeg decode at a reduced scale (PR 54) | 6.1 s, 474 files/s | | |
| Keywords from the worker (PR 55) | 5.6 s, 516 files/s | | |
| Thumbnails from the 512 px one, no 720 px image (PR 54) | 4.24 s, 679 files/s | 9.1 to 9.9 s, 42 files/s | |
| Parallel hashing in the feeder | | 8.8 s, 45 files/s | |
| RAW preview at a reduced scale (PR 58) | | 3.57 s, 112 files/s | 2.30 s, 174 files/s |
| Reading the metadata once | 4.17 s, 690 files/s | 3.26 s, 123 files/s | 2.04 s, 196 files/s |

**Estimate for the whole library** (about 108,000 JPEGs and 39,500 RAW files; the rates measured above,
added because the import is limited by total CPU; not run): about 2.6 minutes for the JPEGs at 690
files/s (the copied rate, in place is probably higher) and about 3.4 minutes for the RAW files at
196 files/s in place, so **about 6 minutes**, against the 17 of section 13.2. The RAW rate is from a cold
sample of 400 files, the JPEG rate from a different corpus, with an empty library and nothing in the
library monitor.

### 13.9 Against mainline (2026-11-30)

The numbers above start from PR 51 builds, which already had other performance branches. This is
the unmodified code: `mainline` (upstream master `b4785bba` and the fork's CI commit) with only the
benchmark harness (`joe/import-perf/bench-6-overlay`) on top, built with `build.sh --overlay`, run
the same way as the rest (the benchmark container, an empty library, the library monitor on, 2
runs each unless one is listed). "Now" is the build of section 13.8.

| | mainline | now | |
|---|---|---|---|
| 3,000 JPEGs, copied | 32.2 / 34.9 s, 86 files/s | 4.17 s, 690 files/s | 8x |
| 400 RAW, copied, cold | 16.6 / 16.8 s, 24 files/s | 3.26 s, 123 files/s | 5x |
| 400 RAW, in place, cold | 16.2 / 16.9 s, 24 files/s | 2.04 s, 196 files/s | 8x |
| 3,000 JPEGs, in place | 34.8 s, 83 files/s | 4.0 s, 713 files/s | 8.6x |
| 400 RAW, in place, 117,000 files in the library folder | 36.3 / 36.0 s, **11 files/s** | 2.1 / 2.0 s, 196 files/s | **18x** |
| 3,000 JPEGs, in place, 117,000 files in the library folder | 35.4 s, 81 files/s | 4.0 s, 712 files/s | 8.8x |

On mainline a big library folder halves the RAW rate (24 to 11 files/s): every file that an import
writes into the monitored folder (the developed JPEG of a RAW file) makes `FileInfoMap.find_match()`
scan all the files the monitor knows (section 13.1). JPEGs imported in place write nothing there, so
they do not pay. The 11 files/s agrees with the real import of a library of about 104,000 photos on
PR 51 (before the changes of this work), which ran about 12 files/s for 2.5 hours on a machine that was
busy with other work.

**Estimate for the whole library** (about 108,000 JPEGs and 39,500 RAW files, imported in place, as
the real import was; the rates of the table in the folder that holds 117,000 files; not run, nothing
of this size was imported):

| | JPEGs | RAW | Total |
|---|---|---|---|
| mainline | 108,040 / 82 = 22 min | 39,543 / 11 = 60 min | **about 82 min** |
| now | 108,040 / 713 = 2.5 min | 39,543 / 196 = 3.4 min | **about 6 min** |

About 14x. Caveats: the rates are from samples of 3,000 JPEGs and 400 RAW files, imported in a clean
container, and the RAW sample is cold, the JPEGs are not; a library of 1 TB does not fit the page
cache, and reading it once at the speed of the disk (about 6.7 GB/s) is about 2.6 minutes, so 6
minutes is within a factor of 2.3 of that floor; the real machine was shared with other jobs during
the real import (load 50 on 32 threads), and these runs were not; the monitor was on, but the library
did not grow while it ran; the mainline numbers were not run on the real library.

### 13.10 The floor: how close is the import to what the machine can do (2026-11-30)

`docs/import-measurements/floorbench.c` does the work that cannot be left out and nothing else: per
file, read it once (1 MB blocks), hash it with XXH3, and decode the JPEG (or the embedded preview of
a RAW file, through libraw) at the smallest DCT scale that has the pixels of a 512 x 341 thumbnail.
No metadata, no encoding or writing of thumbnails, no database, no GUI. All 32 threads (16 cores with
SMT), the same corpora, 3,000 JPEGs and 400 RAW files (8.2 GB), the source evicted from the page cache
where it says cold.

| Floor | Threads | files/s | GB/s read | Limit |
|---|---|---|---|---|
| 3,000 JPEGs, cold | 8 / 16 / 32 | 469 / 860 / 1,349 | 0.9 / 1.7 / 2.6 | CPU (the same warm: 1,428) |
| 400 RAW, cold | 8 / 16 / 32 | 259 / 314 / 296 | 5.3 / 6.4 / 6.1 | **the disk** (6.4 GB/s) |
| 400 RAW, warm | 32 | 968 | 19.8 | CPU |

**The import against it** (section 13.9, in place): 713 files/s for the JPEGs, which is 52% of the
floor (about 1,400), and 196 files/s for the cold RAW files, which is 64% of the floor (about 300, the
speed of the disk). A flat 1.5 to 2x of the floor is what is left. The floor leaves out work that the
import does: three thumbnails scaled, encoded and written per photo, the developed JPEG of a RAW file
written (3.8 MB), the metadata read twice and written once, the database, and the main thread. The
SMT threads matter: 16 threads give 860 JPEG files/s and 32 give 1,349.

**The whole library at the floor** (108,040 JPEGs at about 1,390 files/s and 39,543 RAW files at about
305 files/s cold; the RAW floor is the disk: 797 GB at 6.4 GB/s is 125 s): about 78 s and 130 s, so **about
3.5 minutes**. The estimate of section 13.9 is 5.9 minutes, 1.7x that, and mainline's 82 minutes is
24x. Not run on the real library, and the floor is for samples.

**What would move the floor**, not only the import: a RAW file that is read in full to hash it cannot
go faster than the disk reads it, 2 minutes for 797 GB. Only not reading all of it (a hash of parts,
which changes what a duplicate is, see section 13.3) would beat that. For the JPEGs the floor is the
Huffman decoding of the picture, which no scale of the DCT skips. "Constant time per item" is checked
for the size of the library folder (section 13.9) but **not for the size of the library**: all runs
started from an empty library, so any cost that grows with the number of photos in the database or
in the collections (the sorted lists, the views, the database indexes) is not measured. The real import
of section 13.1 lost about 10% of its rate in 2.5 hours, which is about all there is to see of it.
