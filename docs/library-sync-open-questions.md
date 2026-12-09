# Library sync: three questions for the owner

Left open at the end of the work in `library-sync-report.md` (branch `joe/library-sync`, pushed at `b4895181`). Nothing here blocks the branch; each is a choice about scope or behavior. The goal text (`library-sync-goal.md`) was cleared before they were answered.

**Status (2026-12-02):** 1 is being decided from a measurement (below); **2 is decided: keep `MoveIndex` and `FileStampIndex` in addition to `ImportIndex`**; **3 is decided: keep the new behavior on this branch (thumbnails follow the new file's dimensions), and the old path is to be fixed as a patch for mainline, tracked in fork issue #63.**

## 1. Should a reimport read every file once, for every format?

**Where it is.** A reimported JPEG that is shown as it is (no editable) is read once: the worker makes the facts and the thumbnails from the same bytes (20 photos of 47.2 MB: 142.5 MB read before the branch, 47.9 MB now). A RAW file, a picture of another format and a photo with an editable are regenerated as before, on the main thread, and read a second time (measured for JPEG only; the 2.0 times figure for the rest is by reading the code).

**Why not just extend it.** What the thumbnails of a photo show depends on its developer (a RAW file is shown as its camera JPEG, its embedded preview or Shotwell's own development), on its editable (the thumbnails are of the editable, not the master) and on its transformations. For a JPEG with no editable the answer is "the bytes of the file", which is what the worker has. For the others the worker would have to know that state and make the thumbnails of another file or another development, which is a change of when and from what they are made.

**Options.**
- *A. Stop at JPEG (the state now).* Smallest change; the common case of a monitored library is JPEGs. RAW and the rest keep today's behavior.
- *B. Add RAW (master shown through the embedded or camera JPEG).* The import already makes these thumbnails in the worker (`make_raw_thumbnails`, `add_camera_jpeg`), so most of the code exists; the cases are the three developers and the pairs.
- *C. All formats.* The other formats go through `ThumbnailCache.generate_for_photo()` and a decoded picture; more work, and the gain is small (they are rare in a library).

**Measured (2026-12-02), 20 RAW masters reimported** (scenario `grow_raw_many`, 3 runs each; `rchar` is the bytes the application read, CPU is until idle; control without a change: main thread 0.2 s):

| library | build | read | main thread | process |
|---|---|---|---|---|
| raw600 (RAW only) | before the branch | 569.4 MB | 1.08, 1.23, 1.09 s | 1.38, 1.57, 1.53 s |
| raw600 | now | 564.1 MB | 1.24, 1.27, 1.09 s | 1.58, 1.61, 1.52 s |
| s1-n99-pairs (RAW+JPEG) | before | 557.1 MB | 1.28, 1.25, 1.16 s | 1.58, 1.55, 1.46 s |
| s1-n99-pairs | now | 546.3 MB | 1.24, 1.24, 1.17 s | 1.63, 1.59, 1.52 s |

The 20 RAW files of the pairs library are 498.5 MB, so a RAW reimport reads about **1.1 times** the file, **before and after**: it never had the second whole-file read that a JPEG had (the thumbnails of a RAW file come from its embedded preview, a few MB; the extra is about 3 MB a file). The build before and now are the same within the noise. What a RAW reimport costs is the main thread: about **1 s for 20, 45 to 50 ms each** (the control is 0.2 s), which is the regeneration of the thumbnails; the same for a pair (the JPEG next to a RAW file is a development, and the thumbnails of the photo are of the one that is shown).

So option B (RAW in the worker) would not reduce the bytes read; it would take about 1 s of main-thread work per 20 reimports off the main thread, as it did for JPEG (1.13 s to 0.24 s). Whether that matters depends on how often a RAW library on a monitored folder has its files changed (a metadata editor writing XMP or sidecars changes the sidecar, not the RAW file).

**Recommendation (revised by the measurement).** A: the claim "RAW is read twice" was wrong (it is 1.1 times); what is left is main-thread time, which only matters if RAW files change in bulk. B is a worthwhile change only for that case.

## 2. Is keeping `MoveIndex` and `FileStampIndex` next to `ImportIndex` acceptable?

**Where it is.** They stay. `ImportIndex` answers "is this content already in the library" by hash, from worker threads. `MoveIndex`/`FileStampIndex` (209 lines, `MediaMonitor.vala`) answer "which known photos have a file of this size and modification time", on the main thread, to pick candidates for a moved file before anything is hashed. What the monitor and the import now share is the definition of a file's facts (`PhotoAnalyzer.identify()`) and the reader; the two indexes are not the same data.

**What merging would take.** A stamp mode in `ImportIndex` (size, modification time, candidates, the snapshot rule of `FileStampIndex`), and the monitor's start-up scan reading it. By my count that adds code to `ImportIndex` and deletes about the same from `MediaMonitor.vala`. The scan costs 0.47 s CPU at 2,000 photos, 0.89 s at 10,000 and 6.97 s at 100,000 (3,000 files that the library does not have), the same before and after, so there is no speed to win either.

**Options.**
- *A. Accept as it is.* Update the goal text to say item 4 is met by the shared definition of a file's facts.
- *B. Merge.* Only if you want one class for "what the library knows about a file" for its own sake (one place to look, one set of tests); say so, and the harness (`monitor-scenarios.sh`, scenarios `move`, `rename`, `move_and_grow`, `swap`, `duplicate`, `new`) is the check.

**Recommendation.** A.

## 3. After a reimport, should the thumbnails follow the new file's dimensions?

**Where it is.** They do, since commit `6cd67ae2` (the thumbnails of a reimported JPEG are made with the file). The build before kept the sizes of the old file when the dimensions changed. Seen in the `swap` scenario: two photos of 6000x4000 and 6016x4016 exchange their files; before, the 512 px thumbnails had the old sizes (341 and 342 high, as before the swap, one pixel off for the new content); now they have the new ones. The pictures are the same to 2.8 of 255. It shows in `swap` and `everything` of the JPEG library (the harness reports it as `DIFFERENT`), and nowhere else of the 14 scenarios.

**Why it happens (a guess, not traced).** The regeneration scales by the row's dimensions before the reimport updates them.

**Options.**
- *A. Keep (now).* The sizes are right for the file; the harness's `swap` stays a known difference, to be listed in `library-sync-report.md`.
- *B. Restore the old sizes.* Make the worker's thumbnails use the old row's dimensions for the sizes. That reproduces a bug on purpose, and costs a few lines.
- *C. Fix the regeneration too.* Make `generate_thumbnails()` use the new dimensions, so that both ways agree and the scenario is `SAME` against a baseline that has the fix. Changes behavior of every regeneration, not only a reimport.

**Recommendation.** A, and C separately if you want the old path fixed.

---

**How to reply.** "1A, 2A, 3A" is enough. A different choice for 1 (B or C) is a new piece of work with the harness above as its check; 2B and 3B/3C are smaller.
