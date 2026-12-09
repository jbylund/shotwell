# Design: the stages and the unit of an import

Status: proposed, 2026-12-03. It follows the owners round (`import-v2-owners-report.md`). That round gave each job of the import one owner, but the types that carry one file grew from 11 to 14. This design starts from what the import is, and asks which types that gives.

Every claim says whether it was read from the code, measured, or is a guess. "Read" means read at `1484670c` on `joe/import-v2-owners`.

## What an import is

An import does the same chain of steps for every unit of files. Each step answers one question:

| Step | The question | Who answers it | How long it lives |
|---|---|---|---|
| 1. Source | What was I asked to import? | the listing | until the report |
| 2. Read | What are the bytes? | a reader | short: let go after the write, and held in the pipeline's memory budget until then |
| 3. Analysis | What is it: a photo, a video, or a file that is refused? | a worker, as a pure function of the bytes | until the commit |
| 4. Effect | What did I put in the library, and how is it undone? | a worker | until the commit, then kept or undone |
| 5. Decision | What does the library make of it: new, a duplicate, brought back, or failed? | the main thread, as a pure function of 1 to 4 and of what the library has | for the commit |
| 6. Result | What does the user get told? | the main thread | the report |

Two lines in this table are why the steps are separate types, not one:
- The bytes (2) are the only thing that is large and short-lived.
- The analysis (3) must not touch the library, and the effect (4) must be undoable.

**What is imported is a unit, not a file.** A unit is one file, or a RAW file with the JPEG that its camera made with it. Its *members* are those files, the master first. In the library, the unit also gets files that the import makes: the development of a RAW file, and the thumbnails.

So the import has two axes: the **step**, and the **member**. Each step has one record for the unit, and inside it the same fields for each member.

Besides the records of the steps, the import has three types that are *mechanism*: they move the records, or keep a pure function pure.

| Mechanism | What it is |
|---|---|
| The envelope (`ImportItem`) | What the pipeline moves between its threads: the order of the unit, its prepare function, and the records of the steps |
| The decision's input (`ImportCase`) | A value made for `decide()`, so that the decision is pure and its test compiles alone |
| The display entry (`CompletedImportObject`) | A photo on its way from the commit to the observers of the import, on the main thread |

The rule: **no fact is copied into a second type**, except into the decision's input, which is a copy so that the decision stays pure.

## Where the code is today (read)

### The steps have their types

| Step | Type today |
|---|---|
| 1. Source | `ImportRequest` |
| 2. Read | `FileFacts` |
| 3. Analysis | `ImportAnalysis`, with its variants `PhotoAnalysis` and `VideoAnalysis`, and `PhotoThumbnails` inside `PhotoAnalysis` |
| 4. Effect | `ImportWritten` (with `ImportMadeFiles`, the undo record), and `VideoImportParams` |
| 5. Decision | `ImportDecision` |
| 6. Result | `BatchImportResult` |
| Mechanism | `ImportItem`, `ImportCase`, `CompletedImportObject`, and two tuple types, `LoadedFile` (item, facts) and `ImportOutcome` (item, facts, analysis, effect, error) |

### The unit is not a type: "and maybe its JPEG" is spelled six ways

Each step's type carries the master, and then has special fields for the JPEG of a pair:

| Step | Its fields for the JPEG of a pair |
|---|---|
| Source | `ImportRequest.associated`, `associated_job` |
| Envelope | `ImportItem.associated_path`, `associated_contents` |
| Read | `FileFacts.associated`: a second `FileFacts` inside the first. Its bytes are in the first one's budget hold |
| Analysis | `PhotoAnalysis.camera_backing` |
| Effect | `ImportWritten.final_associated_file`, and `camera_development` |
| Commit | `BatchImport` reads `final_associated_file` to attach the JPEG, and to decide whether to remake the thumbnails |

There are 71 lines in the import that name the paired file (`associated`, `camera_backing`, `camera_development`), in 6 files:

| File | Lines |
|---|---|
| `LibraryImportStages.vala` | 30 |
| `ImportPipeline.vala` | 14 |
| `BufferedFileReader.vala` | 9 |
| `PhotoAnalyzer.vala` | 9 |
| `BatchImport.vala` | 6 |
| `FileFacts.vala` | 3 |

About half of them are plumbing, and the rest is what a pair *means*:
- **Plumbing:** carrying the second file through each step: downloading it, reading it, giving it to the writer, and taking its name back.
- **Meaning:** the camera JPEG is the photo's CAMERA development. Its row is made from its bytes. The thumbnails are made from it when the photo shows it. The commit attaches it.

The plumbing is where "and if there is an associated file" is repeated.

### What is copied (read)

1. **`FileFacts.sequence` and `FileFacts.path` copy `ImportItem.sequence` and `ImportItem.path`.** The stages read them: the index uses the sequence, and the analyzers use the path in messages and in the readers that need one. They read the copies because the stages get `(source, facts)`, not the envelope.
2. **`ImportCase.source_identifier` is written and read nowhere.** `decide()` does not use it, and `failure_of()` asks the job again.
3. **The bytes of a download have two homes.** `prepare` puts them on the envelope (`contents`, `associated_contents`, `hold`); the reader moves them into a `FileFacts`. A folder file's bytes are only ever in `FileFacts`.
4. **`LoadedFile` and `ImportOutcome` are tuples** of the records. A new one is made at each hand-off.
5. **`VideoImportParams` copies** the effect's file, the stages' import id, the facts' hash and the analysis's metadata, to give back a row. Only the import uses it: `LibraryImportStages.vala`:433, `VideoReader.prepare_for_import()` and `Video.import_create()`.
6. **`ImportCase` copies 11 fields** from the outcome, the request and the analysis. That is its job (see "Mechanism").

## The proposal

### A. The unit: each step has the same fields for each member

- **Source.** `ImportRequest` has `members`, each a file and its job (the job downloads it, for a camera), in the unit's order: the master, then the camera JPEG. The kind and the format are the master's. `ImportRequest.paired()` makes a request of two members. `associated` and `associated_job` go.
- **Envelope.** `ImportItem` has the members' paths, and one budget hold for the unit's bytes. `prepare` downloads each member. `associated_path`, `associated_contents` and `contents` go.
- **Read.** The read of a unit is one `FileFacts` per member, in the members' order, without the nesting. The reader reads each member that the stages ask for. Today the stages ask for the JPEG only for a RAW master (`wants_associated()`); that becomes `wants_member()`. The JPEG is hashed without MD5, as now.
- **Analysis.** It describes the unit. Its shape does not change: `PhotoAnalysis.camera_backing` is the analysis of member 1, and is named that way.
- **Effect.** `ImportWritten.files` holds the library files of the members, in the members' order, as `LibraryFiles.write_unit()` already returns them. `final_file` and `final_associated_file` go. The unit's other files (the development and the thumbnails) are recorded as now: `raw_development`, `thumbnails`, and the undo record, which already treats every file alike.
- **What stays specific to a pair:** the meaning, and only the meaning. That is the CAMERA development (`RawDevelopment.camera()`), the camera JPEG's row and thumbnails in `PhotoAnalyzer`, and in the commit, attaching the JPEG and the check that remakes the thumbnails. They read member 1, by name.
- **Decision and result.** They name the unit by its master, as now.

The plumbing becomes loops over the members: prepare, read, write (`write_unit()` already loops), and the names taken back.

**The shape.** There are two ways to write a member:
- **A. A list of members**, master first. This is the shape that `write_unit()` already has.
- **B. A master and an optional companion** of the same type at each step.

B is closer to the code today. But it keeps an `if (companion != null)` in each piece of plumbing, where A has a loop. **The owner chose A, a list of members (2026-12-03).**

Making units of more than two members is **not** a goal of this design: for example, a sidecar `.xmp`, or the video of a live photo. A has room for them, but nothing is added for them.

### B. The mechanism: no fact copied

1. **Delete `ImportCase.source_identifier`.** It is written and read nowhere.
2. **The envelope is the record in flight.** `ImportItem<S, A, W>` holds the read, the analysis, the effect and the error. The queues and the reorder buffer move it, `deliver()` gives it to the committer, and the stages get it. `LoadedFile` and `ImportOutcome` go.
   - With the stages given the envelope, `FileFacts.sequence` and `FileFacts.path` go: the stages read the envelope's.
   - The rule that makes this safe: each field is written by one stage, before the envelope is put in the next stage's queue, and only read after that. The dispatcher writes the order and what `prepare` makes; a reader writes the read; a worker writes the analysis, the effect and the error; the main thread only reads. The queues' locks make one stage's writes visible to the next. This is how the tuples are used now; the change only stops making a new one at each hand-off.
   - What it costs: the envelope has three type parameters (`new ImportItem<ImportRequest, ImportAnalysis, ImportWritten>(...)` in `BatchImport`). `testImportPipeline.vala` and `ImportV2Driver.vala` change with it.
   - The pipeline stays generic and pure: it does not know `ImportRequest`, and it compiles in its own test executable.
3. **The bytes have one owner.** With A, the envelope holds the unit's one budget hold, and the read holds the bytes of each member. The bytes of a download go into the read when they are downloaded, not onto the envelope first. The reader hashes them, as it hashes a download now. The cost: a download's read has no hashes between the download and the reader, and nothing reads it in that time (read: the reader is the first to use the facts). To keep that window from becoming a trap, the reader asserts, at its one exit, that every `FileFacts` it hands on has its hashes. Two other ways were weighed:
     - Keeping the bytes on the envelope until the reader moves them: two owners and two release paths (`item.release_contents()` and `facts.release()`), and with the list of members, a list of buffers on the envelope that mirrors the read.
     - Hashing on the dispatcher: one owner, and never a `FileFacts` without hashes. But the dispatcher is the one thread that the camera's speed depends on (a guess, not measured: about 1% of a RAW file's download without MD5, and 5 to 10% with it).
4. **`VideoImportParams` goes.** `VideoReader.prepare_for_import()` takes the written file, the import id, the hash, the `VideoAnalysis` and the thumbnails, and returns the `VideoRow`. `Video.import_create()` takes the row. The effect holds the row. Check first (not done): that nothing outside the import calls the two functions. The grep finds none in `src/`. Remove `typeof(VideoImportParams)` from `TypeRegistration`.
5. **`ImportCase` stays.** `decide()` is pure: `testImportDecision` compiles `ImportDecision.vala` without the stages, and the analysis type is in `LibraryImportStages.vala`, which uses the library. A value made in one function (`case_of()`) is simpler than an interface that copies the same fields by another name.

### What is left out, and why

- **`BatchImportResult`** is the report's public type. `Dialogs`, the camera page, `LibraryMonitor` and the manifest use it. Changing it changes the reports, which is the owner's decision.
- **`CompletedImportObject`** lives only on the main thread, between the commit and the observers of the import. It copies nothing. The owners goal has a stretch item, not done, that makes `BatchImport` only the commit and the reports, by moving out the listing's thread, the building of the pipeline, and the adapter of the library. That item also looks at the three queues and two timers between an outcome and the collections. `CompletedImportObject` is the entry of one of those queues, so whoever changes the queues decides what their entries hold. If it were done here instead, it would become the envelope with the photo and its report line.
- **The thumbnails' types** (`PhotoThumbnails`) belong to the owners goal's other stretch item, thumbnails by one path.

## The end

| Step | Type |
|---|---|
| 1. Source | `ImportRequest`, of members |
| 2. Read | `FileFacts`, one per member |
| 3. Analysis | `ImportAnalysis` (variants `PhotoAnalysis` and `VideoAnalysis`; `PhotoThumbnails` inside the photo's) |
| 4. Effect | `ImportWritten`, with the members' files and `ImportMadeFiles` |
| 5. Decision | `ImportDecision` |
| 6. Result | `BatchImportResult` |
| Mechanism | `ImportItem` (the envelope), `ImportCase` (the decision's input), `CompletedImportObject` (the display entry) |

- **Gone:** `LoadedFile`, `ImportOutcome`, `VideoImportParams`, the six spellings of the paired file, and the copies 1 to 5 above.
- **Copied:** only into `ImportCase`.
- **Lines:** a guess of 150 to 250 fewer in `src/`, most of it from the plumbing of the pair.

The limit of four types in `import-v2-goal.md` is not the measure. Its four (`FileFacts`, the analysis, the item with the request, the result) are four of the steps above. **The measure (the owner's decision, 2026-12-03):** one type for each step, and no fact copied into a second type except the decision's input.

## Order

One commit for each, each building and passing the checks:

1. B1: delete `ImportCase.source_identifier`.
2. B2: the envelope is the record in flight, and `FileFacts.sequence` and `.path` go.
3. A with B3: the unit's members, step by step (source, envelope and read, then effect, then the commit), and the bytes' one owner with them. This is the large change. It can be a short series, one step per commit.
4. B4: `VideoImportParams` goes.

## Checks, for each commit

- The build and the tests: 24 of 24, with `testImportPipeline`, `ImportV2Driver`, `testImportDecision` and `testBufferedFileReader` changed as needed.
- The matrix against `own-base` at `THUMBNAIL_TOLERANCE=8`: SAME, except the changes the owner decided in the owners round (the `ambiguous` names; item 6's names and folders). Against the end of that round (`own-i6`): SAME in every case, because no commit here changes what the import gives.
- The invariants, `crash-check.sh` for folders and lazy jobs, and `cam2-import.sh` with the order alternated. A changes the download of a pair, so the camera check is the gate for it.
- P8, 10 runs interleaved. B2 changes what the main thread is given (one object less for each file). By the owner's stance (2026-12-03), a main-thread difference within the noise, with the same files/s, is acceptable.
- A class that a thread is the first to use must be registered on the main thread (`TypeRegistration`). The pipeline's generic types are registered on the main thread today: `BatchImport` makes the envelopes there, and `start()` passes the tuple types as type arguments of the queues (read: Vala calls their `get_type()` there). A -Dbenchmark build stops at the first import if a type is missed, so run one before the matrix.

## Decisions

All decided by the owner, 2026-12-03:

- The members of a unit are a list, master first (A).
- The measure is one type for each step, with no fact copied into a second type except the decision's input.
- B3: the bytes have one owner, `FileFacts`. `prepare` makes a download's `FileFacts` without hashes, and the reader fills in the hashes.

## Not in this design

- The reports and `BatchImportResult`.
- Units of more than two members.
- `CompletedImportObject`, and the queues of `BatchImport`.
- The thumbnails' types.
