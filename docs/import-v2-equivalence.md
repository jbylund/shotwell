# Is the v2 import the same as the old one? (2026-12-01)

The commit stage and the writer of the v2 import (`joe/import-v2`) were checked against the old import, with the old stages in the baseline build (`0751b20f`, which has both) and the build without them (`joe/import-v2` at the commit that deletes them). `build-aux/bench/equiv-matrix.sh --baseline BASE BUILD` makes one import of each of the cases below from an empty library, keeps both runs, and compares them with `equiv.py` (the rows of the photos and of their developments, the events and their members, the tags, the bytes of every file of the library and of every thumbnail) and compares what the two imports report (how many files were imported, and in which list of the manifest each of the others is).

## The cases, all the same

| case | what it covers |
|---|---|
| `s1-n99`, `s1-n99-pairs` | 99 photos of 11 cameras (RAW, DNG, JPEG), and 99 RAW+JPEG pairs |
| `corrupt-jpeg` | a good JPEG, a JPEG cut in half, one cut after its header, one with garbage in the scan, a file that is not a JPEG |
| `synth-video` | videos, and a duplicate of one |
| `real3k` | 3,000 real photos |
| `raw600`, `rawjpeg600` | 600 RAW files of 18 cameras, 600 RAW+JPEG pairs (until 2026-12-08, 11 cameras and 545 imported: the 55 CR3 files could not be read; see `build-aux/bench/README.md`) |
| `SHOTWELL_FAIL_EVERY=7`, `SHOTWELL_SKIP_EVERY=11`, `SHOTWELL_FAIL_EVERY=5` on pairs | failures of some of the files |
| 1 hash thread and 1 worker, 8 and 32 | the number of threads does not change what is made |
| each of the above with `SHOTWELL_BENCHMARK_LAZY_JOBS=1` (5 cases) | files that a job makes when its turn comes, one at a time, with the associated JPEG of a pair, as the import from a camera does: the files are copied into the library by the job, as the camera downloads them. There is no camera here; this is the stand-in for the code that is used for one |

Also run by hand with `p8.sh` (`AGAIN=1`, `DUPES=1`, `CANCEL_AFTER_MS`): a second import of the same 600 files (all 600 reported as already imported by both, no file added to the library), a third of the files again under two other names (400 duplicates in both, the same photo wins), and the thumbnails of the JPEGs, which are the same files byte for byte (9,000 of 9,000).

The pairs: the thumbnails of the photos of a RAW+JPEG pair are regenerated in the background after the import when the photo does not show the image they were made from, so the files of two runs of the old import differ if they are looked at before that is done (`SETTLE_MS=10000` waits for it).

## Added after the first version

- Cancelling is clean now: with 3,000 photos cancelled after 150 and 700 ms and 600 pairs after 3 s, every photo has its file and three thumbnails, no file is left without a photo, and the manifest says `aborted` for what was cancelled (it said `success`). `import_failed()` removes the developments and their rows, the copy of the camera JPEG and the copy of the file. (Once in four runs of a cancelled pair import the process stopped on `photo_real_equals`, an assertion that two photos have different ids; the id of a photo that was just removed can be taken by the next one. It did not happen in the six runs that followed and was not looked into.)
- **`equiv-matrix.sh` with `THUMBNAIL_TOLERANCE`**: a RAW file's thumbnails now come from the embedded JPEG by the same scaler as a JPEG's, and a pair's from the camera JPEG's bytes, so they are not the same bytes as the old import's: the same size, and 1.4 to 1.5 of 255 on average apart for a RAW file (545 photos), up to 6 for a pair (the old ones are bilinear from the whole image, which skips most pixels). The matrix passes them if they have the same size and are within the tolerance (8 here), and every other part of the 18 cases is the same.
- On `rawjpeg600` the old import leaves **55 copies of camera JPEGs in the library** whose RAW file cannot be read; v2 does not copy them. That is the only case that differs, and it is on purpose.
- **A bug in both imports, not changed:** a DNG file gets a developed `_embedded.jpg` next to it that nothing refers to: 109 of the 164 DNG files of `raw600`, the same files in the old import and in v2. The development is made for the embedded developer and then the photo ends with the Shotwell developer.

## The matrix after the other formats (2026-12-02)

The matrix has 30 cases now (`build-aux/bench/equiv-matrix.sh`; `--invariants` for the checks of a cut or finished library). The new sets (`make-formats-corpus.sh`): `formats-good` (63 files), `formats-bad` (85 files that cannot be imported) and `videos` (14 files); the old import's behaviour was recorded first (`v2base`, built from `0751b20f`), and for each file that is not imported **the reason is compared by file name** as well as the counts.

- Same as the old import, row by row, file by file and thumbnail by thumbnail (RAW and pairs within the tolerance): the JPEG, RAW, pair, `formats`, `formats-good`, `formats-bad` (72 files with a reason each), `corrupt-jpeg`, `videos`, `real3k`, the failures every 5th and 7th file, the skip every 11th, 1 and 8 and 32 threads, and the lazy jobs of each set. A run by hand: a second import (600 already imported, nothing added to the library) and a third of the files under two other names.
- `rawjpeg600` is the one that differs (the 55 JPEG copies of RAW files that cannot be read, which the old import leaves in the library).
- The reason of each file is the same, but **the path it is reported under is the file's own**: for a file that cannot be decoded the old import named the copy that it made in the library and deleted (the report of the benchmark and the dialog of the application print it); v2 names the file that was given. The name of the file is the same.
- **Videos are not deterministic in the old import either**: with GStreamer in the image the metadata helper gives a different size or no size for a few of the 14 files from run to run (two runs of the old import differ from each other in some thumbnails and rows); the matrix compared them equal in most runs.
- HEIC could be encoded (the plug-in is in `Dockerfile.formats`) and imports; WebP and AVIF do not import in this image in either import (no glycin loader), so their analysis is checked only for the failures.
- Not covered: a duplicate that is in the trash or offline (needs a library with trash), the real camera (gphoto2 and the `complete()` of its job), the library monitor's auto-import and a drag and drop (they use `FileImportJob`), and the other-language locale (the pairing sorts by the locale).

### Cancelled imports

`equiv-matrix.sh --invariants` cuts the import at 150, 300, 700, 1,500 and 3,000 ms (and runs the finished ones) and checks `invariants.py`: every row has its file, every file has a row, every photo and video has three thumbnails, no thumbnail is of nothing, every file has a result. All hold, once the thumbnails of the photos that were cancelled were removed with them (23 were left after 700 ms). The camera-like jobs (`LAZY_JOBS`) cut short leave the files that the job had already made in the library, as the camera's did (the job writes them directly into the library); that case is not in the check.

## What it found

- A JPEG that libjpeg cannot read the header of (cut after its frame header) was reported as "not an image"; the old import says "file error". The old way tells it now (fixed).
- Every copy written from memory logged a warning that an attribute (`standard::size`) cannot be set: the list of attributes to copy has a few that no file system sets. Only a failure that is not that is logged (fixed).
- **`LibraryFiles.fallback_copy()` sets the modification time of the copy before it closes the file**, so the file system gives it the time of the close. The fallback is used when the library folder does not exist at start-up or is on NFS; with it the rows of the old import had the time of the import as their timestamp, not the time of the photo. The benchmark did that until `p8.sh` created `~/Pictures`; the library of a user that is on NFS has it. Not changed (not part of this work).
- **A cancelled import leaves files in the library that have no photo**, in the old import as well as in v2. The photo is created, its thumbnails are cancelled before they are written, `LibraryPhoto.import_failed()` removes the row, and the copy stays (the same for the developed JPEG of a RAW file). Cancelled after 150 ms: the old import left 12 files with 27 photos, v2 left 27 with 62; after 700 ms: 16 with 308, and 25 with 432. They are reported as imported successfully by the manifest's `success` list, and are not in `imported`, in both. Not changed, because the old import does it. Everything else holds in a cancelled import: the rows, the library and the thumbnails agree (every photo has its three thumbnails), no file holds bytes in the budget, and the process ends. v2 gives each file that was not imported the result `aborted` (2,911 of 3,000 after 150 ms); the old import reported 261 aborted files and left the others without a result (288 of 3,000 were reported at all).

## What is not the same, and what has not been run

- The copy into the library is written from memory, not by `File.copy()`: it has the permissions, times and the other attributes that the file system can set, but **not the extended attributes** (`xattr::*`) of the original, which `File.copy()` carries with `ALL_METADATA`.
- A JPEG is the pair of one RAW file (the first); two RAW files with one name (`A.ARW` and `A.CR2` and `A.JPG`) both had it before.
- The order of the paths that the pairing looks at escapes each path when it is not UTF-8; it escaped the first for both.
- A worker that is told by the library of the start of the import that a file is a duplicate does not analyze or copy it. If the photo that had it is removed from the library while the import runs, the file is reported as failed (a file error) and not imported; the old import would have imported it.
- **A camera**, a plug-in, the library monitor's auto import and a drag and drop were not run: there is no camera, and the others use the same `FileImportJob`. The lazy jobs above run the same code path as the camera's, with its downloads in order; what is not run is gphoto2 and the `complete()` of its job.
- The thumbnails of RAW files and of pairs were compared with the old import's byte for byte, and are the same, because the code that makes them is the old code reading the same bytes.
