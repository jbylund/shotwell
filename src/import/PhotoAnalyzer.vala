/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Everything the import of a photo knows about it before anything is written (docs/import-pipeline-design.md,
// P4): the row of the library, the keywords the photo is imported with, and its thumbnails. It is made from
// the bytes of the file by PhotoAnalyzer, and is what the commit stage turns into a LibraryPhoto. It replaces
// what PhotoImportParams, DetectedPhotoInformation and the Thumbnails of the old stages carried.
public class PhotoAnalysis {
    // SUCCESS unless the file is not a photo that can be imported (what the old import reported for it)
    public ImportResult result = ImportResult.SUCCESS;
    // The row as far as the bytes tell: everything but the path of the file in the library, the import and the
    // event, which the writer and the committer know
    public PhotoRow row = new PhotoRow();
    public Gee.Collection<string>? keywords = null;
    public Gee.Set<string>? hierarchical_keywords = null;
    // The metadata the row was made from; the writer picks the folder of the copy by its creation time
    public PhotoMetadata? metadata = null;
    // The thumbnails of the photo, LARGE then BIG then MEDIUM (ThumbnailCache.Size); null when the photo is
    // not one that PhotoAnalyzer reads itself (see `reads_bytes`)
    public EncodedThumbnail[]? thumbnails = null;
    // or, for a photo whose thumbnails are kept in its own format (PNG, TIFF, BMP: formats that can be written),
    // the pixbufs, which the thumbnail writer writes in that format as it always did
    public Thumbnails? pixbuf_thumbnails = null;
    // The development of a RAW file that the writer made (null for any other photo, and when the developer is
    // the camera's)
    public PreparedRawDevelopment? raw_development = null;
    // For a RAW file that was imported with the JPEG its camera made: the JPEG (its bytes, its metadata, and the row
    // that is its development, which the writer completes once the JPEG is in the library). The thumbnails are
    // of that JPEG, as the photo shows it
    public Bytes? camera_contents = null;
    public PhotoMetadata? camera_metadata = null;
    public BackingPhotoRow? camera_backing = null;
    // False for a photo whose format, or whose thumbnails, PhotoAnalyzer does not make from the bytes: the
    // writer then makes the row and the thumbnails from the file it has written, as the old import did
    public bool reads_bytes = false;

    // The picture that the `imported` signal reports for the photo: the largest thumbnail
    public Gdk.Pixbuf? get_preview() {
        if (pixbuf_thumbnails != null)
            return pixbuf_thumbnails.get(ThumbnailCache.Size.LARGEST);
        
        if (thumbnails == null || thumbnails[0].pixels == null)
            return null;

        return new Gdk.Pixbuf.from_bytes(thumbnails[0].pixels, Gdk.Colorspace.RGB, false, 8,
            thumbnails[0].width, thumbnails[0].height, thumbnails[0].rowstride);
    }
}

// The analysis of a photo of the application, from its bytes. It is the application's part of the analysis: the
// rows, the metadata, the orientation and the sizes of the thumbnails are the library's business, and the
// pixels are made by JpegAnalyzer, which knows nothing of them.
//
// Only a JPEG is read from the bytes at this stage; every other format has `reads_bytes` false.
public class PhotoAnalyzer {
    // The sizes of the thumbnails of a picture of these dimensions (as it is shown, that is turned by its
    // orientation), LARGE, BIG and MEDIUM. They are the sizes of the thumbnails that were scaled from an image
    // of twice the size of BIG, which is what ThumbnailCache.generate_for_photo() makes, to the pixel.
    public static void thumbnail_sizes(int width, int height, out int[] widths, out int[] heights) {
        Dimensions shown = (ThumbnailCache.Size.BIG * 2).get_scaling().get_scaled_dimensions(Dimensions(width, height));

        widths = new int[ThumbnailCache.ALL_SIZES.length];
        heights = new int[ThumbnailCache.ALL_SIZES.length];
        for (int ctr = 0; ctr < ThumbnailCache.ALL_SIZES.length; ctr++) {
            Dimensions dim = ThumbnailCache.ALL_SIZES[ctr].get_scaling().get_scaled_dimensions(shown);
            widths[ctr] = dim.width;
            heights[ctr] = dim.height;
        }
    }

    // Fills the row, the keywords and the metadata of the analysis of a photo of any format from what the bytes
    // tell. `dim` is the size of the image in the file: the dimensions of the metadata are not to be trusted,
    // they can lie or not be present.
    public static void describe(PhotoAnalysis analysis, FileFacts facts, ImportID import_id,
        PhotoMetadata? metadata, Dimensions dim, PhotoFileFormat format) {
        Orientation orientation = Orientation.TOP_LEFT;
        DateTime? exposure_time = null;
        string title = "";
        GpsCoords gps_coords = GpsCoords();
        string comment = "";
        Rating rating = Rating.UNRATED;
        string? thumbnail_xxh3 = null;

        if (metadata != null) {
            MetadataDateTime? date_time = metadata.get_exposure_date_time();
            if (date_time != null)
                exposure_time = date_time.get_timestamp();

            orientation = metadata.get_orientation();
            title = metadata.get_title();
            gps_coords = metadata.get_gps_coords();
            comment = metadata.get_comment();
            analysis.keywords = metadata.get_keywords();
            if (metadata.has_hierarchical_keywords())
                analysis.hierarchical_keywords = metadata.get_hierarchical_keywords();
            rating = metadata.get_rating();
            thumbnail_xxh3 = metadata.thumbnail_hashes(false).xxh3;
        }

        DateTime timestamp = coarsify_date_time(new DateTime.from_unix_local(facts.mtime));
        PhotoRow row = analysis.row;
        row.photo_id = PhotoID();
        row.master.dim = dim;
        row.master.filesize = facts.size;
        row.master.timestamp = timestamp;
        row.exposure_time = exposure_time;
        row.orientation = orientation;
        row.master.original_orientation = orientation;
        row.import_id = import_id;
        row.event_id = EventID();
        row.transformations = null;
        row.md5 = null;
        row.thumbnail_md5 = null;
        row.exif_md5 = null;
        row.xxh3 = facts.hashes.xxh3;
        row.thumbnail_xxh3 = thumbnail_xxh3;
        row.time_created = 0;
        row.flags = 0;
        row.master.file_format = format;
        row.title = title;
        row.gps_coords = gps_coords;
        row.comment = comment;
        row.rating = rating;

        analysis.metadata = metadata;
    }

    // The sizes of the thumbnails of the image of a photo that has no transformation, by the rule of
    // ThumbnailCache.generate_for_untransformed_photo(): each from the dimensions of the image as it is shown.
    public static void thumbnail_sizes_of_image(int width, int height, out int[] widths, out int[] heights) {
        widths = new int[ThumbnailCache.ALL_SIZES.length];
        heights = new int[ThumbnailCache.ALL_SIZES.length];
        for (int ctr = 0; ctr < ThumbnailCache.ALL_SIZES.length; ctr++) {
            Dimensions dim = ThumbnailCache.ALL_SIZES[ctr].get_scaling().get_scaled_dimensions(Dimensions(width, height));
            widths[ctr] = dim.width;
            heights[ctr] = dim.height;
        }
    }
    
    // Gives the analysis of a RAW file the JPEG that its camera made with it (a RAW+JPEG pair): the thumbnails
    // are made from the JPEG, which is the image the photo shows (its developer is the camera), and its row is
    // made from what the bytes tell. Returns false if the JPEG cannot be used that way; the analysis is then
    // left as it was and the old way imports the pair.
    public static bool add_camera_jpeg(PhotoAnalysis analysis, FileFacts jpeg) {
        unowned uint8[] data = jpeg.contents.get_data();
        int width, height;
        if (!JpegScaled.dimensions(data, out width, out height))
            return false;
        
        PhotoMetadata? metadata = new PhotoMetadata();
        try {
            metadata.read_from_buffer(data);
        } catch (Error err) {
            metadata = null;
        }
        Orientation orientation = (metadata != null) ? metadata.get_orientation() : Orientation.TOP_LEFT;
        
        try {
            JpegAnalysis made = JpegAnalyzer.analyze(jpeg.contents, thumbnail_sizes_of_image, (int) orientation);
            analysis.thumbnails = made.thumbnails;
        } catch (Error err) {
            debug("Not reading the camera JPEG %s from its bytes: %s", jpeg.path, err.message);
            
            return false;
        }
        
        BackingPhotoRow backing = new BackingPhotoRow();
        backing.file_format = PhotoFileFormat.JFIF;
        backing.dim = Dimensions(width, height);
        backing.filesize = jpeg.size;
        backing.original_orientation = orientation;
        analysis.camera_backing = backing;
        analysis.camera_contents = jpeg.contents;
        analysis.camera_metadata = metadata;
        analysis.reads_bytes = true;
        
        return true;
    }
    
    // Never throws: a file that is not a photo is a PhotoAnalysis with the result the old import gave it.
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis analyze(FileFacts facts, ImportID import_id) {
        PhotoAnalysis analysis = new PhotoAnalysis();
        unowned uint8[] data = facts.contents.get_data();

        // the old sniffer for a JPEG: it starts with the marker, and then has a frame header
        if (data.length < 4 || data[0] != 0xFF || data[1] != 0xD8)
            return analysis;

        // a file that libjpeg cannot read a header of (a truncated one, say) is left to the old way, which
        // finds out what is wrong with it from the file and tells it as it always did
        int width, height;
        if (!JpegScaled.dimensions(data, out width, out height))
            return analysis;

        PhotoMetadata? metadata = new PhotoMetadata();
        try {
            metadata.read_from_buffer(data);
        } catch (Error err) {
            // no metadata detected
            metadata = null;
        }

        describe(analysis, facts, import_id, metadata, Dimensions(width, height), PhotoFileFormat.JFIF);

        try {
            JpegAnalysis jpeg = JpegAnalyzer.analyze(facts.contents, thumbnail_sizes,
                (int) analysis.row.orientation);
            analysis.thumbnails = jpeg.thumbnails;
            analysis.reads_bytes = true;
        } catch (Error err) {
            // a picture that this does not make thumbnails of (smaller than its thumbnails, or not RGB):
            // the old way does, from the file
            debug("Not reading %s as a JPEG of the size of its thumbnails: %s", facts.path, err.message);
            
            // a picture smaller than its thumbnails (they are scaled up): decoded whole, once, and made by the
            // code that makes the thumbnails of any picture
            int full_width, full_height, rowstride;
            Bytes? pixels = JpegScaled.decode_mem(data, width, height, out full_width, out full_height,
                out rowstride);
            analysis.reads_bytes = false;
            if (pixels != null && full_width == width && full_height == height) {
                Gdk.Pixbuf pixbuf = new Gdk.Pixbuf.from_bytes(pixels, Gdk.Colorspace.RGB, false, 8, width, height,
                    rowstride);
                analysis.reads_bytes = GlycinAnalyzer.make_thumbnails(analysis, facts.path, PhotoFileFormat.JFIF,
                    pixbuf);
            }
        }

        return analysis;
    }
}
