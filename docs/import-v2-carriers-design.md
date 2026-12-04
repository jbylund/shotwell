# Design: one record for each file of the import

Status: proposed, 2026-12-03. It follows the owners round (`import-v2-owners-report.md`). That round gave each job of the import one owner, but the types that carry the facts of one file grew from 11 to 14. This design says which of them merge, which stay and why, and how to check that nothing changes.

Every claim says whether it was read from the code, measured, or is a guess. "Read" means read at `3ed911f3` on `joe/import-v2-owners`.

## The problem

A file of the import is carried by different objects in different stages. Some of those objects only pair two others. Some copy fields that another object already has. A reader of the import meets these types first, and has to learn which copy is the true one.

The rule in `import-v2-goal.md` ("The structure it must end up with", rule 3) is: "The facts go `FileFacts` -> analysis -> outcome -> the registration of the photo, each made once and not copied into another class." It set a limit of four types. The import has 14.

## The 14 types (read)

| Type | File | What it holds | Who makes it, on which thread |
|---|---|---|---|
| `ImportRequest` | `LibraryImportStages.vala` | What the source knows: the job, the file, the paired JPEG and its job, copy or not, the kind and the format by name | The listing (a Workers job) |
| `ImportItem<S>` | `ImportPipeline.vala` | The pipeline's handle of a file: the path, the order, the path of the paired file, a prepare function, the bytes of a download in transit (`contents`, `associated_contents`, `hold`), the source `S` | `BatchImport`; the dispatcher fills `sequence`, and `prepare` fills `path` and the bytes |
| `FileFacts` | `FileFacts.vala` | The bytes, the size, the time and the hashes of the file, and of its paired file (a second `FileFacts`). Also `sequence` and `path` | A reader |
| `LoadedFile<S>` | `ImportPipeline.vala` | An item and its facts, and nothing else | A reader, for the work queue |
| `ImportOutcome<S,A,W>` | `ImportPipeline.vala` | The item, the facts, the analysis, the record of what was written, the error | A reader (on an error) or a worker |
| `ImportAnalysis` | `LibraryImportStages.vala` | The kind of the analysis, and a refusal, a `PhotoAnalysis` or a `VideoAnalysis` | A worker |
| `PhotoAnalysis` | `PhotoAnalyzer.vala` | The photo's row, keywords, metadata, thumbnails and the camera JPEG's row | A worker |
| `PhotoThumbnails` | `PhotoAnalyzer.vala` | The thumbnails of a photo, and the image they were made from | A worker |
| `VideoAnalysis` | `LibraryImportStages.vala` | A video's metadata, read once | A worker |
| `ImportWritten` | `LibraryImportStages.vala` | What was written: the files, the developments, the thumbnails, the ids, the video made ready | A worker |
| `VideoImportParams` | `video-support/VideoImportParams.vala` | An IN/OUT bag for `VideoReader.prepare_for_import()` and `Video.import_create()`: the file, the import id, the hash, the metadata, the thumbnails, the row | A worker |
| `ImportCase<S>` | `ImportDecision.vala` | What `decide()` needs, copied from the outcome: 12 fields | The main thread (`BatchImport.case_of()`) |
| `BatchImportResult` | `ImportManifest.vala` | One line of the report | The main thread, and the listing |
| `CompletedImportObject` | `BatchImport.vala` | A photo or video on its way to the observers: the source, the job, the report line, the preview, the files | The main thread |

## What is copied, or carried twice (read)

1. **`FileFacts.sequence` and `FileFacts.path`** copy `ImportItem.sequence` and `ImportItem.path`. A grep of `src/` and `test/` finds no reader of either field (`facts.sequence`, `facts.path`, `associated.path`). `BufferedFileReader` takes them only to store them.
2. **`ImportCase.source_identifier`** is written in `case_of()` and read nowhere: `decide()` does not use it, and `failure_of()` asks the job again.
3. **The bytes of a download have two homes.** `prepare` puts them on the item (`contents`, `associated_contents`, `hold`); the reader moves them to a `FileFacts` and sets the item's fields to null. For a folder file, the bytes are only ever in `FileFacts`.
4. **`LoadedFile` and `ImportOutcome` are pairs and tuples.** `LoadedFile` is `(item, facts)` for one queue. `ImportOutcome` is `(item, facts, analysis, written, error)` for the reorder buffer and `deliver()`. Neither has a rule of its own.
5. **`VideoImportParams` copies what the import has already.** It takes the file of `ImportWritten`, the import id of the stages, the hash of `FileFacts`, and the metadata of `VideoAnalysis`, and it gives back a row. It is used only by the import: `LibraryImportStages.vala`:433, `VideoReader.prepare_for_import()` and `Video.import_create()`.
6. **`ImportCase` copies 11 more fields** from the outcome, the request and the analysis.

## The proposal

Five steps, one commit each, in this order. No step changes what the import gives.

### Step 1. Delete the fields that nothing reads

- `FileFacts.sequence` and `FileFacts.path`, and the two parameters of `BufferedFileReader.read()` and `from_memory()` that fill them.
- `ImportCase.source_identifier`.

Check: the build, the tests, and the matrix. This is deletion only; if the compiler finds a reader that the grep missed, this design is wrong about it, and the field stays.

### Step 2. One record of a file in flight: `ImportItem` is the outcome

`ImportItem<S, A, W>` takes the fields of `ImportOutcome`: `facts`, `analysis`, `written` and `error`. The queues and the reorder buffer carry the item. `deliver()` gives the committer the item. `LoadedFile` and `ImportOutcome` go.

- **The rule that makes this safe:** each field is written by one stage, before the item is handed to the next stage's queue, and only read after.
  - The dispatcher writes `sequence`, `path` and what `prepare` makes.
  - A reader writes `facts`.
  - A worker writes `analysis`, `written` and `error`.
  - The main thread only reads.

  The queues are the hand-off: their lock is what makes one stage's writes visible to the next. This is the rule that `ImportRequest` already follows, and the pipeline already works this way with the two tuples; the merge only stops making a new object at each hand-off.
- **What it costs:** `ImportItem` gets three type parameters (`new ImportItem<ImportRequest, ImportAnalysis, ImportWritten>(...)` in `BatchImport`; `ImportPrepareFunc` and `ImportOutcomeFunc` follow). `testImportPipeline.vala` and `ImportV2Driver.vala` change with it.
- **What it keeps:** the pipeline stays generic and pure. It compiles in its own test executable and knows nothing of `ImportRequest`.

### Step 3. The bytes have one owner: `FileFacts`

`prepare` makes the download's `FileFacts` (the bytes, the hold, and the paired file's bytes) instead of parking them on the item. The reader hashes the bytes into it, as it hashes a download now. `ImportItem.contents`, `associated_contents` and `hold` go.

- **What it costs:** a download's `FileFacts` exists before its hashes do, so `hashes` is unset for the time between `prepare` and the reader. No stage reads the facts in that time (read): the reader is the first.
- **Why not leave it:** with this step, "who holds the bytes in the budget" has one answer for every source. Today it has two, and the hand-over between them is in `read_loop()`.

This step is the one with a real trade, a field that is unset for a while against a second home for the bytes. If the owner prefers not to have the unset field, skip it: steps 1, 2, 4 and 5 do not depend on it.

### Step 4. `VideoImportParams` goes

`VideoReader.prepare_for_import()` takes what it reads from: the written file, the import id, the hash, the `VideoAnalysis` and the thumbnails. It returns the `VideoRow`. `Video.import_create()` takes the row. `ImportWritten.video` holds the row and the thumbnails.

Check first (not done): that nothing outside the import calls the two functions. The grep finds none in `src/`. Also remove `typeof(VideoImportParams)` from `TypeRegistration`.

### Step 5. `ImportCase` stays, smaller

`ImportCase` is the input of `decide()`, and that is why it is a copy. `decide()` is pure: `testImportDecision` compiles `ImportDecision.vala` without the stages. The analysis type is in `LibraryImportStages.vala`, which uses the library. To read the record, `decide()` would need the stages' types, or an interface that copies the same fields by another name. Neither is simpler than a value made in one function (`case_of()`).

So it stays. Step 1 removes its unread field, and the report counts it as a carrier.

## What stays, and why

| Type | Why it stays |
|---|---|
| `ImportRequest` | It is the source `S`: what the listing knows. Merging it into `ImportItem` would make the pipeline know the library's jobs, so it would no longer be pure |
| `FileFacts` | The bytes and the hashes, the pure layer's one record of a read |
| `ImportAnalysis`, `PhotoAnalysis`, `VideoAnalysis` | One type of five kinds: a refusal, a photo or a video. `PhotoAnalysis` and `VideoAnalysis` are its variants, not copies |
| `PhotoThumbnails` | One part of `PhotoAnalysis`, which `ImportWritten` also uses. Item 7 of the owners goal (thumbnails by one path) is the place to change it |
| `ImportWritten` | The record of what a worker wrote, which the committer undoes or keeps |
| `ImportCase` | Step 5 |
| `BatchImportResult` | The report's public type. `Dialogs`, the camera page, `LibraryMonitor` and the manifest use it. Changing it changes the reports, which is the owner's decision and not this design's |
| `CompletedImportObject` | It lives only on the main thread, between the commit and the observers. It could become the item with the photo and the report line, but it copies nothing that another type holds. Left for item 8 of the owners goal (`BatchImport` is the commit and the reports) |

## The end, and the measure

- **Types:** 14 → 11. `LoadedFile`, `ImportOutcome` and `VideoImportParams` go.
- **Copies:** 6 kinds → 1. Fields that copy a fact another carrier holds:
  - `FileFacts.sequence`, `FileFacts.path` (gone);
  - the download's bytes on the item (gone with step 3);
  - `ImportCase.source_identifier` (gone);
  - `VideoImportParams` (gone);
  - `ImportCase`'s 11 others (kept, step 5).
- **Lines:** a guess of 80 to 150 fewer in `src/`. The work is in `ImportPipeline.vala`, `BufferedFileReader.vala`, `LibraryImportStages.vala`, `BatchImport.vala`, `VideoReader.vala` and `Video.vala`.

The limit of four in `import-v2-goal.md` is not reached, and this design does not try to reach it. The four it names (`FileFacts`, the analysis, the item with the request, the result) are the four *stages* of a file. With this design each stage has one type, or one sum type, plus:
- the request, which keeps the pipeline pure;
- the decision's input, which keeps `decide()` pure;
- the report types, which are not the import's to change.

I propose that the measure be "no fact is copied into a second type, except the decision's input", in place of the count.

## Checks, for each step

- The build, and the tests: 24 of 24, with `testImportPipeline`, `ImportV2Driver` and `testImportDecision` changed as needed.
- The matrix against `own-base` at `THUMBNAIL_TOLERANCE=8`. Every case is SAME, except the changes the owner already decided (the `ambiguous` names, item 6's names and folders). Compare against the end of the owners round as well (`own-i6`): there, every case must be SAME.
- The invariants, `crash-check.sh` for folders and lazy jobs, and `cam2-import.sh` with the order alternated. Steps 2 and 3 change the hand-off of a download's bytes, so the camera check matters for them.
- P8, 10 runs interleaved. Step 2 changes what `deliver()` gives the main thread (one object less per file), so P8 is the gate for it. Following the owner's stance (2026-12-03): a main-thread difference within the noise, with the same files/s, is acceptable.
- A class that a thread is the first to use must be in `TypeRegistration`. The pipeline's generic types are registered on the main thread today, because `BatchImport` makes the items there, and `start()` passes `LoadedFile` and `ImportOutcome` as type arguments of the queues (read; Vala calls their `get_type()` there). After step 2 the item's type is still made on the main thread. After step 3 `prepare` makes a `FileFacts` on the dispatcher, and `FileFacts` is already in use before that. A -Dbenchmark build stops at the first import if this is wrong, so run one before the matrix.

## Questions for the owner

1. Step 3: one owner for the bytes, at the cost of a `FileFacts` whose hashes are unset until the reader runs. Do it, or skip it?
2. The measure: keep the limit of four types, or replace it with "no fact copied into a second type, except the decision's input"?
3. `CompletedImportObject`: in this design, or with item 8?

## Not in this design

- `BatchImportResult` and the reports.
- The thumbnails' types (item 7 of the owners goal).
- What `BatchImport` does on the main thread between an outcome and the collections (item 8).
