# The v2 import pipeline: where it stands against its goal (2026-12-02)

Written at the end of a session that worked through `import-v2-goal.md`. Branch `joe/import-v2` (the commits are listed at the end), every claim says where it comes from: a command, a count, or a reading of the code. The goal's own table of what "done" means is followed in order.

## Definition of done

| # | | State |
|---|---|---|
| 1 | One path | **Met, with two paths kept on purpose.** `Photo.prepare_for_import()`, `PreparedFile`, `PreparedFileImport`, `ReadyForImport`, `FileToPrepare`, `WorkSniffer` and `BackgroundImportJob` are deleted; `PhotoImportParams` is a four-field record for `DirectPhoto` (not an import). `PhotoFileInterrogator` and the sniffers stay: the import uses them **on the bytes** (they decide the format and the reason a file is refused, as before) and the monitor, the re-import and `DirectPhoto` use them on files. Videos stay on `VideoReader.prepare_for_import()` inside the writer (they need GStreamer and a copy of their folder by the creation time; `LibraryFiles.duplicate()` stays for the command that duplicates a photo). |
| 2 | Less code | **Not met.** Net of the non-test code, `git diff --shortstat a1aafb38..HEAD -- src vapi`: +3,105 / −2,287 = **+818** (of which +111 is `BenchmarkImport.vala`, so **+707**) against the gate of +300. `BatchImport.vala` is **986 lines** (gate 1,000: met). Classes that carry the facts of a file: `FileFacts`, `PhotoAnalysis`, `ImportRequest`, `ImportAnalysis` (four: met; `VideoImportParams` for a video, `ImportOutcome` and `CompletedImportObject` are not facts of the file before it is imported). The new code is the pipeline (260 lines), the analyzer (423), the stages (254), the list of files (165), the thumbnail maker (93), the shim (106), pairing (87) and the writer into the library (67), which together are about what the old import's stages were; what was left of the old import's code outside `BatchImport.vala` (the sniffers, `Photo.vala`, `ThumbnailCache`) is used by the rest of the application and cannot be deleted by this work. Reaching +300 means removing about 400 lines of the new code or of what it shares with the editor, the monitor and the re-import. **This needs a decision of the owner** (move the gate, or name what may go). |
| 3 | Each byte once | **Met for JPEG, RAW, pairs.** `rchar` of the process over the bytes of the corpus (`proc_self_io` of the benchmark): JPEG 7.43 GB for 7.42 (1.00×; the old import 22.4 GB, 3.0×), pairs 9.79 for 8.87 (1.10×; old 2.3×), RAW 15.5 for 14.2 (1.09×; old 2.5×); the extra of RAW and pairs is the developed JPEGs read back, not the source. Videos are read for their hash and then by the metadata helper (twice). |
| 4 | Same results | **Met** (`import-v2-equivalence.md`): 29 of 30 cases SAME, the one that differs on purpose. Tolerance 8, not widened; measured: JPEG 0, other formats 0.01, RAW 1.4 to 1.5 (largest 2.0), pairs up to 6. |
| 5 | Speed | See below: pairs and RAW+JPEG far above the target, RAW 137 against 150, JPEG 609 against 650. |
| 6 | Properties tested | P7 (cancel and invariants) **is a check of the matrix**; P11 (threads) is in the matrix (1/1 and 8/32); **P8 not met** (below); **P12 not met** (counters are only in the benchmark build). |
| 7 | Failures classified as before | **Met** for the 72 files of `formats-bad` (each format cut in five places, empty, random, text, corrupt in the middle, a name of another format; RAW and JPEG cut; a JPEG cut at its structure), the corrupt JPEGs, the failure injection and the lazy jobs. Differences: the path under which a failure is reported (the file's, not a deleted copy's). |
| 8 | Shared | **Partly.** The monitor, the backfill and the legacy lookup hash with `BlockReader` now (one loop). They do not use `FileFacts` or `ImportIndex`: they only hash, and a file in memory would be waste. The monitor's auto-import, the re-import and the camera use `BatchImport`, and so the pipeline; reimport (`Photo.update`), regenerating thumbnails and the metadata writer still use the sniffers and readers on the file. Camera: not run (no hardware); the stand-in is the lazy jobs. |

### Speed (interleaved, 3 runs, medians, 16 other containers running: not a quiet machine, so a range)

| Case | Old import | v2 | Target | Stretch | What limits it |
|---|---:|---:|---:|---:|---|
| JPEG `real3k` | 531 | **609** (595 to 622) | 600 (the floor) | the floor is the limit | the work of a JPEG import, which the floor tool with its steps measures at 500 to 600 files/s on this machine (next section); the 650 and 690 were set against a floor that counted only the decode and are **not reachable** without making the job cheaper |
| RAW `raw600` | 111 | **137** (130 to 137) | 150 | 190 | the DNG development (about 40% of the worker CPU) and the copy: the workers are busy 89% of the time; 24 to 36 workers give 130 to 137 |
| RAW+JPEG `rawjpeg600` | 88 | **483** (432 to 497) | 250 | 400 | the camera JPEG decode; the main thread no longer regenerates thumbnails (it did, for 55 of the 273 pairs, 4.5 s of the 5.3 s) |

### Against unmodified upstream (measured 2026-12-01, `up-base50284cf0` = upstream master 50284cf0 with the benchmark hooks only, against `v2g`, interleaved, 2 runs each, `--mode unthrottled`, load about 3.8)

The "old import" column above is the composite (upstream plus the perf branches), not upstream. Wall time of the whole import, seconds (run 1, run 2):

| Set | Upstream | v2 | Multiplier | Files/s, upstream to v2 |
|---|---:|---:|---:|---:|
| `real3k` (3,000 JPEG) | 26.7, 27.9 | 5.18, 4.97 | **5.4** | 110 to 590 |
| `raw600` (545 of 600 imported, both builds) | 34.2, 32.0 | 4.26, 4.10 | **7.9** | 16 to 130 |
| `rawjpeg600` | 80.5, 79.5 | 3.35, 3.29 | **24** | not quoted: the harness counts 545 files for this set, as for `raw600`, so the multiplier is by wall time |

The two runs of a build agree within 3 to 5%, and the v2 numbers match the table above. Upstream is about 5 times slower than the old import on JPEG and about 7 times on RAW, so most of the gain over upstream is the perf branches; v2 adds 15 to 25% on JPEG and RAW on top of them. The `FAIL` lines of the harness for the RAW sets are the non-zero exit for the unsupported files (the same 55 in both builds).

The floor tool (step 6), `docs/import-measurements/floorbench.c full`: read each file once and hash it, copy it into a folder, decode its embedded preview at the DCT scale of the first thumbnail, and develop (libraw demosaic with the settings of `configure_for_rgb_display(false)`, a quality 90 JPEG) the files whose largest preview is under 1,024 px, which is the rule of `Photo.MIN_EMBEDDED_SIZE`, on N threads from an evicted cache. For `raw600`: **138 files/s at 18 threads, 176 at 27, 150 at 36** (one run each, the machine busy). The import's 137 is 78% of the best of these and equal to the 18 thread one, so the RAW target of 150 is the floor and the stretch of 190 is above it: **the stretch is replaced by the floor, about 176**. The floor of the pair case was not extended. The JPEG floor was first quoted as 767 files/s (`floorbench jpg`: read, hash, decode); that counts only the decode, and a floor with the rest of the work of a JPEG import is lower (next section). A copy-only test (`cp` with 4 and 16 jobs from an evicted cache: 263 to 1,097 RAW files/s, 392 to 413 pair files/s, 1,612 to 3,813 JPEG files/s) says the copy is not what limits any of them in this VM.

### The floor of a JPEG import, with the work the import does (measured 2026-12-01, a noisy machine: the load was high and repeats moved by about 10%)

`floorbench jpg` with `FLOOR_STEPS`, `real3k`, 18 threads, from a cold page cache (warm in brackets), files/s of 2 to 3 runs:

| Floor of | Files/s | CPU per file |
|---|---:|---:|
| read, hash, decode at the DCT scale (what 767 was) | 678 to 690 (660 to 714) | 22.0 to 23.4 ms |
| + the three thumbnails: area-average scale and quality 90 encode | 604 to 629 (537 to 612) | |
| + writing the three thumbnails and copying the source | 464 to 548 (594 to 599) | 26.6 to 27.1 ms |
| the import, one run on the same day | 538 | 26.1 ms |

The import uses the same CPU per file as the floor with the same work (26.1 against 26.6 to 27.1 ms), and its 14.0 busy CPUs of 18 are 1 to 2 below what the floor tool itself reaches (15.5 to 16.1 for the decode only, at 18, 27 or 36 threads: the VM does not give more). So **the import is at the floor of its work to within the noise**, and the most that is left in the pipeline is the ramp-up and the tail of a 4 to 5 s run (a guess: up to about 5%, less on a longer import). A faster JPEG import needs a cheaper job (the encode settings, the thumbnail sizes or the DCT scale of the first downscale), all of which change the pixels or the files: owner decisions.

### P8: the cost of a file against the size of the library (3,000 files, 357×233 JPEGs with other sizes, monitor on)

| Library | v2 files/s | old files/s |
|---:|---:|---:|
| 0 | 1,648 | 1,058 |
| 10,000 | 1,593 | 1,068 |
| 100,000 | 1,389 | 1,169 |

The cost per file grows by **16%** from 0 to 100,000 photos in v2 (the main thread is 76% to 88% busy; the old import's main thread was saturated at 91% to 109% and was slower at every size). The growth is not explained: the sorted list had the quadratic part removed (PR #60) and the main thread's callbacks per file went 0.46 to 0.55 ms. Not met as stated ("does not grow").

## Structure rules

1. *Three layers*: the pure files (`FileFacts`, `BufferedFileReader`, `ThumbnailMaker`, `JpegAnalyzer`, `ImportPipeline`, `ImportIndex`, `RawJpegPairing`, `FolderWalk`) have no `Gdk`, `Photo`, `Config` or video in them (grep: 0 each) and compile in their own test executables. The analyzer takes the bytes and gives a `PhotoAnalysis`; it has no thread, queue or database. **Not met:** the analyzer reads the camera JPEG from the disk through `BufferedFileReader` (the caller of the stages does it); `DecodedPictureReader` uses `scale_simple` for pictures that are scaled up.
2. *One owner per job inside the import*: hashing `BufferedFileReader`; metadata: the sniffers (one read per file, in the analyzer: `describe()` takes what they read); thumbnails `ThumbnailMaker` for JPEG and the JPEG of a RAW file, `ThumbnailCache.generate_for_photo()` through `DecodedPictureReader` for any other picture (kept because it makes what it always made, from one decode: a scale that goes up is `scale_simple`); writing into the library `LibraryFiles.write_bytes` (and `duplicate()` for a video); pairing `RawJpegPairing`; folder rules `FolderWalk`; duplicates `ImportIndex` before work and `check_file()` after.
3. *One record*: `FileFacts` → `PhotoAnalysis` → `ImportOutcome` → `import_ready()`; none is copied into another class.
4. *`BatchImport.vala` is the commit and reports*: 986 lines. **Not met in two places:** it starts the collector thread of the pipeline and `check_file()` asks `PhotoFileFormat.get_by_file_extension()`.
5. *Formats through one place*: **met in effect**: `PhotoAnalyzer.analyze()` is the one function and the sniffers decide the format by content; adding a format is a sniffer and, if its thumbnails are not JPEG, nothing else.
6. *Other readers*: see 8 above.
7. *Design section 5*: not brought in line (`ImportSource`, `Decoder`, `HashIndex` as written are not what was built: `ImportList`, `PhotoAnalyzer`, `ImportIndex`). The folder, the lazy jobs and (by name) the monitor all give `ImportRequest`s through `ImportList`; no common interface was needed.
8. *Every commit says what it removed and added*: yes, in the message (the figures of the early commits were corrected by amending).

## What was found on the way

- The old import left 55 JPEG copies in the library for RAW files it could not read, copies of every file it failed to import, files and thumbnails of photos whose import was cancelled, and 109 developed `_embedded.jpg` of DNG files that nothing refers to (the last is still there, in both).
- `LibraryFiles.fallback_copy()` sets the modification time before it closes the file (so the copy gets the time of the import). Used when the library folder does not exist at start-up or is on NFS. Not changed.
- Registering a RAW photo scheduled new thumbnails on the main thread whenever its orientation changed (55 of 273 pairs): 4.5 s of the 5.3 s, and the reason the pair import was at 90 files/s.
- A cancelled pair import stopped once on `photo_real_equals` (a new photo took the id of one that was just removed); it did not recur in the 10 runs that followed.

## What is not done

The +300 gate; the floor tool for the pair case; P8 and P12; the main thread of P10 (`import_ready()` is per photo, not a transaction of a batch; the main thread is 76% to 88% busy at 1,400 to 1,650 files/s for small files, and that is what bounds the small file case); P15 (the known-file filter by size and mtime: `ImportIndex` filters by contents, after the read); sharing of the monitor's auto-import with `ImportIndex`; a duplicate in the trash (no test); the camera and HEIC/WebP/AVIF decoding in the benchmark image; design section 5 and 9 to 12 (out of date).

## Commits of `joe/import-v2`

`8893f805` to `51b0511b` (the pipeline, the analyzers for JPEG and RAW, the commit stage, pairs; see the plan), `ff9ec585` (glycin formats), `f0f24b31` (the corpus), `2415cc64` (sniffers on bytes), `410ca8de` (one analyzer; old code deleted), `530f748f` (`ImportList`), `deaa1792` (no `PreparedFile` and `ReadyForImport`), `fa9cfe4b` (no regeneration of thumbnails), `e4ad3e9c` (workers and priorities), `72bb6f24` (`BatchImport.vala` at 986 lines), and `26cb64a2` (cancel, the invariants, shared hashing).
