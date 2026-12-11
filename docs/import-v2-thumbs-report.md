# Report: one way to make a thumbnail, and the small duplications

Branch `joe/import-v2-thumbs`, from `94a4d80f` (the goal's last commit, built as `thumbs-base`). Goal: `docs/import-v2-thumbs-goal.md`. Every number below says whether it was measured, read (from the code) or is a guess. Measured numbers are from the benchmark container on this machine, with `magictcg_api` and `magictcg_postgres` paused (see "The containers").

Builds named below: `thumbs-base` (`94a4d80f`), `thumbs-c1` (step 1, `740dbf53`), `thumbs-c2` (step 2, `62e37100`), `thumbs-s4-1` … `thumbs-s4-9` (the nine commits of step 4), `thumbs-head` (`0d854757`).

## In short

- **One size rule.** `ThumbnailCache.thumbnail_sizes()` gives the sizes of every thumbnail the import makes: each of 512, 360 and 128 fitted to the picture as shown. The two rules differed by 1 px on one side for 2,460 of the 13,754 photos of the check sets (measured), so the owner chose the rule (the direct fit, "rule 2"). Those thumbnails are 1 px different from the base's; that is the only size change.
- **One way to make a thumbnail.** `ThumbnailMaker.make()` makes the three thumbnails of every decoded picture, with one scaler (`ThumbnailMaker.scale()`): an area average when shrinking, `BILINEAR` when enlarging. Six paths became one; what differs is only the decode (libjpeg at the DCT scale, glycin, or the video reader) (read).
- **Pixels.** 0 change for JPEG, RAW previews, pairs and `jpeg24`; the worst thumbnail's mean difference is 4.21 of 255 (a RAW file developed by Shotwell), so the owner set `THUMBNAIL_TOLERANCE=5` (measured).
- **P8 is about 40% faster.** Files/s 2,329 → 3,267 (+40%) at 3,000 files and 2,247 → 3,212 (+43%) at 12,000, p < 0.0001; the CPU of every thread per file 5.7 → 3.4 ms (−41% and −43%) (measured, 10 runs each).
- **Not slower elsewhere** at a rank test: `jpeg24` −1.5% (p = 0.57); rawjpeg600 higher at 8 runs (p = 0.82); real3k higher at 16 runs (624.2 against 617.1 files/s, p = 0.63) (measured).
- **Two results for the owner.** At P8 the main thread's busy share rose from 70% to 79% (3,000) and from 78% to 86% (12,000) while its time per file fell 20% and 24%: the same main-thread work in a shorter import. Peak memory rose 57 MB (+6%) at P8 3,000 and 37 MB (+4%) at 12,000, and fell 90 MB at `jpeg24` (measured). The goal asks for the busy share "not higher"; **the owner accepted this rise (2026-12-07)**, as the result of faster workers doing the same main-thread work in a shorter import.
- **Step 4:** 7 of 9 items done, one commit each; item 3 (three "first failure" rules) left, they are three rules; item 5b (`remove_all()`) left, there is no one-by-one removal (read).
- Every check passes at the head; the differences against `thumbs-base` are the 1 px size changes of rule 2 and pixels within 5 of 255 (measured).
- Product code: −69 code lines, −4 comment, −27 blank against `thumbs-base` (measured).

## The steps

| Step | Commit | What |
|---|---|---|
| 1 | `740dbf53` | One size rule: `ThumbnailCache.thumbnail_sizes()`. `photo_thumbnail_sizes()` (the 720 px rule) and `untransformed_thumbnail_sizes()` go |
| 2 | `62e37100` | One way to make a thumbnail: `ThumbnailMaker.make()` and `scale()`; `ThumbnailCache.make_thumbnails()` is `make()` with the sizes. `generate_for_photo()`, `generate_for_untransformed_photo()`, `generate_for_video_frame()`, `DecodedPictureReader` and `GlycinReader.scale_down()` go. `from_jpeg()` no longer gives up on a JPEG smaller than the largest size |
| 3 | `8d968688` | The design notes, P5, as built |
| 4.1 | `7d243d69` | `ImportMadeFiles.claim()` for `record()` + `hold()` |
| 4.2 | `6d0ea439` | One `is_large()`, in `ImportStages`, `int64` |
| 4.3 | — | Left: three rules (below) |
| 4.4 | `10f64e1c` | `ImportList.pair_items()`: one function pairs a list, used by `pair_files()`, the camera page and the benchmark |
| 4.5a | `61912f69` | A flush completes its jobs in the order of the files (the `HashMap` goes) |
| 4.5b | — | Left: not as reported (below) |
| 4.5c | `bfb01917` | Each day's events are a `TreeSet` in the order they were made |
| 4.5d | `e723eb32` | `content_hash_file()` is `content_hashes_file()` without the MD5 |
| 4.5e | `c0fdeba5` | A cancel wakes a wait for the `ByteBudget` (`Cancellable.connect()`), no 100 ms poll |
| 4.5f | `35957bf7` | `FolderWalk` asks for name, type and size only, with the walk's cancellable |
| 4.5g | `1d2c1e42` | The date folder's path by `Path.build_filename()` |
| 5 | this commit | This report; P5's count corrected (below) |
| bench | `ddf8c94a`, `0d854757` | `thumbdiff` reads thumbnails that are not JPEG files; a run's result files are named by its process too (see "Harness") |

Item 5's commits are in the order a, d, f, g, e, c, not the goal's list order: the `TreeSet` (5c) is last, so that the `events-*` checks and speed runs at its commit cover every earlier item too.

### Step 1: one size rule

**The count** (measured, `sizes/analyze.py` over a kept run of every set of the checks at `thumbs-base`, both rules in Python from `Dimensions.get_scaled_by_constraint()`, joined by the content hash):

| Set | Photos | Rules differ |
|---|---|---|
| s1-n99 | 99 | 72 |
| s1-n99-pairs | 99 | 99 |
| real3k | 3,000 | 750 |
| raw600, rawjpeg600 (plain and SHOTWELL, each) | 545 | 381 |
| collide-pairs | 7 | 6 |
| ambiguous | 7 | 4 |
| collide, dupes, formats-bad | 5, 3, 12 | 1 each |
| formats-good | 43 | 2 |
| corrupt-jpeg, events-day, events-edges, events-span, jpeg24 | 3, 2,000, 296, 3,000, 3,000 | 0 |
| videos, synth-video, large-video (21 videos) | 0 | 0 |
| **All** | **13,754** | **2,460** |

Over every picture from 1×1 to 2,000×2,000 the rules differ for 41.6% (measured, `sizerules.py`). Each difference is at most 1 px on one side: in one of the three sizes for 958 photos, in two for 1,502 (measured from the records). The base used rule 1 for (a)–(c) and rule 2 for (d) and (e); (f), the video frame, fitted each size to the frame, which is rule 2; the step stopped at the owner's decision, and the owner chose rule 2.

P5 at step 3 said "2,459 of 13,775": that count was over an earlier version of the records and included the 21 videos. This report's count is from the records as they are; P5 is corrected in this commit.

**The check** (measured): the matrix with the thumbnails' sizes left out (`matrix-nosize.sh`), `thumbs-c1` against `thumbs-base`: 23 SAME. Joined by the content hash, every size that changed is rule 1 → rule 2 for the same photo's dimensions, and no item changed its source (s1-n99 63 the same + 36 photo → photo; ambiguous 4 + 3; collide-pairs 6 + 1; s1-n99-pairs 99, dupes 3 and rawjpeg600 545 the same). `meson test` 29 OK; crash checks 5 of 5.

### Step 2: one way to make a thumbnail

**What is there now** (read at `0d854757`):

- `ThumbnailCache.make_thumbnails(shown)` = `thumbnail_sizes()` + `ThumbnailMaker.make()`. Its callers: `PhotoAnalyzer` (three places: the photo's own decode, a JPEG that the sniffer decoded, the RAW reader; and the pair's development), `JpegAnalyzer` (through `decode_jpeg()`), `VideoReader` (the frame).
- `make()`: each size from the smallest picture at hand that has at least its pixels (the picture, or a thumbnail made smaller from it); a size larger than the picture from the picture.
- `scale()`: shrinking, `JpegScaled.scale_area()` for 8 bit RGB without alpha, `HYPER` for any other picture; enlarging, `BILINEAR`.
- The decodes: a JPEG (the photo, the camera JPEG of a pair, a RAW file's JPEG preview, a JPEG development) by libjpeg at the smallest DCT scale that has the largest thumbnail's pixels (`decode_jpeg()`); any other picture by glycin or the format's reader; a video's frame by the video reader.

**A correction to the goal** (read, and the base's thumbnail files measured): the goal says P8's photo goes (a) → (b) "and is enlarged to 720×470 with `HYPER`". At the base, path (b) (`generate_for_photo()`) read the picture at the largest size, 512×334, and enlarged it to that with `HYPER`; there was no 720 px picture on that path. The 720 px rule was only the sizes' rule (rule 1).

**`BILINEAR` against `HYPER`** (measured, `enlarge/bench.c`, P8's photo and two others, 357×233 to 512 and 360, one thread, 200 repetitions): `NEAREST` 0.11–0.14 ms, 4.09 of 255 from `HYPER`; `TILES` 0.44–0.47 ms, 1.26; `BILINEAR` 0.46–0.51 ms, 0.93; `HYPER` 2.24–2.54 ms. `BILINEAR` is kept: as cheap as `TILES` and closer to `HYPER`.

**The pixels** (measured, `thumbs-c2` against `thumbs-c1`, so that the sizes are the same; every thumbnail paired by the row's content hash, because row ids follow the workers' finish order; the mean over every colour channel, of 255; "worst" is the worst thumbnail's own mean, which is what `THUMBNAIL_TOLERANCE` compares):

| Set | Path at the base | Mean | Worst thumbnail | Largest pixel |
|---|---|---|---|---|
| s1-n99, s1-n99-pairs, real3k, raw600, rawjpeg600, collide, ambiguous, dupes, `jpeg24`, raw600 SHOTWELL | (a), (d) with a JPEG preview, (e) | 0 | 0 | 0 |
| P8 3,000 (357×233) | (a) → (b), enlarged | 1.60 | 2.72 | |
| formats-good (PNG, TIFF, BMP) | (c) | 0.66–0.72 | 2.21 | |
| formats-good (all, GIF included) | (c) | 0.76 | 3.84 | 110 (GIF) |
| formats-bad | (c) | 0.39 | 2.27 | |
| videos, synth-video | (f) | 0.80 | 0.95 | |
| corrupt-jpeg (decoded by glycin) | (b) | 0.13 | 0.46 | |
| rawjpeg600 with `RAW_DEVELOPER=SHOTWELL` | (d) development | 2.27 | 4.21 (512 2.19, 360 2.53, 128 2.17) | |

The share of pixels more than 8 apart, by set, was not measured; the per-thumbnail mean and the largest pixel difference are what the checks compare. Pairing by path gave the same numbers in every set (measured).

The SHOTWELL development's cause (read): at the base it was decoded whole by glycin and each size was shrunk with `BILINEAR` from the whole; it is now a JPEG like any other (the DCT-scaled decode and the area average, 360 and 128 from 512). Against a reference (PIL, the whole picture, Lanczos, 10 pictures, `sample/ref.py`): 512 px c1 2.32, c2 2.58; 360 px c1 2.41, c2 2.75; 128 px c1 2.92, c2 2.74 (measured): neither is closer to the reference everywhere.

The mean was 2 or more in one set, so the step stopped at the owner's decision, with thumbnails side by side (`sample/side/*.png`). **The owner chose one path and `THUMBNAIL_TOLERANCE=5`** (the worst thumbnail's 4.21, rounded up).

**The thumbnails made after the import** (read): `LibraryPhoto.generate_thumbnails()` goes through `ThumbnailCache._import_from_source()`, which this round did not change. One function they share changed: `GlycinReader.scaled_read()`, used by `Photo.get_pixbuf()`; it shrinks with `ThumbnailMaker.scale()` where it called `scale_down()`, and enlarges with `HYPER` as before. `scale()` shrinks exactly as `scale_down()` did (`scale_area()` for 8 bit RGB, otherwise `HYPER`), so the pixels are the same (read). Not checked by a run.

**The checks at step 2** (measured, `thumbs-c2` against `thumbs-c1` at tolerance 5): `meson test` 29 OK; the matrix 23 SAME; the crash checks 5 of 5; `formats-bad`, `formats-good`, `large-video` and `videos`, plain and lazy, and the three SHOTWELL developer cases with `OMP_NUM_THREADS=1`: SAME once `thumbdiff` read non-JPEG thumbnails (see "Harness"); the streamed checks 22 SAME, 5 HOLDS, and the four `formats-*` cases DIFFERENT for the same cause, SAME when re-run; the camera check 6 runs and 2 of the base against itself, 0 differences.

### Step 4: the small tidy-ups

Each item's checks (measured): its build and `meson test`, the matrix against `thumbs-c2` (23 SAME at every commit) and the crash checks (5 of 5 at every commit); and where the item touches them:

| Item | Extra checks |
|---|---|
| 4.2 `is_large` | streamed checks: 26 SAME, 5 HOLDS |
| 4.4 `pair_items()` | camera check, 0 differences; hide check on all three cards, exit 0 |
| 4.5a completions | observers' record: n99 and n99fail SAME twice; pairsfail and cancel are the known flakes (below) |
| 4.5c `TreeSet` | `events-*` sets and oracle 4 SAME; events speed ×8 against `thumbs-c2`: `events-day` 3,834 vs 3,834 files/s (p = 0.33), `events-span` 3,279 vs 3,289 (p = 0.28) |

**4.3, left** (read): the three places are three rules, not one.

- `ImportList.fail()`: the first `is_abort()`, `USER_ABORT` included (a cancel sets it); every later job fails with that result.
- `ImportCommit.failed()`: the first `is_nonuser_abort()`; it cancels the stop, and `decide()` gives every later file that result.
- `BatchImport.report_failure()`: the first `is_nonuser_abort()` of the listing or the commit; `fatal_error` is signalled once (a bool, no result kept).

A helper would need a flag for the user's abort and could not hold the three effects; each is three lines.

**4.5a, the order an observer sees** (read): the jobs' `complete()` is called in the order of the files, not a `HashMap`'s. The observers' record was SAME; whether it would show a change in that order was not checked.

**4.5b, left** (read): `ImportList` has no one-by-one removal now: `list_paired()` removes the last item once a job, and `pair_files()` built a kept list, which is `pair_items()` now.

**4.5c** keeps the order without the `TreeSet` holding `ImportEvents` (its comparator is in a static function; a lambda in an instance method would hold `this`) (read).

**4.5e** adds a test, `/acquire-cancelled-before` (measured: it passes).

## The checks at the head

`thumbs-head` (`0d854757`) against `thumbs-base` at `THUMBNAIL_TOLERANCE=5`, 13:45–14:23 (measured). A size that differs always counts as DIFFERENT in the comparer, so every case with a photo whose two rules differ is DIFFERENT; each of those was read, and each is "same report" with only rule 2's size lines and pixel lines within 5.

| Check | Result |
|---|---|
| Build, `meson test` | 29 OK |
| The bug runs (disk full, large, large lazy) | as before: diskfull 9 of 99 imported, 1 fatal error; large 2; large lazy 2 |
| Full matrix and the extra cases (`collide-pairs`, SHOTWELL with `OMP_NUM_THREADS=1`, `formats-*`, `large-video`, `videos`, plain and lazy) | 15 SAME, 20 HOLDS, 21 DIFFERENT, every DIFFERENT size-only |
| The 20 invariant cases; the crash checks | pass; 5 of 5 |
| The crash series (500 to 5,000 ms) | 0 problems at every kill |
| The observers' record (2 runs) | n99, n99fail SAME; pairsfail and cancel the known flakes; 0 rule problems |
| The camera check (8 runs) | 0 differences |
| The hide check (3 cards) | SAME at all three points |
| The streamed checks (`SHOTWELL_LARGE_FILE_MB=1`) | 12 SAME, 5 HOLDS, 14 DIFFERENT, every DIFFERENT size-only; files streamed and units moved the same as the base's |
| The `events-*` sets | 4 SAME |
| The events oracle | events-day, edges, edges-Berlin SAME; events-span DIFFERENT on the base's side (below), then SAME twice |
| `own-base` | 5 SAME, 18 DIFFERENT: the rows round's 8, and 10 that are size-only |

**The known flakes** (measured, each build differs from itself): the observers' pairsfail case reports "progress totals 0/1" or "1/0" on some runs; the cancel case stops at 700 ms and where it stops varies (in this round `thumbs-c2` 55 against 63 imported, `thumbs-s4-4` 19 against 55). The events oracle's events-span was DIFFERENT once, on the base's side, with one line "timestamp is not the mtime of the file" (seen in the events and owners rounds on the base's side); re-run twice after the speed runs: SAME both times.

## Speed against the base

Back to back, each run paired with the base's in turn, no load gate, the containers paused; the 1-minute load at the start of each block is recorded in the scripts' output (measured). Rank tests are exact two-sided Mann-Whitney tests (`tools/rank.py`).

| Measure | Base | Head | Change | p |
|---|---|---|---|---|
| **P8 3,000** (10 runs each, load 7.4 at the start) files/s | 2,329 | 3,267 | +40.3% | < 0.0001 |
| main thread ms/file | 0.304 | 0.242 | −20.4% | < 0.0001 |
| main thread busy share | 0.704 | 0.791 | +12.4% | < 0.0001 |
| CPU of every thread, ms/file | 5.72 | 3.37 | −41.1% | < 0.0001 |
| peak RSS MB | 949 | 1,006 | +6.1% | < 0.0001 |
| bytes written MB | 328 | 340 | +3.7% | < 0.0001 |
| **P8 12,000** (10 runs each, load 4.8) files/s | 2,247 | 3,212 | +43.0% | < 0.0001 |
| main thread ms/file | 0.349 | 0.266 | −23.8% | 0.0011 |
| main thread busy share | 0.781 | 0.861 | +10.2% | < 0.0001 |
| CPU of every thread, ms/file | 5.92 | 3.40 | −42.6% | < 0.0001 |
| peak RSS MB | 1,043 | 1,080 | +3.6% | 0.0005 |
| bytes written MB | 1,299 | 1,348 | +3.8% | < 0.0001 |
| **`jpeg24`** (8 runs each, load 6.1) files/s | 573.5 | 564.7 | −1.5% | 0.57 |
| main thread ms/file | 0.661 | 0.686 | +3.7% | 0.16 |
| CPU of every thread, ms/file | 28.2 | 28.2 | 0 | 0.94 |
| peak RSS MB | 1,473 | 1,383 | −6.1% | 0.0002 |

Medians. "CPU of every thread" is the process's user + system time over the files; "bytes written" is `write_bytes` less `cancelled_write_bytes`.

**`jpeg24` at step 2**: the first 8 runs (with `speed-gated.sh`, not the rows round's `p8-multi.sh` method, and the load rising from 8.8 to 19) gave `thumbs-c2` 500 against 532 files/s, p = 0.047. Re-run with the rows round's method, 16 runs each: 546 against 551, p = 0.72; main thread ms/file 0.736 against 0.688, p = 0.21 (measured). The code reads as the same work for a JPEG of that size (the same decode, the same `scale_area()` chain, three pixbuf wrappers on the same bytes), and the pixels are the same (measured). `jpeg24` is bound by the JPEG decode in the workers (the events round's profile: libjpeg 83% of the samples, every CPU busy), so the main thread is not what sets its speed.

**The other cases** (`speed-gated.sh`, fresh runs; means of files/s):

| Case | Runs | Base | Head | p |
|---|---|---|---|---|
| raw600 | 3 | 109.9 | 122.3 | |
| rawjpeg600 | 3 | 331.7 | 243.6 | lower, so 8 |
| rawjpeg600 | 8 | 245.5 | 279.0 | 0.82 |
| rawjpeg600 lazy | 3 | 228.1 | 247.7 | |
| real3k | 3 | 678.2 | 641.4 | lower, so 8 |
| real3k | 8 | 615.9 | 604.6 | 0.57; still lower, so 16 |
| real3k | 16 | 617.1 | 624.2 | 0.63 |
| real3k lazy | 3 | 541.7 | 581.4 | |

The load during the 8-run block rose from 2.5 to 12–14, and was 9.3 to 13.5 during the 16 runs of real3k; the host's own processes (a monitoring agent at 49% of a CPU, another at 14%) were the largest outside the VM (measured, `ps`). rawjpeg600 varies widely in both builds (base 186–343, head 172–490 files/s at 8 runs).

**The main thread's busy share** is higher at P8 while its time per file is lower: the workers finish sooner, so the same main-thread work fills more of a shorter import (read from the numbers: 0.242 ms × 3,267 files/s = 0.79). The goal's "its busy share not higher" cannot hold when the workers get faster and the main thread does not. Meeting it would need about 11% less main-thread work a file at P8 3,000 (0.242 → 0.215 ms) and 9% at 12,000 (0.266 → 0.243 ms), from items that are in the goal's "Not in this round". **The owner accepted the rise (2026-12-07).**

**Peak memory** rose at P8 and fell at `jpeg24`. Not explained; a guess is that faster workers fill the hand-over (bound K = 512) further before the main thread drains it. Not measured.

**Bytes written** rose 12 MB at P8 3,000 and 49 MB at 12,000 (every run the same to 1 MB): the thumbnails' sizes are the same, so the guess is that `BILINEAR`'s enlarged pixels encode to larger JPEG files than `HYPER`'s. Not measured per file.

## Before and after

| What | Base (`thumbs-base`) | Head |
|---|---|---|
| Size rules | 2: `photo_thumbnail_sizes()` (720 px first) and `untransformed_thumbnail_sizes()` | 1: `thumbnail_sizes()` (read) |
| Functions that make an import's three thumbnails | 6 paths, (a)–(f) of the goal: `from_jpeg()`, `generate_for_photo()` with `JfifReader`, with `DecodedPictureReader`, `generate_for_untransformed_photo()`, the pair's `JpegAnalyzer`, `generate_for_video_frame()` | 1: `ThumbnailMaker.make()` (through `make_thumbnails()`), with 3 decodes (read) |
| Scalers | area average, `HYPER`, `BILINEAR` (which one by path) | one, `scale()`: area average shrinking (`HYPER` for alpha or more bits), `BILINEAR` enlarging (read) |
| P8's photo | decoded at 1/1, enlarged to 512×334 with `HYPER` after `from_jpeg()` gave up, decoded twice | decoded once, enlarged with `BILINEAR` (read) |
| The workers at P8 12,000 | pool threads' samples in the import's window 35,058, 2.92 per file; window 7.88 s | 2.47 samples a file, window 9.22 s (noisy, see below); `thumbs-c2` 1.68 |
| CPU of every thread at P8 12,000 | 5.92 ms/file | 3.40 ms/file (measured) |
| Bytes written at P8 12,000 | 1,299 MB | 1,348 MB (measured) |

## The profile at the head

P8 at 12,000 files into 100,000, `thumbs-head`, as in the rows round: the main thread with DWARF stacks, every process with frame pointers, cut to the import's window (the first to the last sample of a worker thread, `profcut.sh`) (measured):

| | `thumbs-base` | `thumbs-c2` | `thumbs-head` |
|---|---|---|---|
| Window | 7.88 s | 6.49 s | 9.22 s |
| Workers' samples in it | 35,058 | 20,200 | 29,642 |
| Per file | 2.92 | 1.68 | 2.47 |
| Workers' samples by library: gdk-pixbuf | 36.3% | 19.5% | 14.9% |
| libjpeg | 31.5% | 40.9% | 32.2% |
| kernel | 12.5% | 20.9% | 34.4% |
| Shotwell's own code | 10.4% | 4.1% | 3.6% |
| The largest processes outside Shotwell, of all samples | `wget` 20.8%, `ip6tables` 17.0% | `iptables` 22.8%, `fstrim` 16.7%, `docker-init` 11.3% | `wget` 40.6%, `fstrim` 17.9% |

**The workers' CPU per file, before and after**: 2.92 → 1.68 samples a file from `thumbs-base` to `thumbs-c2` (−42%), and 5.92 → 3.40 ms of CPU a file in the paired runs at P8 12,000 (−43%, 10 runs each, p < 0.0001). The head's profile has more samples a file than `thumbs-c2`'s (2.47 against 1.68) while the paired runs give the same CPU a file (`thumbs-c2` 3.42 ms, its own 10 runs; the head 3.40 ms) (measured). The head's profile ran beside `wget` and `fstrim` in the Docker VM (58% of all its samples), and its workers' kernel share is 34% against 21% (spin locks, ext4's group lookups); the guess is that the VM's other work inflated it, and the paired runs are the number to use. Where `wget` and `fstrim` come from inside the VM was not found.

**What the next round could target** (from these numbers; the costs inside the main thread are from the rows round's profile, as this profile's inclusive stacks are mostly unresolved):

- **At P8 the main thread is now near the limit**: 86% busy at 12,000 files and 79% at 3,000 (measured). The next gain at P8 is on the main thread. The rows round measured the largest single item as the free of each photo's Exiv2 metadata, 16% of the main thread, and the event's `UPDATE` in the flush; both are in that goal's "Not in this round". The main thread's own samples here are GLib's main loop (`g_source_*`, `g_main_context_prepare`), the kernel's wake-ups and `free()` (measured, self).
- **In the workers, at P8**: libjpeg is now the largest (the decode at 1/1 of a 357×233 photo), then gdk-pixbuf (`BILINEAR`'s enlargement) (measured). Each is one call a file; there is little left to cut without a cheaper decode.
- **At `jpeg24`**: the decode of a 24 MP JPEG at 1/8 scale, mostly entropy decoding, about 28 ms of CPU a file (the events round's profile; this round's runs give 28.2 ms of CPU a file at the base and the head, measured). Not changed by this round.

## Lines of product code

Over `src/`, without tests, docs, `build-aux`, the benchmark-only sources (`BenchmarkImport.vala`, `BenchCounters.vala`) and the `#if BENCHMARK` blocks (measured, `tools/loc.py`, as in the rows round).

| Step | Code | Comment | Blank |
|---|---|---|---|
| 1 | −12 | −4 | −4 |
| 2 | −40 | −6 | −16 |
| 3 | 0 | 0 | 0 |
| 4 | −17 | +6 | −7 |
| 5 | 0 | 0 | 0 |
| In all, against `94a4d80f` | −69 | −4 | −27 |

Step 4 by item, code lines: 4.1 −8, 4.2 −8, 4.4 −3, 4.5a −3, 4.5d −2, 4.5f +1, 4.5g 0, 4.5e +6, 4.5c 0. By file in all: `PhotoAnalyzer.vala` −39, `ThumbnailCache.vala` −31, `LibraryImportStages.vala` −13, `camera/ImportPage.vala` −10, `GlycinSupport.vala` −8, `ThumbnailMaker.vala` +22, `ImportList.vala` +7, `ByteBudget.vala` +6, `JpegAnalyzer.vala` +5. `BenchmarkImport.vala` (not counted) −4.

**Comment density** (`comment-density.py --import`, measured): 0.18 comment lines a code line (671 of 3,828) at the head; the rows round's head, the same code as `thumbs-base`, was 0.17 (657 of 3,850). The highest in one file is 0.32 (`BatchImportJob.vala`, `ImportIndex.vala`).

## The containers

`magictcg_api` and `magictcg_postgres` were paused at 2026-12-07 10:31:12, before the first measurement of the round, and unpaused at 2026-12-07 15:13:39, after the last speed run and the profile's cut. `hindsight` was left running. Nothing else was done to them.

## The cost of the checks

Measured from the start times that the scripts print.

| What | Wall time |
|---|---|
| The base's build and unit tests | 1.5 min |
| Step 1: the size count over every set, the matrix without sizes, the pairs' sizes | 5 + 6 + 2 min |
| Step 2: the pixel measure (by path, then by contents, then the formats again) | 8 + 7.5 + 1 min |
| Step 2: matrix, cases, crash, streamed, camera | 22.5 min |
| Step 2: speed (P8 3,000 and 12,000 ×10, `jpeg24` ×8) and the profile | 13.5 min |
| Step 4: nine commits, each build, matrix and crash checks (about 7.5 min each) with their extras (streamed, camera and hide, observers, events and events speed) | 80 min |
| Step 4's first attempt, void (every build failed, see "Mistakes") | 31 min |
| The head: build, bug runs, full set, `own-base` | 38 min |
| Speed at the head (`jpeg24` ×16 for step 2, P8 ×10 twice, `jpeg24` ×8, the cases ×3) and the profile | 33 min |
| The events oracle again (×2); the cases ×8; real3k ×16 | 1 + 6 + 6 min |

## Harness

- **`thumbdiff` read JPEG files only** (`ddf8c94a`): a PNG, TIFF or BMP thumbnail (the thumbnail writer keeps the format of a photo it can write) was "unreadable", and the four `formats-*` cases were DIFFERENT. It now reads other formats with gdk-pixbuf (the colour channels).
- **Two matrices at once** (`0d854757`): `matrix.sh` does not take the bench lock. Two chains ran matrices at the same time, and a run of one build in each started in the same second (12:27:00); `run.sh` named results by the second, so one log held two runs' reasons. It hit `formats-bad` plain and step 4.1's `corrupt-jpeg`; both were re-run and SAME. A result is now named by the second and `run.sh`'s process id. Of the round's 533 logs only that one held two imports (measured). Whether earlier rounds' matrices overlapped was not checked.
- **`rank.py`** counted every split of the pooled runs, which is too slow at 16 against 16; it now counts the same exact distribution by subset size and rank sum (checked against the enumeration on two inputs, ties included, and on the 14-against-15 runs: the same p).
- **Comparing runs.** Row ids follow the workers' finish order, and the names of colliding files are given in finish order, so a thumbnail's name is not the same photo in two runs. Every comparison across runs in this round pairs by the row's content hash (the owner's suggestion).

## Mistakes

- Step 4.1 removed `record()` while `add()` still called it, and was committed without a build; the nine builds of the first step-4 chain failed and its checks are void (31 min). Fixed in 4.1's commit; the later commits were re-applied on a temporary branch and the branch moved to it (no rebase, nothing pushed before). Every step-4 commit was then built and checked.
- The first `jpeg24` measure at step 2 used `speed-gated.sh` instead of the rows round's `p8-multi.sh`; re-run as described above.
- The pixel measure first reported each set's largest pixel only, where the tolerance is a thumbnail's mean; re-measured with the worst thumbnail's mean.

## The definition of done, item by item

1. Steps 1–5 done; step 1 and step 2 each stopped at an owner decision (the size rule; the tolerance), and the owner decided. The owner also accepted the main thread's higher busy share at P8.
2. `meson test`: 29 OK at the head.
3. Every check passes; the differences are rule 2's 1 px sizes and pixels within 5 (the owner's decisions).
4. P8 is faster at both sizes (p < 0.0001); `jpeg24` is not slower; rawjpeg600 is not lower at 8 runs; real3k is not lower at 16 runs (p = 0.63); raw600 and the lazy cases are not lower at 3. The main thread's ms per file is lower; its busy share is higher, which the owner accepted (above).
5. One function for the sizes; one function that makes the thumbnails, with one scaler for shrinking and one for enlarging; 6 paths → 1.
6. The profile of P8 12,000 at the head is above, with the workers' samples per file before and after.
7. This report.

## Not done, or not checked

- Step 4.3 and 4.5b left, with their reasons.
- The share of pixels more than 8 apart was not measured.
- The thumbnails made after the import were not checked by a run (read as unchanged).
- Whether the observers' record would show a change in the order of completions was not checked.
- The rise of peak memory and of bytes written at P8 is not explained.
- Whether earlier rounds' matrices overlapped (the harness collision) was not checked.
- Nothing was pushed outward except the branch; no pull request.
