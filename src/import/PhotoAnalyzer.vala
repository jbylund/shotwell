/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Everything the import of a photo knows about it before anything is written (docs/import-pipeline-design.md, P4): the
// row, the keywords and the thumbnails. PhotoAnalyzer makes it from the bytes.
public class PhotoAnalysis {
    // SUCCESS unless the file is not a photo that can be imported (then the result that the report gives it)
    public ImportResult result = ImportResult.SUCCESS;
    // The row as far as the bytes tell: all but the path in the library, the import and the event
    public PhotoRow row = new PhotoRow();
    public Gee.Collection<string>? keywords = null;
    public Gee.Set<string>? hierarchical_keywords = null;
    // The metadata the row was made from; the writer picks the folder of the copy by its creation time
    public PhotoMetadata? metadata = null;
    public PhotoThumbnails thumbnails = new PhotoThumbnails();
    // For a RAW+JPEG pair: the row of the JPEG's development, which the writer completes with the file it made of it
    public BackingPhotoRow? camera_backing = null;
    // A pair has no thumbnails here: the writer makes them once it has developed the RAW file (make_pair_thumbnails())
    public bool pair = false;
}

public class PhotoThumbnails {
    // LARGE then BIG then MEDIUM (ThumbnailCache.Size), as JPEG files
    public EncodedThumbnail[]? encoded = null;
    // or, for a format that can be written (PNG, TIFF, BMP), pixbufs, which the thumbnail writer writes in that format
    public Thumbnails? pixbufs = null;
    // the image the thumbnails came from, and its developer, for a pair (generate_for_untransformed_photo()); else null
    public BackingPhotoRow? backing = null;
    public RawDeveloper developer = RawDeveloper.CAMERA;

    // The picture that the `imported` signal reports for the photo: the largest thumbnail
    public Gdk.Pixbuf? get_preview() {
        if (pixbufs != null)
            return pixbufs.get(ThumbnailCache.Size.LARGEST);
        
        if (encoded == null || encoded[0].pixels == null)
            return null;

        return new Gdk.Pixbuf.from_bytes(encoded[0].pixels, Gdk.Colorspace.RGB, false, 8,
            encoded[0].width, encoded[0].height, encoded[0].rowstride);
    }
}

// A picture that is already decoded, as the reader for ThumbnailCache.generate_for_photo(): one decode for any format.
public class DecodedPictureReader : PhotoFileReader {
    private Gdk.Pixbuf pixbuf;
    
    public DecodedPictureReader(string filepath, PhotoFileFormat file_format, Gdk.Pixbuf pixbuf) {
        base (filepath, file_format);
        this.pixbuf = pixbuf;
    }
    
    public override PhotoMetadata read_metadata() throws Error {
        throw new IOError.NOT_SUPPORTED("the metadata is read from the bytes of the file");
    }
    
    public override Gdk.Pixbuf unscaled_read() throws Error {
        return pixbuf;
    }
    
    public override Gdk.Pixbuf scaled_read(Dimensions full, Dimensions scaled) throws Error {
        return pixbuf.scale_simple(scaled.width, scaled.height, Gdk.InterpType.HYPER);
    }
}

// The analysis of a photo of any format from its bytes. A JPEG, and the JPEG that a RAW file embeds, are decoded at the
// DCT scale of the first thumbnail and scaled by ThumbnailMaker; every other picture is decoded once, by the sniffer,
// and made into thumbnails by ThumbnailCache.generate_for_photo().
public class PhotoAnalyzer {
    // The sizes of the thumbnails of a picture as shown (turned): the rule of generate_for_photo()
    public static void thumbnail_sizes(int width, int height, out int[] widths, out int[] heights) {
        split(ThumbnailCache.photo_thumbnail_sizes(Dimensions(width, height)), out widths, out heights);
    }
    
    // The sizes of the thumbnails of a photo with no transformation: the rule of generate_for_untransformed_photo()
    public static void thumbnail_sizes_of_image(int width, int height, out int[] widths, out int[] heights) {
        split(ThumbnailCache.untransformed_thumbnail_sizes(Dimensions(width, height)), out widths, out heights);
    }
    
    private static void split(Dimensions[] sizes, out int[] widths, out int[] heights) {
        widths = new int[sizes.length];
        heights = new int[sizes.length];
        for (int ctr = 0; ctr < sizes.length; ctr++) {
            widths[ctr] = sizes[ctr].width;
            heights[ctr] = sizes[ctr].height;
        }
    }

    // Fills the row, the keywords and the metadata from the bytes. `dim` is the size of the image: the metadata's can
    // lie.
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

    // Gives the analysis of a RAW file the JPEG that its camera made with it: the row of its development. A JPEG whose
    // size the bytes do not tell has no row here: the writer reads it from the copy (RawDevelopment.camera()).
    private static void add_camera_jpeg(PhotoAnalysis analysis, FileFacts jpeg) {
        int width = 0, height = 0;
        if (!JpegScaled.dimensions(jpeg.contents.get_data(), out width, out height))
            return;
        
        Orientation orientation = Orientation.TOP_LEFT;
        PhotoMetadata metadata = new PhotoMetadata();
        try {
            metadata.read_from_buffer(jpeg.contents.get_data());
            orientation = metadata.get_orientation();
        } catch (Error err) {
            // read as the top left
        }
        BackingPhotoRow backing = new BackingPhotoRow();
        backing.file_format = PhotoFileFormat.JFIF;
        backing.dim = Dimensions(width, height);
        backing.filesize = jpeg.size;
        backing.original_orientation = orientation;
        analysis.camera_backing = backing;
    }
    
    // Never throws: a file that cannot be imported is a PhotoAnalysis with the reason for the report. `camera_jpeg` is
    // the JPEG of a pair, read by the caller; the thumbnails of a pair are not made here (PhotoAnalysis.pair).
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis analyze(string path, FileFacts facts, ImportID import_id, FileFacts? camera_jpeg = null) {
        PhotoAnalysis analysis = new PhotoAnalysis();
        
        PhotoFileInterrogator interrogator = new PhotoFileInterrogator(File.new_for_path(path),
            PhotoFileSniffer.Options.NO_MD5, facts.contents);
        interrogator.keep_decoded = true;
        try {
            interrogator.interrogate();
        } catch (Error err) {
            warning("Unable to interrogate photo file %s: %s", path, err.message);
            analysis.result = ImportResult.DECODE_ERROR;
            
            return analysis;
        }
        
        if (interrogator.get_is_photo_corrupted()) {
            analysis.result = ImportResult.NOT_AN_IMAGE;
            
            return analysis;
        }
        
        DetectedPhotoInformation? detected = interrogator.get_detected_photo_information();
        if (detected == null || detected.file_format == PhotoFileFormat.UNKNOWN) {
            analysis.result = ImportResult.UNSUPPORTED_FORMAT;
            
            return analysis;
        }
        
        if (detected.colorspace != Gdk.Colorspace.RGB || detected.channels < 3 || detected.bits_per_channel != 8) {
            message("Not importing %s: Unsupported color format", path);
            analysis.result = ImportResult.UNSUPPORTED_FORMAT;
            
            return analysis;
        }
        
        PhotoFileFormat format = detected.file_format;
        describe(analysis, facts, import_id, detected.metadata, detected.image_dim, format);
        
        if (camera_jpeg != null && format == PhotoFileFormat.RAW) {
            add_camera_jpeg(analysis, camera_jpeg);
            analysis.pair = true;
            
            return analysis;
        }
        
        // by the format of the bytes, not of the name: a file is imported as what it is
        switch (format) {
            case PhotoFileFormat.JFIF:
                analysis.result = make_jpeg_thumbnails(analysis, path, facts);
                break;
            
            case PhotoFileFormat.RAW:
                analysis.result = make_raw_thumbnails(analysis, path, facts);
                break;
            
            default:
                analysis.result = make_thumbnails(analysis, new DecodedPictureReader(path, format, detected.decoded),
                    format);
                break;
        }
        
        return analysis;
    }
    
    // The thumbnails of a JPEG: at the DCT scale of the first one; a small or non-RGB picture goes to the reader of the
    // format.
    private static ImportResult make_jpeg_thumbnails(PhotoAnalysis analysis, string path, FileFacts facts) {
        try {
            JpegAnalysis jpeg = JpegAnalyzer.analyze(facts.contents, thumbnail_sizes, (int) analysis.row.orientation);
            analysis.thumbnails.encoded = jpeg.thumbnails;
            
            return ImportResult.SUCCESS;
        } catch (Error err) {
            debug("Not making the thumbnails of %s at the DCT scale: %s", path, err.message);
        }
        
        JfifReader reader = new JfifReader(path);
        reader.use_contents(facts.contents);
        return make_thumbnails(analysis, reader, PhotoFileFormat.JFIF);
    }
    
    // The thumbnails of a RAW file: from the JPEG the camera embeds; any other preview, or none, by the RAW reader.
    private static ImportResult make_raw_thumbnails(PhotoAnalysis analysis, string path, FileFacts facts) {
        try {
            GRaw.Processor processor = new GRaw.Processor();
            processor.output_params->user_flip = GRaw.Flip.NONE;
            processor.open_buffer(facts.contents.get_data());
            processor.unpack_thumb();
            unowned LibRaw.Thumbnail thumbnail = processor.get_thumbnail();
            if (thumbnail.tformat == LibRaw.ThumbnailFormat.JPEG && thumbnail.thumb.length > 0) {
                Dimensions dim = analysis.row.master.dim;
                analysis.thumbnails.encoded = JpegAnalyzer.thumbnails_as(new Bytes(thumbnail.thumb), dim.width,
                    dim.height, thumbnail_sizes, (int) analysis.row.orientation);
                
                return ImportResult.SUCCESS;
            }
        } catch (Error err) {
            debug("No thumbnail of %s from its embedded JPEG: %s", path, err.message);
        }
        
        RawReader reader = new RawReader(path);
        reader.use_contents(facts.contents);
        reader.set_role(PhotoFileReader.Role.THUMBNAIL);
        return make_thumbnails(analysis, reader, PhotoFileFormat.RAW);
    }
    
    // The thumbnails of a picture that a reader gives, made by the code that makes them from a file, and encoded. A
    // photo that can be written in its own format keeps pixbufs for the thumbnail writer; the others are JPEG files,
    // with alpha laid over white.
    private static ImportResult make_thumbnails(PhotoAnalysis analysis, PhotoFileReader reader,
        PhotoFileFormat format) {
        Thumbnails thumbnails = new Thumbnails();
        try {
            ThumbnailCache.generate_for_photo(thumbnails, reader, analysis.row.orientation, analysis.row.master.dim);
        } catch (Error err) {
            return ImportResult.convert_error(err, ImportResult.FILE_ERROR);
        }
        
        return keep_thumbnails(analysis.thumbnails, thumbnails, format);
    }
    
    // The thumbnails of a RAW+JPEG pair (PhotoAnalysis.pair), which the writer makes once it has developed the RAW
    // file, from the image that the photo shows: `development` is what the default developer gave; for CAMERA the image
    // is `camera` (null if the JPEG was not written), made from `jpeg` or its file. If it cannot be read, the
    // thumbnails are the RAW file's own. Not SUCCESS if they cannot be made.
    //
    // NOTE: This method is thread-safe.
    public static ImportResult make_pair_thumbnails(PhotoAnalysis analysis, string path, FileFacts facts, FileFacts? jpeg,
        RawDevelopment development, RawDevelopment? camera) {
        RawDevelopment? shown = (development.developer == RawDeveloper.CAMERA) ? camera : development;
        if (shown != null && shown.row != null && shown.readable) {
            if (shown == camera && jpeg != null && jpeg.contents != null
                && make_camera_jpeg_thumbnails(analysis.thumbnails, path, jpeg.contents, camera.row))
                return ImportResult.SUCCESS;
            if (make_development_thumbnails(analysis.thumbnails, path, shown.row, development.developer))
                return ImportResult.SUCCESS;
        }
        
        return make_raw_thumbnails(analysis, path, facts);
    }
    
    // The thumbnails of the camera JPEG of a pair, from its bytes; false if they cannot be made that way
    private static bool make_camera_jpeg_thumbnails(PhotoThumbnails target, string path, Bytes jpeg,
        BackingPhotoRow backing) {
        try {
            target.encoded = JpegAnalyzer.analyze(jpeg, thumbnail_sizes_of_image,
                (int) backing.original_orientation).thumbnails;
        } catch (Error err) {
            debug("Not making the thumbnails of the camera JPEG of %s from its bytes: %s", path, err.message);
            
            return false;
        }
        
        target.backing = backing;
        target.developer = RawDeveloper.CAMERA;
        
        return true;
    }
    
    // The thumbnails of a development of a RAW file, from its file, as
    // ThumbnailCache.generate_for_untransformed_photo()
    // makes them; false if they cannot be made. `path` names the photo in the log.
    private static bool make_development_thumbnails(PhotoThumbnails target, string path, BackingPhotoRow backing,
        RawDeveloper developer) {
        Thumbnails made = new Thumbnails();
        try {
            ThumbnailCache.generate_for_untransformed_photo(made, backing.file_format.create_reader(backing.filepath),
                backing.original_orientation, backing.dim);
        } catch (Error err) {
            debug("Unable to make thumbnails of %s from %s: %s", path, backing.filepath, err.message);
            
            return false;
        }
        
        if (keep_thumbnails(target, made, PhotoFileFormat.RAW) != ImportResult.SUCCESS)
            return false;
        
        target.backing = backing;
        target.developer = developer;
        
        return true;
    }
    
    // Keeps `thumbnails` in `target`, as pixbufs or encoded. Not SUCCESS if they cannot be encoded.
    private static ImportResult keep_thumbnails(PhotoThumbnails target, Thumbnails thumbnails, PhotoFileFormat format) {
        if (Photo.thumbnail_format_for(format) != PhotoFileFormat.JFIF) {
            target.pixbufs = thumbnails;
            
            return ImportResult.SUCCESS;
        }
        
        EncodedThumbnail[] encoded = new EncodedThumbnail[ThumbnailCache.ALL_SIZES.length];
        for (int ctr = 0; ctr < encoded.length; ctr++) {
            Gdk.Pixbuf thumbnail = thumbnails.get(ThumbnailCache.ALL_SIZES[ctr]);
            if (thumbnail.bits_per_sample != 8 || thumbnail.n_channels < 3)
                return ImportResult.UNSUPPORTED_FORMAT;
            
            Bytes pixels;
            int rowstride;
            if (thumbnail.has_alpha) {
                Bytes? flat = JpegScaled.strip_alpha(thumbnail.get_pixels(), thumbnail.width, thumbnail.height,
                    thumbnail.rowstride);
                if (flat == null)
                    return ImportResult.FILE_ERROR;
                pixels = flat;
                rowstride = thumbnail.width * 3;
            } else {
                pixels = thumbnail.read_pixel_bytes();
                rowstride = thumbnail.rowstride;
            }
            
            encoded[ctr] = ThumbnailMaker.encode(pixels, thumbnail.width, thumbnail.height, rowstride, ctr == 0);
            if (encoded[ctr] == null)
                return ImportResult.FILE_ERROR;
        }
        target.encoded = encoded;
        
        return ImportResult.SUCCESS;
    }
}
