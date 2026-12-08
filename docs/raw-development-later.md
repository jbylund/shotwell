# RAW files: develop later, and never edit or export from a preview

Status: an idea written down on 2026-12-08, not started. Each claim says whether it is measured, read (from the
code) or a guess.

## Why

**The import spends most of a RAW set's CPU on a few files.** In `raw600` as it was before 2026-12-08 (600 RAW files, 545 imported), 55 files
are developed during the import: `libraw_unpack` 12.1 s, `libraw_process` 10.0 s and `glycin_encode_jpeg` 16.1 s of
CPU, about 40 of the run's 58 CPU seconds (measured, the fork composite on the Mac's bench container, 18 CPUs). The
other 490 files cost about 18 CPU seconds. Those 55 are one camera's DNG files whose largest embedded preview is a
672×504 TIFF (measured, `exiv2 -pp`). A RAW file with no camera JPEG beside it is developed when its largest preview
is under 1,024 px (`RawDevelopment.MIN_EMBEDDED_SIZE`, `RawDevelopment.choose()`, read). Without that work the import
of `raw600` would take about 2 s instead of 4.4 s (arithmetic from the CPU seconds; the disk would then be the limit).

**The photo can be a preview instead of the RAW file.** With the default developer, a RAW file whose preview is
1,024 px or more gets the preview as its development (EMBEDDED), and the photo page shows it (read). The ARW files of
the corpus have a 1616×1080 preview of a 6024×4024 image (measured), so those photos are shown at 1.7 megapixels. Whether editing and export also start from the development is likely but not yet traced in the code (a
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

**The corpus's previews, against the full development.** The largest embedded preview (`exiv2 -pp`) and libraw's
output size (`raw-identify -v`) of each RAW file in `raw600` as it was made again on 2026-12-08 (measured; `rawjpeg600`
has the same RAW files):

| Camera | Files | Largest preview | Full development | Preview's long edge |
|---|---:|---|---|---:|
| Canon EOS 200D (CR2) | 55 | 6000×4000 | 6024×4020 | 1.00 |
| Canon EOS 100D (CR2) | 55 | 5184×3456 | 5208×3476 | 1.00 |
| Nikon D600 (NEF) | 54 | 6016×4016 | 6034×4028 | 1.00 |
| Apple iPhone 12 Pro (DNG) | 55 | 4032×3024 | 3024×4032 | 1.00 |
| Fujifilm X-T3 (RAF) | 55 | 4416×2944 | 6246×4170 | 0.71 |
| Olympus E-M1 Mark III (ORF) | 54 | 3200×2400 | 5240×3912 | 0.61 |
| Panasonic DC-G9 (RW2) | 54 | 1920×1440 | 5220×3912 | 0.37 |
| Google Pixel 7 Pro (DNG) | 54 | 1280×964 | 3882×2924 | 0.33 |
| Sony ILCE-7M3 (ARW) | 54 | 1616×1080 | 6024×4024 | 0.27 |
| Google Pixel 4a (DNG) | 55 | 672×504 | 4032×3024 | 0.17 |
| Canon EOS R6, M50 (C-RAW), R50, R7, 90D, R5, PowerShot G7 X III (CR3) | 48 | 1620×1080 | 5496×3670 to 8191×5463 | 0.20 to 0.30 |
| Canon EOS R8 (CR3) | 7 | 1620×1080, type `application/octet-stream` | 5999×3999 | 0.27 |

So 219 of the 600 files have a preview at full size, less a border of up to 24 px that libraw keeps and the camera
crops. 319 have a preview of 1,024 px or more but smaller than the image, and those are the photo today. 62 are
developed at the import: the 55 Pixel 4a files, and (probably, from the count of libraw developments) the 7 EOS R8
files, whose preview exiv2 cannot give a type.

**exiv2 does not see the full-size preview of a CR3 file.** libraw finds a full-size JPEG in every CR3 file above
but the EOS R8's (for example 5472×3648 in the EOS R6, 8192×5464 in the EOS R5), and exiv2 lists only 160×120 and
1620×1080 (measured, `raw-identify -v` against `exiv2 -pp`). Shotwell takes its previews from gexiv2
(`PhotoMetadata.vala`, read), so it uses the 1620×1080 one.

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

**The rule (the owner, 2026-12-08): a preview at the image's full size is a development; a smaller preview is only a
placeholder.** A full-size preview is the camera's own rendering at full size, the same as a camera JPEG beside the
RAW file (CAMERA), so it is the photo and needs nothing more. A smaller preview is shown until a full development is
made, and a full development is made for every such photo in the end; the steps below say when. In the corpus that is
381 of the 600 photos, against the 62 developed today; for the CR3 files, a preview from libraw would make most of
them full size.

1. **The import develops nothing.** It makes the thumbnails from the best embedded preview (a 672 px preview covers
   the 512 px thumbnail). A camera JPEG beside the RAW file (CAMERA) or a full-size preview is the development, as
   now. Any other photo is recorded as not developed yet.
2. **The photo page shows the preview at once** (blurred while it is smaller than the screen, so that it reads as
   loading), develops the RAW file at full resolution, about 0.25 to 0.5 s, and replaces it. It also develops the
   photos before and after it, so that moving through photos finds them done.
3. **Editing and export always start from a full-size development**: the camera JPEG, a full-size preview or a full
   development, never from a smaller preview. If the full development is not made yet, they wait for it.
4. **A background developer** develops the photos that are not developed yet, at a low priority, while the machine is
   idle, so that most photos are done before they are opened.

So a photo with a smaller preview gets its full development at the first of: it is opened (or is next to the one
opened), it is edited or exported, or the background developer reaches it. The development made to show a photo is
the one kept, so no photo is developed twice. The development is kept as it is now: a file in the library and its
backing row, made once.

The cost, for the corpus's 381 photos (a guess from the latency table and the encode at import): about 1 CPU second
each to develop and encode, so about 6 minutes of one core, or about 20 s of all 18; and a JPEG file at full size for
each instead of the preview's (a guess: about 1 to 2 GB more in the library than the 0.8 GB of development files
today).

## Also: the second metadata read

`RawDevelopment.is_embedded_available()` and the EMBEDDED and SHOTWELL developments each call
`master_reader.read_metadata()`, which reads the file's metadata from the disk, though the import parsed it from the
bytes in memory (read). With step 1, the import would make no development and use the metadata it already has.

## Open questions

- How close to the image's size a preview must be to count as full size. The corpus has a clear gap (1.00 against 0.71
  and lower) and a margin of 24 px at most, so a long edge of at least 95% of libraw's output size separates it; other
  cameras may not.
- Whether the import can know libraw's output size without a cost: it needs libraw to open the file (no unpack), and
  whether the import already does that for every RAW file is not traced.
- Whether a full-size preview is good enough to edit from: it has 8 bits and the camera's rendering, so it has less
  room in the highlights and shadows than the RAW file. That is already true of a camera JPEG beside the RAW file
  (CAMERA), and a user can choose the Shotwell developer for a photo.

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
