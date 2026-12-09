# The v2 import: a structural audit (2026-12-03)

For the owner and for the engineer (or agent) who works on the next round. It records where the v2 import does one job in more than one way or in more than one place, and where its structure is hard to follow. The goal that comes from it is `import-v2-owners-goal.md`.

## How this was done

The code is `joe/import-v2-ids` at `af74e689` (fork PR #75). Two reviews read it independently: one traced one file through the import and checked the rules of "The structure it must end up with" in `import-v2-goal.md`; the other listed, for each job, every place in `src` that does it. The main claims were then checked again in the code. Nothing was built or run.

Each claim says how it is known:

- **checked**: read in the code, and read again after the review;
- **read**: read in the code by a review;
- **inferred**: from names or grep only.

The abbreviations are `BI` for `src/BatchImport.vala`, `LIS` for `src/import/LibraryImportStages.vala`, `IP` for `src/import/ImportPipeline.vala` and `PA` for `src/import/PhotoAnalyzer.vala`. Line numbers are at `af74e689`.

## What holds

- **The pure layer** (`FileFacts`, `BufferedFileReader`, `ThumbnailMaker`, `ImportPipeline`, `ImportIndex`, `RawJpegPairing`, `FolderWalk`) has no dependency on the app: no `Gdk`, `Photo`, `LibraryPhoto`, `Config` or tables. (read)
- **Hashing inside the import** has one owner, `BufferedFileReader`. (read)
- **The decision** (`ImportDecision.decide()`) is a pure function with a table test. (read)
- **`BatchImport.vala`** is 875 lines, under the limit of 1,000. (checked)
- **One path for photos.** `PhotoImportParams`, `PreparedFile`, `ReadyForImport`, `FileToPrepare` and the `WorkSniffer` are gone from the import. `PhotoImportParams` is left in `Photo.vala` and `DirectPhoto`, which are not the import. (checked)

## Probable bugs

These need a reproduction before anything else.

### B1. A camera pairs RAW and JPEG by one rule, and the import pairs them again by another (checked; not run)

- The camera page pairs first. `ImportPage.pair_up()` (`camera/ImportPage.vala:1131`) refuses a name with more than one RAW file or more than one JPEG ("not clear which belong together"), and leaves every file of that name as a job of its own.
- The import's listing pairs again. `ImportList.pair_files()` (`import/ImportList.vala:120`) runs `RawJpegPairing.find_pairs()` over every request, the camera's included. That rule pairs a RAW file with the JPEG next to it in name order, so it can pair files that the camera page refused to pair.
- The JPEG then goes through the v1 path. The pair sets `associated_job`, so `ImportRequest.prepare()` (LIS:77-88) calls the JPEG job's v1 `prepare()`. For a camera that is `CameraImportJob.prepare()` (`camera/DiscoveredCamera.vala:85-148`), which writes the JPEG into the library outside the record of what the import made and outside the journal.
- `write()` then writes the JPEG a second time (`write_download_next_to()`, LIS:307), with no camera name for it.

By the review's trace, the result is a copy that nothing undoes, which the LibraryMonitor can later import as a photo of its own. The benchmark's camera stand-in pairs the same way as the camera page (`pair_lazy_jobs()`, `BenchmarkImport.vala:369`), so the matrix can show this with a lazy case whose names are ambiguous.

### B2. `ImportIndex` ignores `NO_DUPE_DETECTION` (checked)

`BatchImport`, `Photo` and `Video` all test `#if !NO_DUPE_DETECTION`, but `ImportIndex` does not. In a build with `-Ddupe_detection=false`, the worker skips a file whose contents it has seen, and the decision then reports that file as `FILE_ERROR` (`ImportDecision.vala:201-208`), where it should be imported.

### B3. A failed camera download is reported as `FILE_ERROR` (read; the old behaviour is inferred)

`ImportDecision.decide()` (`ImportDecision.vala:173-181`) gives `FILE_ERROR` to a file that could not be read, `GPhotoError` included. `ImportResult.convert_error()` gives `CAMERA_ERROR`, which goes into the manifest's `camera_failed` list.

## Findings, most simplifying first

### 1. `ImportRequest` is a shared, mutable workspace (checked)

`ImportRequest` (LIS:11-127) has 15 fields. They are written:

- by the listing;
- by the dispatcher, through `prepare()` and `make_file()`;
- by the camera job, through `download()` (4 to 6 fields);
- by the workers, which overwrite `request.file` with the file in the library (LIS:289) and `request.associated` with the library copy of the camera JPEG (LIS:310);
- by the main thread.

`file` means the source in one place and the file in the library in another. The request reaches the stages as `Object source_data`, and is cast back in 5 places (LIS:227, LIS:273, BI:421, BI:443, BI:483). For a download, the objects point at each other: item, then request, then job, then request (`download_item`), then item.

Every write is recorded twice: once in `made` (the undo and the journal) and once in `written` (the blacklist). There are 10 identical lambdas `(named) => { request.made.add(named); }`. The two records are released together (BI:452-453, BI:674-675), and `written` a third time at BI:804.

The simpler shape:

- the source of a file is fixed once the listing has made it (the job, the file, the associated file);
- `download()` returns a value (the bytes, what the names are made from, the attributes);
- `write()` returns what it wrote;
- one record of the files made, which also does the journal and the blacklist.

### 2. The v1 camera path is still wired in (checked)

Both lazy jobs implement `download()`, so the v1 path does not run on a normal import. These are still in the code:

- `BatchImportJob.get_associated_file()`;
- `ImportRequest.associated_job`;
- the `job.prepare()` fallback in `ImportRequest.prepare()` and `make_file()`;
- `CameraImportJob.prepare()` and `save_image()`;
- `LazyCopyJob.prepare()`.

They are what B1 goes through. In the simpler shape, `download()` is the only way a lazy job gives its file, and a RAW file and its JPEG are paired once, by one rule, before the import's listing.

### 3. The kind of a file is decided in about 13 places (read)

- `ImportList:87`;
- LIS:58, LIS:90, LIS:230-234, LIS:259, LIS:274, LIS:329, LIS:355;
- PA:246-255, an `if` chain on the sniffed format;
- BI:373, BI:378, BI:583, BI:612, BI:625, BI:665.

The format from the extension (LIS:230) and the format from the contents (PA:243) both steer the work. `BatchImport` knows formats, which rule 4 forbids. A video never goes to an analyzer: its "analysis" happens in `write_video()` (LIS:377), which reads the metadata of the source (LIS:390), and then `VideoReader.prepare_for_import()` reads the copy again (LIS:403).

The simpler shape: one function gives the kind of a file once (JPEG, RAW, another photo format, video, or refused), and one dispatch sends it to its analyzer, a video analyzer included.

### 4. A RAW+JPEG pair is spread across 5 files, and the developer is chosen 3 times (checked)

The pair goes through:

- `ImportList:120`;
- IP:378-391;
- LIS:222, LIS:259 and LIS:302-344;
- PA:168 and PA:356;
- BI:596-648.

`PhotoAnalysis` carries 6 fields for it.

The developer is chosen three times:

1. on the worker (`Photo.prepare_raw_development_for_import()`, `Photo.vala:1149-1159`);
2. on the main thread, from `Config` (BI:625-631);
3. by `set_raw_developer()` (`Photo.vala:771-778`).

The import then deletes a development that was not used (BI:636), and checks whether the thumbnails must be made again (BI:642-646).

The main thread reads files in two cases:

- **The camera JPEG.** When the worker did not make the JPEG's backing row (`camera_backing` is null, as with the developer `SHOTWELL`; PA:178), `import_ready()` makes a bare row and `add_backing_photo_for_development()` reads the JPEG from its file (BI:611-618, `Photo.vala:700`).
- **The RAW file's metadata.** When there is no prepared development for the developer chosen, `set_raw_developer()` reads it from the file (`Photo.vala:776-777`).

Item 6 of the structure round ("the worker decides the development") was stopped. The worker already uses the main thread's rule, and the thumbnail fallback covers what only the main thread finds out. The main-thread reads were not part of that finding.

### 5. "Analyze" and "write" are split in name only (read)

`write()` changes the analysis that `analyze()` returned:

- the final file;
- the ids;
- the path and the time of the row;
- the paths of the backing rows;
- the development;
- the thumbnails;
- the kind, through `refuse_written()`.

The pipeline calls the two one after the other (IP:418-419). In the simpler shape, the analysis does not change after `analyze()`, and `write()` returns a record of what it wrote.

### 6. Thumbnails are made in about six ways, and the size rule is in three places (read)

The ways a thumbnail is decoded or scaled:

- `ThumbnailMaker`;
- the JPEG fallback in `PhotoAnalyzer` (PA:263-301);
- the RAW file's embedded thumbnail, or else the `RawReader` thumbnail role (PA:305-335);
- the scaled read and `GlycinReader.scale_down` chain of `ThumbnailCache` (`ThumbnailCache.vala:383`);
- `DecodedPictureReader.scale_simple()` (PA:68);
- a development read back from disk and scaled bilinear (PA:356, `ThumbnailCache.vala:420`).

The size rule is copied (PA:83 from `ThumbnailCache.vala:388-404`, PA:154 from `:420-430`). The rule for which format a photo's thumbnails are stored in is in three places (`Photo.vala:1678`, PA:378, LIS:368). The writers `import_thumbnails()` and `import_encoded()` have no callers.

A video gets three sizes from the HYPER scaler at import. After the interpretable check (`Video.vala:26-29`), only two of them are replaced, by another scaler.

Some of the copies are deliberate: they give the same pixels as the old code (PA:80-82, `ThumbnailCache.vala:386-389`).

### 7. Three library writers that behave differently (read)

- `write_bytes()` (`LibraryFiles.vala:213`) adds `0600` to the mode of the file. `write_download_into()` does not.
- `duplicate()` (`LibraryFiles.vala:76`) reads the metadata of the file again, and on a failed copy it logs the error and returns the destination (`:122-126`). The import still uses it for the camera JPEG of a pair that it did not read (LIS:315).
- The camera JPEG of a pair is named next to its RAW file for a download, and in its own date folder for a folder copy. That follows the old import, so it looks deliberate.

`equiv.py` does not compare the modes of files.

### 8. `BatchImport` does more than commit (read)

Beyond the commit and the reports, `BatchImport` also has:

- the listing's `Workers` thread (BI:54, BI:281);
- the tuning of the pipeline from environment variables (BI:39-44, BI:688-737);
- an 80-line adapter that makes the library a `ImportLibraryView` (BI:338-417);
- knowledge of formats (finding 3);
- three queues and two timers between an outcome and the collections: the pipeline's idle source, `display_imported_queue` with its 125 ms timer, and `ready_sources`, flushed at 10.

The main thread's extra 44 µs per file at P8 (`import-v2-ids-report.md`) is in exactly the callbacks of those timers.

### 9. "The first file with these contents in this import" is kept twice (read)

The rule is kept in `ImportIndex.first_in_import` (`ImportIndex.vala:43`) and again in `BatchImport.Library.seen` (BI:341). They agree today, because the outcomes arrive in the order of the files. The second exists only to name the earlier file.

### 10. 11 types carry the facts of one file (read)

`import-v2-goal.md` allows four. These carry them now:

- `ImportRequest`
- `ImportItem`
- `FileFacts`
- `LoadedFile`
- `ImportOutcome`
- `ImportAnalysis`
- `PhotoAnalysis`
- `VideoImportParams`
- `ImportCase`, which copies 9 fields (BI:420-438)
- `CompletedImportObject`
- `BatchImportResult`

Copied along the way:

- the path: item, then facts, then `ImportCase`, and `request.file`;
- the associated file: `request.associated`, then `item.associated_path`, then `facts.associated.path`;
- the bytes of a download: the request's `download_item.contents`, then `item.contents`, then `facts.contents`;
- the final file: `analysis.final_file`, `request.file`, `row.master.filepath` and `VideoImportParams.file`.

### 11. Code that nothing uses (read)

- `LibraryPhoto.import_failed()` (`Photo.vala:5251`)
- `Video.import_failed()` (`Video.vala:235`)
- `discard_developments_of_failed_import()` (`Photo.vala:852`)
- `BatchImport.get_untrash_duplicates()` and `get_mark_duplicates_online()` (BI:164, BI:172)
- `ThumbnailCache.import_thumbnails()` and `import_encoded()`, with their helpers (`ThumbnailCache.vala:231`, `:240`, `:582`, `:604`)
- `ImportOutcome.is_success`, which only tests use

### 12. The journal names developments with a copied rule (read)

`RawDeveloper.develop()` takes no `ClaimFunc`, so a development goes into the journal after its file exists (LIS:336). For a development that was not noted, the journal scans the siblings of the master, using a copy of the naming rule (`ImportJournal.vala:111-116`). The comment there cites `RawDeveloper.development_basename()`, which does not exist.

## Outside the import

These are for a later round (rule 6 of `import-v2-goal.md`).

- **Hashing.** There are four rules for when to make an MD5: `LegacyHashes.may_match_any()`, `may_match(size)`, `has_legacy_photos()`, and "the row has one" (`HashBackfill`). The RAW and Glycin sniffers read the file again to hash it; Glycin ignores the bytes it was given (`GlycinSupport.vala:250-268`).
- **Moved files.** `FindMoveJob` and `RuntimeFindMoveJob` (`LibraryMonitor.vala:101`, `:174`) do one job with different rules for which photo is free to be the moved file: "the master file is missing" against "the photo is offline". They can match differently.
- **The rules of a folder.** `FolderWalk` skips folders whose names begin with a dot, follows no symbolic links, and honours `.nomedia`. `DirectoryMonitor` (`DirectoryMonitor.vala:902-990`) skips what GIO calls hidden (`.hidden` lists included), follows symbolic links to folders, and honours `.nomedia`. Both walk the library: `FolderWalk` at start-up (`main.vala:299`), `DirectoryMonitor` for the monitor's auto-import.
- **Reimport.** It maps metadata to the row again (`Photo.vala:1368-1408`), a copy of `PhotoAnalyzer.describe()`.

## What was not covered

- The camera's listing in `DiscoveredCamera` past line 652, and the rest of the camera page.
- The reimport of editables and developments.
- `MetadataWriter`, `Tombstone`, `ImportManifest` and `src/threads/`.
- The tests and `build-aux`.
- Whether `PhotoFileInterrogator` should be gone already (rule 7 of the definition of done in `import-v2-goal.md`).
