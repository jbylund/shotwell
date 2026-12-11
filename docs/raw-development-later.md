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
the corpus have a 1616×1080 preview of a 6024×4024 image (measured), so those photos are shown at 1.7 megapixels.
Whether editing and export also start from the development is likely but not yet traced in the code (a guess).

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
crops. 319 have a preview of 1,024 px or more but smaller than the image, and those are the photo today. 55, the
Pixel 4a files, are developed at the import. The 7 EOS R8 files are not: their previews are HEVC, not JPEG (below).

The same split by area, the preview's pixels over the full development's, which the owner prefers to the long edge
because it also rejects a preview cropped to another shape (measured, one file of each camera): 0.99 to 1.00 for the
full-size previews, then 0.50 (RAF), 0.38 (ORF), 0.14 (RW2), 0.11 (Pixel 7 Pro), 0.09 and lower (the CR3 files and
the ARW), 0.03 (Pixel 4a). Nothing falls between 0.50 and 0.99.

**exiv2 does not see the full-size preview of a CR3 file.** libraw finds a full-size JPEG in every CR3 file above
but the EOS R8's (for example 5472×3648 in the EOS R6, 8192×5464 in the EOS R5), and exiv2 lists only 160×120 and
1620×1080 (measured, `raw-identify -v` against `exiv2 -pp`). Shotwell takes its previews from gexiv2
(`PhotoMetadata.vala`, read), so it uses the 1620×1080 one. The full-size JPEG is the file's first image track, not
a preview box, and exiv2 lists only the boxes it knows as previews (`THMB` and `PRVW`, measured from the boxes of the
files). A missing feature of exiv2 rather than a bug; whether exiv2 has an issue for it is not checked.

**The EOS R8 file has no JPEG preview at all.** Its `THMB` and `PRVW` previews and its full-size track are HEVC
(H.265): the preview holds an `hvcC` box and the track starts with HEVC data, where the EOS R6 has JPEG markers in
both (measured). A guess: the file was shot in Canon's HDR PQ mode, which writes HEIF previews. exiv2 finds the
1620×1080 preview and gives its type as `application/octet-stream`; libraw 0.21 reports no thumbnail (0×0). Neither
gives a picture that Shotwell can decode, so this file needs a full development whatever reads its previews.

**Two tools answer "what is the embedded preview" today** (read). The import's thumbnails come from libraw
(`PhotoAnalyzer.make_raw_thumbnails()`, `unpack_thumb()`), which takes the largest preview, so a CR3 file's
thumbnails are made from its full-size JPEG. The EMBEDDED development comes from exiv2's list (gexiv2,
`PhotoMetadata.vala`), so the same photo is shown from the 1620×1080 one. For each of the 18 samples (measured):

| Samples | libraw's thumbnail | exiv2's largest preview |
|---|---|---|
| The 10 that are not CR3 | the same size as exiv2's | the same size as libraw's |
| The 7 CR3 with JPEG previews | full size (5472×3648 to 8192×5464) | 1620×1080 |
| EOS R8 (HEVC previews) | none (0×0) | 1620×1080, `application/octet-stream`, not decodable |

libraw's answer is never worse than exiv2's, and exiv2 gives no picture that libraw does not.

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
milliseconds). The encode of the development as a JPEG file is not needed to show it; it is needed to keep it.

## The paths a RAW file takes at the import today

Which work a RAW file costs depends on its camera's embedded preview, not on its being a RAW file. The paths in
`raw600` (the counts measured on 2026-12-08, the CPU per file from the composite's counters, the paths read):

| Path | Cameras | Files | Work at the import | CPU per file |
|---|---|---:|---|---:|
| The preview is a JPEG and becomes the photo | CR2, NEF, RAF, ORF, RW2, ARW, CR3 but the R8 | 436 | copy, hash, thumbnails from the JPEG at a DCT scale, the preview's bytes kept as the development | about 0.04 s, with the next row |
| The preview is a TIFF; Shotwell tries it and then does not use it | iPhone 12 Pro, Pixel 7 Pro (DNG) | 109 | as above; how the thumbnails are made is not traced (not by `raw_scaled_read`, which counted only the R8's 7); no development | (with the row above) |
| No preview that can be decoded | EOS R8 (CR3, HEVC) | 7 | a development at half size, only for the thumbnails (`RawReader.scaled_read()`); no development | about 0.29 s |
| A preview under 1,024 px | Pixel 4a (DNG) | 55 | a full development and its JPEG encode, kept as the photo's development | about 0.79 s (0.5 s with libjpeg, below) |

On top of the CPU, every file costs its bytes: the copy and the hash grow with its size, here 5 to 40 MB. So the
files per second of a RAW set is a weighted mix of these paths: a card of Canon or Nikon files takes the first path
almost only and is bound by its I/O, while a card of Pixel 4a files costs about 10 to 20 times the CPU per file
(arithmetic from the table). The 118 files/s of `raw600` describe its mix of 18 cameras, not one RAW rate. Reports of
RAW imports should give each path's rate, or each set's mix with its rate.

**116 photos of `raw600` are already developed later, by accident.** The 7 EOS R8 photos get the Shotwell developer
with no development (`develop_shotwell_id` -1, measured on an import of the 7 copies), so they are developed when they
are opened. The 109 iPhone and Pixel 7 Pro DNG files end the same way (inferred: the same 109 leave an
`_embedded.jpg` file). Each of these photos also leaves an empty `IMG_..._embedded.jpg` file in the library that no
row refers to (measured for the R8: 0 bytes): Shotwell writes the EMBEDDED development's file before it knows that the
preview cannot be used, and does not remove it. That was so before this round.

**The Pixel 4a and the R8 reach "no usable preview" by two paths.** The Pixel 4a's developer is chosen before
anything is decoded (exiv2's largest preview is 672 px, under the cutoff), so its worker develops it once at full
size. The R8's choice is EMBEDDED, because exiv2 reports 1620×1080; its preview cannot be decoded, so it falls back
to the Shotwell developer with nothing developed, while the thumbnail code, finding no preview in libraw, develops it
at half size for the thumbnails only. The R8 is then decoded twice, at half size at the import and in full when it is
opened, and the unpack, the largest part of a development, is done both times. The owner (2026-12-08): both should
follow the same path in the end; which one is open (below).

## The proposal

**The rule (the owner, 2026-12-08): a preview at the image's full size is a development; a smaller preview is only a
placeholder.** A full-size preview is the camera's own rendering at full size, the same as a camera JPEG beside the
RAW file (CAMERA), so it is the photo and needs nothing more. A smaller preview is shown until a full development is
made, and a full development is made for every such photo in the end; the steps below say when. In the corpus that is
381 of the 600 photos, against the 62 developed today; for the CR3 files, a preview from libraw would make most of
them full size.

**One flow for the embedded image.** One function answers "what is this RAW file's embedded image", once, at the
import, from the bytes in memory: libraw's thumbnail (`open_buffer()`, `unpack_thumb()`; a JPEG as it is, a bitmap
decoded), with the full image size from the same open. The thumbnails, the developer's choice (an area of at least
about 0.9 of the full image: the preview is the development; less: a placeholder until a full development; none: a
development) and the photo page's placeholder all use that answer. exiv2's preview list is left out until a file
shows a case where it adds a picture libraw does not give; in the corpus there is none. With it, a CR3 file's
thumbnails and its photo come from the same preview, and no development's file is written before it is known that its
preview can be decoded, so the empty `_embedded.jpg` files go.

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

## The developer menu

What the user is offered (read, `data/ui/preferences_dialog.ui`, `data/ui/photo.ui`, `src/photos/RawSupport.vala`):
in the preferences, "RAW Developer", "Default:" Camera or Shotwell (Camera by default); for each photo, the
"Developer" menu, Shotwell or Camera, which warns that switching undoes the photo's edits; and in the properties,
"Developer: Camera" or "Shotwell", with "RAW+JPEG" for a pair. Inside there are three developers, and "Camera" is any
of: the camera JPEG beside the RAW file (CAMERA), the largest preview if it is 1,024 px or more (EMBEDDED), or else
the Shotwell developer. So "Camera" is a full-size camera JPEG for a CR2 file and a 1.7 megapixel preview for an ARW
file, and the user cannot tell them apart. A `FIXME` in `LibraryPhotoPage.vala` asks for the menu to offer only what
is possible.

With the rule, the developers are clear: "Camera" is the camera's own rendering at full size (the camera JPEG, or a
preview of at least about 0.9 of the area), "Shotwell" is libraw's development, and a smaller preview is never a
developer, only what is shown until the development is made; "Camera" is not offered for a photo that has neither.
The owner (2026-12-08): the developer menu is how the user chooses, so a full-size preview as "Camera" is not forced
on anyone.

## Making a development cheaper

**The JPEG encode: glycin cost 3.5 to 7 times libjpeg.** Shotwell wrote every JPEG file (developments, saved edits,
exports) through glycin, which runs the encoder in a sandboxed process of its own and sends it the pixels. On branch
`joe/jpeg-encode-libjpeg` (2ff43091, not in the composite) `JfifWriter` encodes with `JpegScaled.encode()`, the
libjpeg encoder of the thumbnails, at the same settings (baseline, quality 90, every colour component at full
resolution). Measured on 2026-12-08, the two builds alternated, the host quiet:

| | glycin | libjpeg | |
|---|---:|---:|---|
| Encode of a 12 MP development, one worker | 0.126 s | 0.036 s | 3.5 times |
| Encode of a 12 MP development in `raw600`, all workers | 0.355 s | 0.051 s | 7 times |
| Import of 9 Pixel 4a files, one worker (3 runs each) | 3.87 s | 2.81 s | −27%, t = 5.5 |
| Import of `raw600` (6 runs each) | 5.59 s, 107 files/s | 5.08 s, 118 files/s | −9%, t = 2.8 |
| CPU of `raw600`, the container | 70.2 s | 62.1 s | −8 s |

The JPEG files are the same size within 176 of 3.5 MB, and their pixels differ by 1 of 255 at most (0.013 on
average): the encoder is not where glycin's time goes, the process around it is. Shotwell's own CPU hardly moves (63.3
to 61.6 s); the 8 s were in glycin's processes. Only the files developed at the import gain at the import (the 55
Pixel 4a files); a development made when a photo is opened, a saved edit and an export gain the same. Not yet done on
the branch: the matrix, and an export and a saved edit by hand (`write_async()` now encodes on a thread of its own).

**The development itself: no faster setting.** `dcraw_emu` on a Pixel 4a file, one process, warm (measured):

| Settings | CPU | Wall |
|---|---:|---:|
| Shotwell's (`-q 2`, PPG demosaic) | 0.47 s | 0.26 s |
| `-q 0` (bilinear) | 0.41 s | 0.33 s |
| `-q 3` (AHD) | 0.70 s | 0.32 s |
| `-q 2 -h` (half size) | 0.27 to 0.34 s | 0.21 s |

PPG is already about the cheapest demosaic; bilinear saves 13% of the CPU and takes longer. Half size has a quarter of
the pixels, so it is only for thumbnails or a placeholder.

**Other libraries** (their READMEs and source trees, read by a subagent on 2026-12-08, not run):

- rawspeed (darktable, C++, LGPL-2.1) only decodes: its README says it does not demosaic, correct colour or white
  balance, or "supply a viewable image". Shotwell would need its own demosaic and colour.
- rawler (dnglab, Rust, LGPL-2.1) has the whole path: demosaic (PPG by default, also AHD, RCD, bilinear, X-Trans),
  white balance, colour, gamma and JPEG output (`imgop/develop.rs`). It is Rust only, with no C interface found, and
  its README says the API is not stable.
- librtprocess (from RawTherapee, GPL-3) is demosaic only.
- vkdt (BSD-2) is a whole GPU program on Vulkan, not a library to embed.

Their speed against libraw is not measured.

## Also: the second metadata read

`RawDevelopment.is_embedded_available()` and the EMBEDDED and SHOTWELL developments each call
`master_reader.read_metadata()`, which reads the file's metadata from the disk, though the import parsed it from the
bytes in memory (read). With step 1, the import would make no development and use the metadata it already has.

## Open questions

- How close to the image's size a preview must be to count as full size. By area (the owner's preference), the corpus
  has nothing between 0.50 and 0.99, so a cutoff of about 0.9 separates it; other cameras may not.
- A RAW file with no usable preview (the Pixel 4a, the R8): develop it once at the import and make the thumbnails from
  that development (no work done twice, a slower import), or develop it at half size for the thumbnails and in full
  later (a faster import, two decodes). The half size saved about 40% of the CPU (0.27 to 0.34 against 0.47 CPU
  seconds, measured on a Pixel 4a file). The owner has not decided.
- libraw's version where Shotwell runs: the bench image has 0.21.5, which reads every CR3 of the corpus; a camera newer
  than the installed libraw would get no preview and no development.
- Whether a full-size preview is good enough to edit from: it has 8 bits and the camera's rendering, so it has less
  room in the highlights and shadows than the RAW file. That is already true of a camera JPEG beside the RAW file
  (CAMERA), and a user can choose the Shotwell developer for a photo.

- The import already opens every RAW file with libraw (`make_raw_thumbnails()`; 1,262 opens for 600 files took
  0.18 s in all, measured), so the full image size the area rule needs is known at no extra cost.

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
