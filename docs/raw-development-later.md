# RAW files: develop later, and never edit or export from a preview

Status: an idea written down on 2026-12-08, not started. Each claim says whether it is measured, read (from the
code) or a guess.

## Why

**The import spends most of a RAW set's CPU on a few files.** In `raw600` (600 RAW files, 545 imported), 55 files
are developed during the import: `libraw_unpack` 12.1 s, `libraw_process` 10.0 s and `glycin_encode_jpeg` 16.1 s of
CPU, about 40 of the run's 58 CPU seconds (measured, the fork composite on the Mac's bench container, 18 CPUs). The
other 490 files cost about 18 CPU seconds. Those 55 are one camera's DNG files whose largest embedded preview is a
672×504 TIFF (measured, `exiv2 -pp`). A RAW file with no camera JPEG beside it is developed when its largest preview
is under 1,024 px (`RawDevelopment.MIN_EMBEDDED_SIZE`, `RawDevelopment.choose()`, read). Without that work the import
of `raw600` would take about 2 s instead of 4.4 s (arithmetic from the CPU seconds; the disk would then be the limit).

**The photo can be a preview instead of the RAW file.** With the default developer, a RAW file whose preview is
1,024 px or more gets the preview as its development (EMBEDDED), and the photo page shows it (read). The ARW files of
the corpus have a 1616×1080 preview of a much larger sensor image (measured), so those photos are shown at 1.7
megapixels. Whether editing and export also start from the development is likely but not yet traced in the code (a
guess).

How it is made (read, `src/photos/RawSupport.vala`, `RawDeveloper.develop()`): the default developer is CAMERA
(`get_default_raw_developer()`); without a camera JPEG it becomes EMBEDDED, which writes the largest preview into the
library as a JPEG file beside the RAW file (the preview's own bytes when it is a JPEG; flattened and encoded when it is
not, as the TIFF previews of the DNG files), reads the RAW file's metadata again (`master_reader.read_metadata()`) and
writes it into that file. The user interface names both CAMERA and EMBEDDED "Camera". In `raw600` that is 436
`exiv2_write_file` and 448 `exiv2_read_file` calls, and the reason the import writes 15.0 GB for 14.2 GB read
(measured): the extra is the development files.

**Lowering `MIN_EMBEDDED_SIZE` is not the answer.** It would make the 672×504 preview the photo itself, as the
larger previews already are.

## What a full development costs, one file at a time

`dcraw_emu` with Shotwell's settings (camera and auto white balance, no auto brightness, sRGB, quality 2, gamma
1/2.4 and 12.92, 8 bits), from a warm cache, the host idle, without the JPEG encode (measured, 2026-12-08):

| Files | Largest preview | Wall time | CPU time |
|---|---|---:|---:|
| `dng` | 672×504 | 0.26 s | 0.47 s |
| ARW | 1616×1080 | 0.25 s | 0.64 s |
| CR2 | 6000×4000 | 0.43 to 0.53 s | 0.81 to 0.93 s |
| NEF | 6016×4016 | 0.47 to 0.50 s | 0.84 to 0.90 s |

libraw uses about two cores for each file. Scaling the result for the screen adds a little (a guess: tens of
milliseconds). The encode of the development as a JPEG file (about 0.3 s a file at import, measured) is not needed to
show it.

## The proposal

1. **The import develops nothing.** It makes the thumbnails from the best embedded preview (a 672 px preview covers
   the 512 px thumbnail) and records that the photo is not developed yet. A camera JPEG beside the RAW file (CAMERA)
   is used as now: it is the camera's own rendering, at full size, and the user's choice.
2. **The photo page shows the preview at once** (blurred while it is smaller than the screen, so that it reads as
   loading), develops the RAW file at full resolution, about 0.25 to 0.5 s, and replaces it. It also develops the
   photos before and after it, so that moving through photos finds them done.
3. **Editing and export always start from a full development**, never from a preview.
4. **A background developer** develops the photos that are not developed yet, at a low priority, while the machine is
   idle, so that most photos are done before they are opened.

The development is kept as it is now: a file in the library and its backing row, made once.

## Also: the second metadata read

`RawDevelopment.is_embedded_available()` and the EMBEDDED and SHOTWELL developments each call
`master_reader.read_metadata()`, which reads the file's metadata from the disk, though the import parsed it from the
bytes in memory (read). With step 1, the import would make no development and use the metadata it already has.

## Open questions

- How editing, export and the other uses of a photo's pixels reach the development today (trace before designing).
- What the EMBEDDED developer means after this: only the placeholder for display, or a choice a user may still make.
- What the photo page, the slideshow, printing and the publishing plug-ins do with a photo that is not developed
  yet: wait for the development, or use the preview.
- The background developer's limits: how many at once, and that it stops when the user works.
- A library with photos imported before this change, whose development is an embedded preview: develop them again,
  or leave them.

## How it would be measured

- The import of `raw600` and `rawjpeg600` against its floor: max(the copy test's time, the necessary CPU over the
  cores), as in the rest of the import's work.
- The time from opening a photo to its full development on screen, cold and warm, for each kind of RAW file in the
  corpus.
- The checks of the import (the matrix and the RAW cases), with the RAW cases' expected developments changed on
  purpose.
