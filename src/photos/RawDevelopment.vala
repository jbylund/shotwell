/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The development of a RAW file: the developer that its photo shows, chosen by one rule (choose()), and the image
// made for that developer, with its backing row. It touches no Photo and no database, so it runs on any thread: the
// import's worker makes the development of each RAW file with it (make()), and LibraryPhoto adds what it made, or
// makes one with it when the user changes the developer.
public class RawDevelopment {
    // The largest preview embedded in a RAW file is the EMBEDDED development only if its longer side has this many
    // pixels or more: a smaller one is probably meant for a thumbnail, and does not look good on the PhotoPage
    public const int MIN_EMBEDDED_SIZE = 1024;

    // The developer that was asked for (at import, the default developer)
    public RawDeveloper wanted;
    // The developer that choose() gave, which the development is of
    public RawDeveloper developer;
    // Whether the largest embedded preview is large enough for the EMBEDDED developer
    public bool embedded_available = false;
    // The development, or null if no image was written. For CAMERA, the JPEG that the camera made
    public BackingPhotoRow? row = null;
    // What read_backing() gave for row
    public bool readable = false;
    public Error? read_error = null;
    // Set once a photo has the development
    public bool used = false;

    private RawDevelopment(RawDeveloper wanted, RawDeveloper developer) {
        this.wanted = wanted;
        this.developer = developer;
    }

    // The developer that a photo shows when `wanted` is asked for. CAMERA needs the JPEG of the camera
    // (`has_camera`), and is taken in place of EMBEDDED when there is one, as it is likely of a higher quality and
    // resolution. EMBEDDED needs a preview that is large enough (`embedded_available`); without one, Shotwell
    // develops the RAW file. The rules are applied in this order, and choosing again gives the same developer.
    public static RawDeveloper choose(RawDeveloper wanted, bool has_camera, bool embedded_available) {
        RawDeveloper developer = wanted;
        if (developer == RawDeveloper.CAMERA && !has_camera)
            developer = RawDeveloper.EMBEDDED;
        if (developer == RawDeveloper.EMBEDDED && has_camera)
            developer = RawDeveloper.CAMERA;
        if (developer == RawDeveloper.EMBEDDED && !embedded_available)
            developer = RawDeveloper.SHOTWELL;

        return developer;
    }

    // Chooses the developer of the RAW file that `master_reader` reads, and makes its development. `has_camera`
    // is whether the photo has the JPEG of its camera (camera()); for CAMERA nothing is made. `named` is told of the
    // name of the development before the file is made.
    public static RawDevelopment make(PhotoFileReader master_reader, RawDeveloper wanted, bool has_camera,
        ClaimFunc? named = null) {
        bool embedded_available = is_embedded_available(master_reader);
        RawDevelopment development = new RawDevelopment(wanted, choose(wanted, has_camera, embedded_available));
        development.embedded_available = embedded_available;
        development.develop(master_reader, named);

        return development;
    }

    // The development of the RAW file that `master_reader` reads with `developer`, which was chosen already
    public static RawDevelopment make_with(PhotoFileReader master_reader, RawDeveloper developer) {
        RawDevelopment development = new RawDevelopment(developer, developer);
        development.develop(master_reader, null);

        return development;
    }

    // The JPEG that the camera made with a RAW file, in the library as `file`, as its CAMERA development. `row` is
    // what the bytes of the JPEG told (its format, dimensions, size and orientation), with `timestamp`, the time of
    // `file`; without it, the row is read from `file`.
    public static RawDevelopment camera(BackingPhotoRow? row, File file, DateTime? timestamp) {
        RawDevelopment development = new RawDevelopment(RawDeveloper.CAMERA, RawDeveloper.CAMERA);
        if (row != null) {
            row.filepath = file.get_path();
            row.timestamp = timestamp;
            development.row = row;
            development.readable = true;

            return development;
        }

        development.row = new BackingPhotoRow();
        development.row.file_format = PhotoFileFormat.JFIF;
        development.row.filepath = file.get_path();
        development.read();

        return development;
    }

    private void develop(PhotoFileReader master_reader, ClaimFunc? named) {
        row = developer.develop(master_reader, named);
        if (row != null)
            read();
    }

    private void read() {
        try {
            readable = read_backing(row);
        } catch (Error err) {
            read_error = err;
        }
    }

    // Deletes the development if no photo has it (for example, the import was cancelled first, or the photo chose
    // another developer)
    public void delete_if_unused() {
        if (used || row == null || developer == RawDeveloper.CAMERA)
            return;

        try {
            File.new_for_path(row.filepath).delete(null);
        } catch (Error err) {
            warning("Unable to delete unused RAW development %s: %s", row.filepath, err.message);
        }

        row = null;
    }

    // Whether the largest preview embedded in the RAW file that master_reader reads is large enough to be used as
    // the EMBEDDED development
    public static bool is_embedded_available(PhotoFileReader master_reader) {
#if BENCHMARK
        BenchCounters.hit_on_main_thread(BenchCounters.Probe.MAIN_RAW_DEVELOPMENT_READ);
#endif
        try {
            PhotoMetadata meta = master_reader.read_metadata();
            uint num_previews = meta.get_preview_count();
            if (num_previews == 0)
                return false;

            PhotoPreview? prev = meta.get_preview(num_previews - 1);
            if (prev == null)
                return false;

            Dimensions dims = prev.get_pixel_dimensions();
            int preview_major_axis = (dims.width > dims.height) ? dims.width : dims.height;

            return preview_major_axis >= MIN_EMBEDDED_SIZE;
        } catch (Error e) {
            debug("Error accessing embedded preview. Message: %s", e.message);
        }

        return false;
    }

    // Fills in the size, timestamp, dimensions and original orientation of a development from its file. Returns
    // false if the file cannot be read as a photo.
    public static bool read_backing(BackingPhotoRow bpr) throws Error {
#if BENCHMARK
        BenchCounters.hit_on_main_thread(BenchCounters.Probe.MAIN_RAW_DEVELOPMENT_READ);
#endif
        File file = File.new_for_path(bpr.filepath);
        FileInfo info = file.query_info(Util.FILE_ATTRIBUTES, FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        var timestamp = coarsify_date_time(info.get_modification_date_time());

        // Only the dimensions and the metadata are needed. BackingPhotoRow has no MD5, and NO_MD5 lets JfifSniffer
        // read the dimensions from the JPEG header instead of decoding the whole image
        PhotoFileInterrogator interrogator = new PhotoFileInterrogator(file, PhotoFileSniffer.Options.NO_MD5);
        interrogator.interrogate();

        DetectedPhotoInformation? detected = interrogator.get_detected_photo_information();
        if (detected == null || interrogator.get_is_photo_corrupted())
            return false;

        bpr.dim = detected.image_dim;
        bpr.filesize = info.get_size();
        bpr.timestamp = timestamp;
        bpr.original_orientation = (detected.metadata != null) ? detected.metadata.get_orientation()
            : Orientation.TOP_LEFT;

        return true;
    }
}
