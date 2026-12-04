# Owners round, notes for the report (kept through compaction)

## Item 1 (71e5d8e5): -105 lines. Matrix own-i1 vs own-base: 21/21 SAME. Tests 24/24.

## Item 3 (201fc72a)
- Order changed: item 3 before item 2, because the v1 lazy path was what mutated associated/copy_to_library/file.
- Correction: "v1 pipeline does the same, so B1 predates v2" was wrong: there is no v1 pipeline in src; the matrix's A/B differ by build only.
- H0 on own-base: folder paired IMG_1.CR2+IMG_1.JPEG by sort order, IMG_1.JPG alone, IMG_2.CR2+IMG_2.JPG, NEF alone: 5 photos, 4 backing rows, invariants hold. Lazy: invariants FAIL: IMG_1.JPEG and IMG_2.JPG "file without a row" (v1 LazyCopyJob.prepare wrote them, never attached); monitor start does not adopt them.
- H0 on own-i3: folder and lazy identical: 7 photos, only IMG_3 paired (CAMERA), 4 backing rows, problems 0; monitor start adds nothing.
- Matrix own-i3 vs own-base: 19 SAME; ambiguous and ambiguous:LAZY DIFFERENT (decided: IMG_1.JPEG etc now own photos). own-i3b = own-i3 + linear pair removal (rerun pair cases).
- B3: convert_error in decide() for unread and FROM_ERROR. Side effect read from code (not run): IOError.FAILED read (short read, EIO) -> DISK_FAILURE, which is_nonuser_abort -> stops the import; before FILE_ERROR and went on. Upstream mainline create_file/report_error used convert_error too (camera prepare). ASK owner.
- Old import for a failed camera download (mainline): CameraImportJob.prepare threw -> report_error -> convert_error -> CAMERA_ERROR. The v2 before this round: FILE_ERROR.
- Report path: request.file is non-null now; a download cancelled while waiting for budget was named by get_dest_identifier(), now by the camera path (cancel only).
- Edge, not done: the camera page pairs over all camera files, the listing over the selected ones: selecting 2 of an ambiguous trio pairs them in the import but not on the page; then delete-from-camera would not delete the JPEG.
- Pre-existing, found: REVIVED for a download sets master file to request.file (a deleted library copy or a camera path).
- own-i3b (commit 201fc72a): pairing cases SAME (s1-n99, s1-n99-pairs, rawjpeg600, pairs lazy, pairs FAIL_EVERY=5), ambiguous x2 DIFFERENT (decided). Crash: real3k 700, rawjpeg600 1500, real3k lazy 1500, rawjpeg600 lazy 2000, s1-n99-pairs lazy 600: 5/5 pass, problems 0.
- Camera cam-own-base vs cam-own-i3 (cam2 builds at af74e689 and 201fc72a): 6 runs alternated 0 differences, 2 self runs 0 differences; 99 photos, 198 library files, 297 thumbnails each.

## Item 2 (5c9eb5a7, after the fold of the report-name fix)
- own-i2 vs own-base, full matrix: 18 SAME; ambiguous x2 DIFFERENT (decided); real3k:LAZY DIFFERENT on the A side (baseline: "PhotoTable[2012/01/02/IMG_000462.JPG] timestamp is not the mtime of the file"), rerun SAME.
- New set dupes (make-dupes-set.sh, commit c52ec0f7, in the default matrix): own-i2 dupes SAME; dupes:LAZY DIFFERENT: duplicate_of was LIB/2026/11/06/IMG_1.JPG (the first download's copy), build gave SRC/a/IMG_1.JPG. Fixed by an explicit rule (BatchImport.reported_file(): a written download is named by its copy) + ImportIndex.rename() from write_file; own-i2b: dupes, dupes:LAZY, s1-n99:LAZY, s1-n99-pairs:LAZY, corrupt-jpeg:LAZY, synth-video all SAME.
- QUESTION for owner: drop the download special case (name a download by its camera path in failure reports and duplicate_of, as a folder file is named by its source)? It changes: duplicate_of for camera duplicates; EXISTS/REVIVED of a written download; REVIVED sets master to request.file (pre-existing: both old and new point at a deleted copy or a camera path).
- Edge changed, not reachable in practice: a download whose write throws after write_download (query_file_modified fails, associated has no bytes) was named by its copy, now by its camera path (the record is undone on the worker).
- index edge (changed, a fix): a file registered by path whose contents changed + a copy of it later in the import: before FILE_ERROR "contents were in the library when read, and are not now"; now PHOTO_EXISTS duplicate_of the first. Not in the matrix.
- Types that carry one file's facts: before 11 (ImportRequest, ImportItem, FileFacts, LoadedFile, ImportOutcome, ImportAnalysis, PhotoAnalysis, VideoImportParams, ImportCase, CompletedImportObject, BatchImportResult); after: + ImportWritten, PhotoThumbnails, VideoAnalysis (item 4) = 14; FileFacts lost source_data. Say honestly: more types, each with one owner.

## Item 4 (uncommitted at the time of writing; build own-i4 includes the item 2 fix)
- ImportFileKind.of() (LibraryImportStages.vala): VIDEO / PHOTO(format by name) / UNSUPPORTED / NOT_AN_IMAGE, computed once in the ImportRequest ctor; ImportRequest.paired() copies it. Walk filter now in found(): request.kind.is_imported(). analyze(): one switch on kind. PhotoAnalyzer: one switch on the sniffed format (a file whose name says another format is imported as what its bytes are: unchanged). VideoAnalysis: metadata read once in analyze (source file), passed to write (folder) and prepare_for_import (row); a download's is read from the copy (once). VideoReader.prepare_for_import's second extension test removed (only caller: the import; copy keeps the extension).
- ImportDecision generic over the source (ImportLibraryView<S>, ImportCase<S>, decide<S>): is_duplicate_photo/duplicate_photo_id take the source, BatchImport uses request.format (no get_by_file_extension in BatchImport). Left in BatchImport: PhotoFileFormat.JFIF bare row (608) and RAW developer test (621): item 5.
- Kind decided, before (af74e689): BI:373,378 (duplicate format), ImportList:87-88 (walk filter), LIS:58,90 (is_video twice), LIS:230-234 (analyze), plus VideoReader.prepare_for_import:92; after: ImportFileKind.of() only (+ DiscoveredCamera:506, the camera page's display list, outside the import path).
- Before/after counts of the "kind tests" measure: rerun own/measures.sh at the end.

## Item 5 plan (RAW development unit)
- New src/photos/RawDevelopment.vala (meson: add to src/meson.build): PreparedRawDevelopment moved there; static choose(RawDeveloper wanted, bool has_camera, bool embedded_available): CAMERA&&!has_camera->EMBEDDED; has_camera&&EMBEDDED->CAMERA; !embedded&&!=CAMERA->SHOTWELL. Idempotent. Table test test/testRawDevelopment.vala (pure: needs RawDeveloper enum only? RawDeveloper is in RawSupport.vala with app deps -> maybe define choose over an int-like or put choose in a small pure file with its own enum mirror? check).
- prepare(master, has_camera, default, metadata, contents, ClaimFunc named): always returns a PreparedRawDevelopment (also for CAMERA: embedded_available computed, row null) so the main thread never reads the RAW's metadata. develop() gets the ClaimFunc (journal), removing ImportJournal's copied naming rule (finding 12, ImportJournal.vala:111-116).
- Worker: always make the camera JPEG backing row from the bytes (add_camera_jpeg: dims even when !shows_it; thumbnails only when shows_it); if the bytes were not read, read the written copy on the worker. Condition for development thumbnails: photo.thumbnails.backing == null (not camera_backing == null).
- import_ready: no Config read, no choose; use written.raw_development.developer unless the camera attachment failed (main knows) -> RawDevelopment.choose(default, false, prepared.embedded_available). set_raw_developer() calls choose().
- Counters: LIBRARY_PHOTO_GENERATE_THUMBNAILS counts regenerations; add a probe for import file reads on the main thread (hit in read_developed_backing_photo / is_embedded_development_available when on main thread).
- SHOTWELL development byte difference between runs: investigate (exiv2 metadata write? timestamps?).

## Item 4 checks (a43ecaac, build own-i4 / cam-own-i4)
- Matrix vs own-base: 21 SAME, ambiguous x2 DIFFERENT (decided). Invariants (17 cases incl. cancels, ambiguous, dupes): all HOLD.
- Camera cam-own-base vs cam-own-i4: 6 alternated 0 differences; self 1: 0; self 2: 6 thumbnail differences (c00071 Canon 100D, c00072 Canon 200D, all 3 sizes), within 6.41/255 (SAME at THUMBNAIL_TOLERANCE=8). Earlier rounds' self runs: 0. Investigating: 4 self runs of each build (own/i4-checks2.txt).

## Item 5 before (own-i4p = a43ecaac + probe edb0bfcf), one unthrottled run each, counters at settle
- LIBRARY_PHOTO_GENERATE_THUMBNAILS: 0 in all 9 (raw600, rawjpeg600, s1-n99-pairs x CAMERA, EMBEDDED, SHOTWELL).
- MAIN_RAW_DEVELOPMENT_READ: raw600 0/0/0; rawjpeg600 545/545/545; s1-n99-pairs 99/99/99 (one per pair: CAMERA and EMBEDDED read the RAW's previews in set_raw_developer, SHOTWELL reads the camera JPEG in add_backing_photo_for_development).
- wall (single runs, noisy): raw600 4.79/4.70/54.21; rawjpeg600 5.39/3.61/68.32; s1-n99-pairs 0.51/0.39/10.65.
- More places that choose a developer than the audit said: Commands.vala:1283 (CAMERA without a camera JPEG -> EMBEDDED) and Photo.redevelop_raw (CAMERA -> EMBEDDED); both now go through choose() inside set_raw_developer.
- Item 4 crash check (crash4.sh own-i4): 5 cases exit 0, invariants 0 problems.
- Camera self runs, second batch: cam-own-base 4/4 0 differences, cam-own-i4 4/4 0 differences. So the thumbnail difference was 1 pair of imports in 7 self runs of cam-own-i4 (0 in 6 of cam-own-base, counting item 3's 2); within tolerance 6.41/255. Not explained; watch in item 5 (which changes the camera JPEG's row).

## Why two SHOTWELL developments differ (item 5)
- own-i5, two kept runs each: s1-n99-pairs SHOTWELL: 99/99 developments identical. raw600 SHOTWELL: 55 of 545 differ, exactly the 55 RAF (Fujifilm X-Trans) ones; ARW/CR2/DNG/NEF/ORF/RW2 identical. Metadata identical (exiv2 -pa diff empty); first differing byte inside the entropy-coded data (SOS at 14319, first diff ~401,845), sizes differ by up to ~200 bytes.
- Cause: libraw 0.21.5 (Ubuntu libraw23t64, linked to libgomp). dcraw_emu on one RAF (IMG_000477.RAF) 3 times: 3 different checksums; with OMP_NUM_THREADS=1: 3 identical. Two threaded decodes differ in 121 of 78,137,460 samples, at most 11/255. So: the pixels differ, from libraw's OpenMP X-Trans path; nothing that Shotwell writes.
- Consequence for the checks: SHOTWELL cases are compared with OMP_NUM_THREADS=1 in the case (both builds), which makes them byte-for-byte comparable.

## Item 5 results (own-i5 = 1bc33b7d without the hook)
- Matrix vs own-base: default cases all SAME except ambiguous x2 (decided). Developers: EMBEDDED raw600/rawjpeg600/s1-n99-pairs SAME; SHOTWELL s1-n99-pairs SAME; raw600 and rawjpeg600 SHOTWELL DIFFERENT only in RAF developments (libraw OpenMP), rerun with OMP_NUM_THREADS=1.
- Counters after (own-i5): MAIN_RAW_DEVELOPMENT_READ 0 in all 9 (before 0/545/99 per developer); LIBRARY_PHOTO_GENERATE_THUMBNAILS 0 in all 9 (before 0). Wall times not comparable (other jobs ran at the same time).
- Grep: RawDeveloper.develop() is called only in RawDevelopment; RawDevelopment.choose() is the only choice, called by Photo.set_raw_developer, RawDevelopment.make (worker), and LibraryImportStages.analyze (shows the camera JPEG?).

- SHOTWELL with OMP_NUM_THREADS=1, own-base vs own-i5: raw600 SAME (545 photos, 545 backing, 0 differences), rawjpeg600 SAME (545 photos, 1090 backing, 0 differences).
- Developer changed by hand (SHOTWELL_BENCHMARK_SET_DEVELOPER, own-base-dev vs own-i5d, OMP_NUM_THREADS=1, settle 8 s): 5/5 SAME: s1-n99-pairs CAMERA->SHOTWELL (198 backing rows each), SHOTWELL->EMBEDDED, SHOTWELL->CAMERA; raw600 EMBEDDED->CAMERA (436 backing), SHOTWELL->EMBEDDED (545 backing).

## Item 6 names, own-base side (names.sh run 2026-12-03 17:46, own-i6 aborted, see README)

```
##### collide-pairs workers=1
./2024/08/08/IMG_0001.CR2 644
./2024/08/08/IMG_0001.JPG 644
./2024/08/08/IMG_0001_1.CR2 644
./2024/08/08/IMG_0001_1.JPG 644
./2024/08/08/IMG_0002.CR2 644
./2024/08/08/IMG_0002.JPG 644
./2024/08/08/IMG_0002_1.CR2 644
./2024/08/08/IMG_0002_CR2_embedded.jpg 644
./2024/08/08/IMG_0003.JPG 644
./2024/08/08/IMG_0003.ORF 644
./2024/08/08/IMG_0003_1.JPG 644
./2024/08/08/IMG_0004.JPG 644
./2024/08/10/IMG_0004.CR2 644
##### collide-pairs workers=default
./2024/08/08/IMG_0001.CR2 644
./2024/08/08/IMG_0001.JPG 644
./2024/08/08/IMG_0001_1.CR2 644
./2024/08/08/IMG_0001_1.JPG 644
./2024/08/08/IMG_0002.CR2 644
./2024/08/08/IMG_0002.JPG 644
./2024/08/08/IMG_0002_1.CR2 644
./2024/08/08/IMG_0002_CR2_embedded.jpg 644
./2024/08/08/IMG_0003.JPG 644
./2024/08/08/IMG_0003.ORF 644
./2024/08/08/IMG_0003_1.JPG 644
./2024/08/08/IMG_0004.JPG 644
./2024/08/10/IMG_0004.CR2 644
##### collide-pairs:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=1
./2026/11/06/IMG_0001.CR2 644
./2026/11/06/IMG_0001.JPG 644
./2026/11/06/IMG_0001_1.CR2 644
./2026/11/06/IMG_0001_1.JPG 644
./2026/11/06/IMG_0002.CR2 644
./2026/11/06/IMG_0002.JPG 644
./2026/11/06/IMG_0002_1.CR2 644
./2026/11/06/IMG_0002_CR2_embedded.jpg 644
./2026/11/06/IMG_0003.JPG 644
./2026/11/06/IMG_0003.ORF 644
./2026/11/06/IMG_0003_1.JPG 644
./2026/11/06/IMG_0004.CR2 644
./2026/11/06/IMG_0004.JPG 644
##### collide-pairs:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=default
./2026/11/06/IMG_0001.CR2 644
./2026/11/06/IMG_0001.JPG 644
./2026/11/06/IMG_0001_1.CR2 644
./2026/11/06/IMG_0001_1.JPG 644
./2026/11/06/IMG_0002.CR2 644
./2026/11/06/IMG_0002.JPG 644
./2026/11/06/IMG_0002_1.CR2 644
./2026/11/06/IMG_0002_CR2_embedded.jpg 644
./2026/11/06/IMG_0003.JPG 644
./2026/11/06/IMG_0003.ORF 644
./2026/11/06/IMG_0003_1.JPG 644
./2026/11/06/IMG_0004.CR2 644
./2026/11/06/IMG_0004.JPG 644
##### ambiguous workers=1
./2024/08/08/IMG_1.CR2 644
./2024/08/08/IMG_1.JPEG 644
./2024/08/08/IMG_1.JPG 644
./2024/08/08/IMG_2.CR2 644
./2024/08/08/IMG_2.JPG 644
./2024/08/08/IMG_2.NEF 644
./2024/08/08/IMG_2_NEF_embedded.jpg 644
./2024/08/10/IMG_3.CR2 644
./2024/08/10/IMG_3.JPG 644
##### ambiguous workers=default
./2024/08/08/IMG_1.CR2 644
./2024/08/08/IMG_1.JPEG 644
./2024/08/08/IMG_1.JPG 644
./2024/08/08/IMG_2.CR2 644
./2024/08/08/IMG_2.JPG 644
./2024/08/08/IMG_2.NEF 644
./2024/08/08/IMG_2_NEF_embedded.jpg 644
./2024/08/10/IMG_3.CR2 644
./2024/08/10/IMG_3.JPG 644
##### ambiguous:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=1
./2026/11/06/IMG_1.CR2 644
./2026/11/06/IMG_1.JPEG 644
./2026/11/06/IMG_1.JPG 644
./2026/11/06/IMG_1_CR2_embedded.jpg 644
./2026/11/06/IMG_2.CR2 644
./2026/11/06/IMG_2.JPG 644
./2026/11/06/IMG_2.NEF 644
./2026/11/06/IMG_2_CR2_embedded.jpg 644
./2026/11/06/IMG_2_NEF_embedded.jpg 644
./2026/11/06/IMG_3.CR2 644
./2026/11/06/IMG_3.JPG 644
##### ambiguous:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=default
./2026/11/06/IMG_1.CR2 644
./2026/11/06/IMG_1.JPEG 644
./2026/11/06/IMG_1.JPG 644
./2026/11/06/IMG_1_CR2_embedded.jpg 644
./2026/11/06/IMG_2.CR2 644
./2026/11/06/IMG_2.JPG 644
./2026/11/06/IMG_2.NEF 644
./2026/11/06/IMG_2_CR2_embedded.jpg 644
./2026/11/06/IMG_2_NEF_embedded.jpg 644
./2026/11/06/IMG_3.CR2 644
./2026/11/06/IMG_3.JPG 644
##### collide workers=1
./2012/01/02/IMG_0001.JPG 644
./2012/01/02/IMG_0001_1.JPG 644
./2012/01/02/IMG_0001_2.JPG 644
./2012/01/02/IMG_0002.JPG 644
./2012/01/02/IMG_0002_1.JPG 644
##### collide workers=default
./2012/01/02/IMG_0001.JPG 644
./2012/01/02/IMG_0001_1.JPG 644
./2012/01/02/IMG_0001_2.JPG 644
./2012/01/02/IMG_0002.JPG 644
./2012/01/02/IMG_0002_1.JPG 644
##### collide:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=1
./2012/01/02/IMG_0001.JPG 644
./2012/01/02/IMG_0001_1.JPG 644
./2012/01/02/IMG_0001_2.JPG 644
./2012/01/02/IMG_0002.JPG 644
./2012/01/02/IMG_0002_1.JPG 644
##### collide:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=default
./2012/01/02/IMG_0001.JPG 644
./2012/01/02/IMG_0001_1.JPG 644
./2012/01/02/IMG_0001_2.JPG 644
./2012/01/02/IMG_0002.JPG 644
./2012/01/02/IMG_0002_1.JPG 644
```

Kept runs to delete (literal paths, in the work volume):

- /work/run.lEqC6I /work/run.kYD1vm
- /work/run.8XhMp2 /work/run.Elhv5k
- /work/run.pTYlNr /work/run.fknIJt
- /work/run.eCVsYD /work/run.Qjxs1V
- /work/run.BNYD5B /work/run.6uWW4R
- /work/run.STJezx /work/run.Xdh8en
- /work/run.jTZCjR /work/run.2RI8i8
- /work/run.N3dBJQ /work/run.eGzUU4
- /work/run.Qy6hyA /work/run.XqAWO6
- /work/run.y0zl6e /work/run.RU2XJ8
- /work/run.r7bCcy /work/run.Q29d5S
- /work/run.N6SMaf /work/run.ZoQnuw

## Item 6 names listing, own-base vs own-i6 (after the TypeRegistration fix)

```
##### collide-pairs workers=1
13 files in own-base, 13 in own-i6
6d5
< ./2024/08/08/IMG_0002.JPG 644
7a7
> ./2024/08/08/IMG_0002_1.JPG 644
10d9
< ./2024/08/08/IMG_0003.ORF 644
12c11
< ./2024/08/08/IMG_0004.JPG 644
---
> ./2024/08/08/IMG_0003_1.ORF 644
13a13
> ./2024/08/10/IMG_0004.JPG 644
-- own-i6:
./2024/08/08/IMG_0001.CR2 644
./2024/08/08/IMG_0001.JPG 644
./2024/08/08/IMG_0001_1.CR2 644
./2024/08/08/IMG_0001_1.JPG 644
./2024/08/08/IMG_0002.CR2 644
./2024/08/08/IMG_0002_1.CR2 644
./2024/08/08/IMG_0002_1.JPG 644
./2024/08/08/IMG_0002_CR2_embedded.jpg 644
./2024/08/08/IMG_0003.JPG 644
./2024/08/08/IMG_0003_1.JPG 644
./2024/08/08/IMG_0003_1.ORF 644
./2024/08/10/IMG_0004.CR2 644
./2024/08/10/IMG_0004.JPG 644
kept: /work/run.8qJehw /work/run.Bx4o02
##### collide-pairs workers=default
13 files in own-base, 13 in own-i6
6d5
< ./2024/08/08/IMG_0002.JPG 644
7a7
> ./2024/08/08/IMG_0002_1.JPG 644
12d11
< ./2024/08/08/IMG_0004.JPG 644
13a13
> ./2024/08/10/IMG_0004.JPG 644
-- own-i6:
./2024/08/08/IMG_0001.CR2 644
./2024/08/08/IMG_0001.JPG 644
./2024/08/08/IMG_0001_1.CR2 644
./2024/08/08/IMG_0001_1.JPG 644
./2024/08/08/IMG_0002.CR2 644
./2024/08/08/IMG_0002_1.CR2 644
./2024/08/08/IMG_0002_1.JPG 644
./2024/08/08/IMG_0002_CR2_embedded.jpg 644
./2024/08/08/IMG_0003.JPG 644
./2024/08/08/IMG_0003.ORF 644
./2024/08/08/IMG_0003_1.JPG 644
./2024/08/10/IMG_0004.CR2 644
./2024/08/10/IMG_0004.JPG 644
kept: /work/run.cyLxVZ /work/run.uQ8SYZ
##### collide-pairs:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=1
13 files in own-base, 13 in own-i6
6d5
< ./2026/11/06/IMG_0002.JPG 644
7a7
> ./2026/11/06/IMG_0002_1.JPG 644
10d9
< ./2026/11/06/IMG_0003.ORF 644
11a11
> ./2026/11/06/IMG_0003_1.ORF 644
-- own-i6:
./2026/11/06/IMG_0001.CR2 644
./2026/11/06/IMG_0001.JPG 644
./2026/11/06/IMG_0001_1.CR2 644
./2026/11/06/IMG_0001_1.JPG 644
./2026/11/06/IMG_0002.CR2 644
./2026/11/06/IMG_0002_1.CR2 644
./2026/11/06/IMG_0002_1.JPG 644
./2026/11/06/IMG_0002_CR2_embedded.jpg 644
./2026/11/06/IMG_0003.JPG 644
./2026/11/06/IMG_0003_1.JPG 644
./2026/11/06/IMG_0003_1.ORF 644
./2026/11/06/IMG_0004.CR2 644
./2026/11/06/IMG_0004.JPG 644
kept: /work/run.7p68iS /work/run.Xs4KxA
##### collide-pairs:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=default
13 files in own-base, 13 in own-i6
6d5
< ./2026/11/06/IMG_0002.JPG 644
7a7
> ./2026/11/06/IMG_0002_1.JPG 644
-- own-i6:
./2026/11/06/IMG_0001.CR2 644
./2026/11/06/IMG_0001.JPG 644
./2026/11/06/IMG_0001_1.CR2 644
./2026/11/06/IMG_0001_1.JPG 644
./2026/11/06/IMG_0002.CR2 644
./2026/11/06/IMG_0002_1.CR2 644
./2026/11/06/IMG_0002_1.JPG 644
./2026/11/06/IMG_0002_CR2_embedded.jpg 644
./2026/11/06/IMG_0003.JPG 644
./2026/11/06/IMG_0003.ORF 644
./2026/11/06/IMG_0003_1.JPG 644
./2026/11/06/IMG_0004.CR2 644
./2026/11/06/IMG_0004.JPG 644
kept: /work/run.tQIYUX /work/run.eMFBaz
##### ambiguous workers=1
9 files in own-base, 11 in own-i6
3a4
> ./2024/08/08/IMG_1_CR2_embedded.jpg 644
6a8
> ./2024/08/08/IMG_2_CR2_embedded.jpg 644
kept: /work/run.em3Xwf /work/run.LVqIDe
##### ambiguous workers=default
9 files in own-base, 11 in own-i6
3a4
> ./2024/08/08/IMG_1_CR2_embedded.jpg 644
6a8
> ./2024/08/08/IMG_2_CR2_embedded.jpg 644
kept: /work/run.xLw8qO /work/run.NHPbwe
##### ambiguous:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=1
11 files in own-base, 11 in own-i6
names and modes: the same
kept: /work/run.zm8hhV /work/run.sQML13
##### ambiguous:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=default
11 files in own-base, 11 in own-i6
names and modes: the same
kept: /work/run.84A3tt /work/run.Mz6jJx
##### collide workers=1
5 files in own-base, 5 in own-i6
names and modes: the same
kept: /work/run.bQv7tq /work/run.jFGwr4
##### collide workers=default
5 files in own-base, 5 in own-i6
names and modes: the same
kept: /work/run.eb4eII /work/run.U9Z1G7
##### collide:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=1
5 files in own-base, 5 in own-i6
names and modes: the same
kept: /work/run.vxy6Zs /work/run.KonXdh
##### collide:SHOTWELL_BENCHMARK_LAZY_JOBS=1 workers=default
5 files in own-base, 5 in own-i6
names and modes: the same
kept: /work/run.rEkkgi /work/run.QYn8NO
```

- ambiguous, own-i5 vs own-i6, workers 1 and default: names and modes the same (11 files each). So the 2 extra *_CR2_embedded.jpg against own-base come from item 3 (decided), not item 6.
- collide-pairs default workers, checksums: IMG_0003.ORF+IMG_0003.JPG are b's pair (c5f7.., 283d..), IMG_0003_1.JPG is a's lone JPEG (b715..): b's pair was written first, and its two names are claimed together.

## Item 5, P8 (10 runs each, alternated, own-base vs own-i5)

- main ms/file median: own-base 0.661 (0.645-0.745), own-i5 0.671 (0.651-0.739); files/s median 1688 vs 1690. Mann-Whitney U = 36 of 100 (5% two-sided needs <= 23): no difference that the runs can see. Load was high at the start (25) and fell to ~4 by run 4; the order alternated.
- Owner's decision 2026-12-03: item 6's names kept (pairs share one stem and the RAW file's folder).

## Checks of items 5 and 6 (i56-checks.sh, 2026-12-03 20:13-20:26)

- own-i5: invariants 17 of 17 HOLD; crash4.sh 5 of 5 exit 0, problems 0.
- own-i6 matrix vs own-base (27 cases): SAME except ambiguous x2 (item 3, decided) and rawjpeg600. rawjpeg600 (rerun with both runs kept): 3815 differences, all the 545 camera JPEGs: each moved from its own date folder (2013/01/01 or 2013/01/02) to its RAW file's folder, same name, same bytes; the 545 RAW files in the same place; contents the same multiset; modes 644 in both. That is the decided folder rule (the corpus's JPEGs have another date than their RAW files).
- own-i6 collide-pairs (default workers): IMG_0002_1.JPG and 2024/08/10/IMG_0004.JPG (14 differences, all of the two files; IMG_0001 order nondeterministic, paired by bytes). Lazy: IMG_0002_1.JPG only (7 differences).
- own-i6: invariants 17 of 17 HOLD; crash4.sh 5 of 5 exit 0, problems 0.
- Camera: cam-own-base vs cam-own-i5: 6 alternated 0 differences, 2 self 0. cam-own-base vs cam-own-i6: 6 alternated 0, 2 self 0. Each 99 photos, 198 files, 297 thumbnails. Modes the same: the downloads were 644 already (umask 022), so 0600 changes nothing here. The item 4 thumbnail difference did not come back (0 in 4 more self runs).

## Final speed, own-base vs own-i6 (final-speed.sh, 2026-12-03 20:15-20:36)

- P8 10 runs: main 0.690 vs 0.702 ms/file, files/s 1645 vs 1645; U 41 of 100; permutation p 0.42; pooled with the item 5 batch p 0.33.
- 3 runs each, load 8-11: raw600 124.6 vs 120.0 files/s (main 1.018 vs 0.798); rawjpeg600 274.6 vs 292.7 (1.457 vs 0.605); rawjpeg600 lazy 216.6 vs 240.4 (1.303 vs 0.420); real3k 603.0 vs 594.8 (0.311 vs 0.297); real3k lazy 543.1 vs 567.3 (0.240 vs 0.269). RAW runs exit 1 in both builds: 55 skipped files, the same as the matrix.

## P8, 30 more runs each (2026-12-03 21:09-21:21, load 4.4-7.0)

- main 0.675 (own-base) vs 0.686 (own-i6) ms/file, U 519/900, permutation p 0.42; paired by run index i6 higher in 20/30 (sign p ~0.10). files/s 1649 vs 1705 (p 0.47). Owner: keep (not chasing ~1.5% main-thread time with the same throughput and simpler code).
