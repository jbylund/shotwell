/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Everything the import of a photo knows about it before anything is written (docs/import-pipeline-design.md,
// P4): the row of the library, the keywords the photo is imported with, and its thumbnails. It is made from
// the bytes of the file by PhotoAnalyzer, and is what the commit stage turns into a LibraryPhoto.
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
    // The thumbnails of the photo, LARGE then BIG then MEDIUM (ThumbnailCache.Size), as JPEG files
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
    // the image the thumbnails were made from, and its developer, for a RAW+JPEG pair (see
    // ThumbnailCache.generate_for_untransformed_photo()): null if they are made from the RAW file
    public BackingPhotoRow? thumbnails_backing = null;
    public RawDeveloper thumbnails_developer = RawDeveloper.CAMERA;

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

// A picture that is already decoded, as the reader of the photo for ThumbnailCache.generate_for_photo(), so that the
// thumbnails of a photo of any format are made by the code that always made them, from one decode.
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

// The analysis of a photo of any format from its bytes: the format and the size by the sniffers (which work on the
// bytes the reader has, and say what is wrong with a file that is not a photo, as they always did), the row from the
// metadata (describe()), and the thumbnails by the way that suits the format: a JPEG and the JPEG that a RAW file
// embeds are decoded at the DCT scale of the first thumbnail and scaled by ThumbnailMaker; every other picture is
// decoded once, by the sniffer, and its thumbnails are made by ThumbnailCache.generate_for_photo(), the code that
// always made them, and encoded here.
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
    
    // Gives the analysis of a RAW file the JPEG that its camera made with it (a RAW+JPEG pair): its bytes and metadata,
    // for the writer to copy it, and the row of its development from what the bytes tell. When the JPEG is what the
    // photo shows (its developer is the camera's) the thumbnails are made from it; if it cannot be read that way the
    // thumbnails are the RAW file's and the pair is registered as it always was.
    private static void add_camera_jpeg(PhotoAnalysis analysis, FileFacts jpeg, bool shows_it) {
        analysis.camera_contents = jpeg.contents;
        analysis.camera_metadata = new PhotoMetadata();
        try {
            analysis.camera_metadata.read_from_buffer(jpeg.contents.get_data());
        } catch (Error err) {
            analysis.camera_metadata = null;
        }
        
        int width = 0, height = 0;
        if (!shows_it || !JpegScaled.dimensions(jpeg.contents.get_data(), out width, out height))
            return;
        
        Orientation orientation = (analysis.camera_metadata != null) ? analysis.camera_metadata.get_orientation()
            : Orientation.TOP_LEFT;
        try {
            analysis.thumbnails = JpegAnalyzer.analyze(jpeg.contents, thumbnail_sizes_of_image, (int) orientation).thumbnails;
        } catch (Error err) {
            debug("Not making the thumbnails of the camera JPEG %s from its bytes: %s", jpeg.path, err.message);
            
            return;
        }
        
        BackingPhotoRow backing = new BackingPhotoRow();
        backing.file_format = PhotoFileFormat.JFIF;
        backing.dim = Dimensions(width, height);
        backing.filesize = jpeg.size;
        backing.original_orientation = orientation;
        analysis.camera_backing = backing;
        analysis.thumbnails_backing = backing;
        analysis.thumbnails_developer = RawDeveloper.CAMERA;
    }
    
    // What the bytes of a photo tell, without its thumbnails: the sniffer says the format and the size and what is
    // wrong with a file that is not a photo, and describe() makes the row. Never throws: a file that cannot be
    // imported is a PhotoAnalysis with the reason the import always gave for it (and `detected` is null).
    // The import and the reimport of a changed file use this, so that what a file is has one definition.
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis identify(FileFacts facts, ImportID import_id, bool keep_decoded,
        out DetectedPhotoInformation? detected) {
        PhotoAnalysis analysis = new PhotoAnalysis();
        detected = null;
        
        PhotoFileInterrogator interrogator = new PhotoFileInterrogator(File.new_for_path(facts.path),
            facts.contents);
        interrogator.keep_decoded = keep_decoded;
        try {
            interrogator.interrogate();
        } catch (Error err) {
            warning("Unable to interrogate photo file %s: %s", facts.path, err.message);
            analysis.result = ImportResult.DECODE_ERROR;
            
            return analysis;
        }
        
        if (interrogator.get_is_photo_corrupted()) {
            analysis.result = ImportResult.NOT_AN_IMAGE;
            
            return analysis;
        }
        
        detected = interrogator.get_detected_photo_information();
        if (detected == null || detected.file_format == PhotoFileFormat.UNKNOWN) {
            analysis.result = ImportResult.UNSUPPORTED_FORMAT;
            detected = null;
            
            return analysis;
        }
        
        // verify basic mechanics of photo: RGB 8-bit encoding
        if (detected.colorspace != Gdk.Colorspace.RGB || detected.channels < 3 || detected.bits_per_channel != 8) {
            message("Not importing %s: Unsupported color format", facts.path);
            analysis.result = ImportResult.UNSUPPORTED_FORMAT;
            detected = null;
            
            return analysis;
        }
        
        describe(analysis, facts, import_id, detected.metadata, detected.image_dim, detected.file_format);
        
        return analysis;
    }
    
    // Reads the file at `path` once and says what it is now, for a photo of the library whose file has changed
    // (PhotoMonitor): the same facts as the import has of a file. Null, with a warning, if it is no longer a photo
    // that can be imported. Reads at most MAX_REIMPORT_BYTES of files at a time, and throws if the file cannot be read.
    // With `with_jpeg_thumbnails`, the thumbnails of a JPEG are made from the same bytes (analysis.thumbnails), so that
    // the file is not read again for them.
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis? identify_for_reimport(File file, out DetectedPhotoInformation? detected,
        bool with_jpeg_thumbnails = false) throws Error {
        detected = null;
        FileFacts facts = BufferedFileReader.read(0, file.get_path(), false, reimport_budget);
        PhotoAnalysis analysis = identify(facts, ImportID(), with_jpeg_thumbnails, out detected);
        if (analysis.result == ImportResult.SUCCESS && with_jpeg_thumbnails && detected.file_format == PhotoFileFormat.JFIF)
            make_thumbnails_of_file(analysis, facts, detected, true);
        facts.release();
        if (analysis.result != ImportResult.SUCCESS) {
            warning("Not re-importing %s: %s", file.get_path(), analysis.result.to_string());
            
            return null;
        }
        
        analysis.row.master.filepath = file.get_path();
        
        return analysis;
    }
    
    private const int64 MAX_REIMPORT_BYTES = 512 * 1024 * 1024;
    private static ByteBudget reimport_budget = new ByteBudget(MAX_REIMPORT_BYTES);
    
    // Never throws: a file that cannot be imported is a PhotoAnalysis with the reason the import always gave for it.
    // `camera_jpeg` is the JPEG that the camera made with a RAW file (a RAW+JPEG pair), read by the caller;
    // `shows_camera_jpeg` is whether the photo shows it (the developer is not Shotwell's).
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis analyze(FileFacts facts, ImportID import_id, FileFacts? camera_jpeg = null,
        bool shows_camera_jpeg = true) {
        DetectedPhotoInformation? detected;
        PhotoAnalysis analysis = identify(facts, import_id, true, out detected);
        if (analysis.result != ImportResult.SUCCESS)
            return analysis;
        
        if (camera_jpeg != null && detected.file_format == PhotoFileFormat.RAW)
            add_camera_jpeg(analysis, camera_jpeg, shows_camera_jpeg);
        
        if (analysis.thumbnails == null && analysis.pixbuf_thumbnails == null)
            make_thumbnails_of_file(analysis, facts, detected);
        
        return analysis;
    }
    
    // The thumbnails of the photo of `facts`, by the way that suits its format.
    // `regenerated`: of a photo that exists already, whose thumbnails LibraryPhoto.generate_thumbnails() makes from the
    // image as it is shown, by thumbnail_sizes_of_image(), and not as the import does.
    private static void make_thumbnails_of_file(PhotoAnalysis analysis, FileFacts facts, DetectedPhotoInformation detected,
        bool regenerated = false) {
        PhotoFileFormat format = detected.file_format;
        if (format == PhotoFileFormat.JFIF)
            make_jpeg_thumbnails(analysis, facts, detected, regenerated);
        else if (format == PhotoFileFormat.RAW)
            make_raw_thumbnails(analysis, facts);
        else
            make_thumbnails(analysis, new DecodedPictureReader(facts.path, format, detected.decoded), format);
    }
    
    // The thumbnails of a JPEG: at the DCT scale of the first one, or, for a picture that is smaller than its
    // thumbnails (they are scaled up) or that libjpeg cannot make RGB of, decoded whole.
    private static void make_jpeg_thumbnails(PhotoAnalysis analysis, FileFacts facts, DetectedPhotoInformation detected,
        bool regenerated) {
        try {
            JpegAnalysis jpeg;
            if (regenerated)
                jpeg = JpegAnalyzer.analyze(facts.contents, thumbnail_sizes_of_image, (int) analysis.row.orientation);
            else
                jpeg = JpegAnalyzer.analyze(facts.contents, thumbnail_sizes, (int) analysis.row.orientation);
            analysis.thumbnails = jpeg.thumbnails;
            
            return;
        } catch (Error err) {
            debug("Not making the thumbnails of %s at the DCT scale: %s", facts.path, err.message);
        }
        
        Dimensions dim = detected.image_dim;
        int width, height, rowstride;
        Bytes? pixels = JpegScaled.decode_mem(facts.contents.get_data(), dim.width, dim.height, out width, out height,
            out rowstride);
        Gdk.Pixbuf pixbuf;
        if (pixels != null && width == dim.width && height == dim.height) {
            pixbuf = new Gdk.Pixbuf.from_bytes(pixels, Gdk.Colorspace.RGB, false, 8, width, height, rowstride);
        } else {
            // not RGB (CMYK, say): glycin makes it so
            try {
                Gly.Loader loader = new Gly.Loader.for_bytes(facts.contents);
                loader.set_accepted_memory_formats(Gly.MemoryFormatSelection.R8G8B8A8 | Gly.MemoryFormatSelection.R8G8B8);
                loader.set_apply_transformations(false);
                Gly.Image image = loader.load();
                Gly.FrameRequest request = new Gly.FrameRequest();
                request.set_scale(image.get_width(), image.get_height());
                Gly.Frame frame = image.get_specific_frame(request);
                pixbuf = new Gdk.Pixbuf.from_bytes(frame.get_buf_bytes(), Gdk.Colorspace.RGB,
                    frame.get_memory_format().has_alpha(), 8, (int) frame.get_width(), (int) frame.get_height(),
                    (int) frame.get_stride());
            } catch (Error err) {
                analysis.result = ImportResult.convert_error(err, ImportResult.FILE_ERROR);
                
                return;
            }
        }
        
        make_thumbnails(analysis, new DecodedPictureReader(facts.path, PhotoFileFormat.JFIF, pixbuf), PhotoFileFormat.JFIF);
    }
    
    // The thumbnails of a RAW file: from the JPEG that the camera embeds, as a JPEG's are; any other preview, or none,
    // by the RAW reader as it always did.
    private static void make_raw_thumbnails(PhotoAnalysis analysis, FileFacts facts) {
        try {
            GRaw.Processor processor = new GRaw.Processor();
            processor.output_params->user_flip = GRaw.Flip.NONE;
            processor.open_buffer(facts.contents.get_data());
            processor.unpack_thumb();
            unowned LibRaw.Thumbnail thumbnail = processor.get_thumbnail();
            if (thumbnail.tformat == LibRaw.ThumbnailFormat.JPEG && thumbnail.thumb.length > 0) {
                Dimensions dim = analysis.row.master.dim;
                int orientation = (int) analysis.row.orientation;
                bool turned = orientation >= 5;
                int[] widths, heights;
                thumbnail_sizes(turned ? dim.height : dim.width, turned ? dim.width : dim.height, out widths,
                    out heights);
                EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(new Bytes(thumbnail.thumb), widths,
                    heights, orientation);
                if (thumbnails != null) {
                    analysis.thumbnails = thumbnails;
                    
                    return;
                }
            }
        } catch (Error err) {
            debug("No thumbnail of %s from its embedded JPEG: %s", facts.path, err.message);
        }
        
        RawReader reader = new RawReader(facts.path);
        reader.use_contents(facts.contents);
        reader.set_role(PhotoFileReader.Role.THUMBNAIL);
        make_thumbnails(analysis, reader, PhotoFileFormat.RAW);
    }
    
    // The thumbnails of a picture that a reader gives, by the code that makes them from a file, and encoded. A photo
    // that can be written in its own format (a PNG, a TIFF, a BMP) keeps its thumbnails in it, as pixbufs for the
    // thumbnail writer; the others are JPEG files, with any alpha laid over white as the encoder always did.
    private static void make_thumbnails(PhotoAnalysis analysis, PhotoFileReader reader, PhotoFileFormat format) {
        Thumbnails thumbnails = new Thumbnails();
        try {
            ThumbnailCache.generate_for_photo(thumbnails, reader, analysis.row.orientation, analysis.row.master.dim);
        } catch (Error err) {
            analysis.result = ImportResult.convert_error(err, ImportResult.FILE_ERROR);
            
            return;
        }
        
        keep_thumbnails(analysis, thumbnails, format);
    }
    
    // The thumbnails of a RAW+JPEG pair whose photo shows a development that was made of the RAW file: from that
    // image, as ThumbnailCache.generate_for_untransformed_photo() makes them. If they cannot be made the thumbnails of
    // the RAW file stay.
    public static void make_development_thumbnails(PhotoAnalysis analysis, BackingPhotoRow backing, RawDeveloper developer) {
        Thumbnails thumbnails = new Thumbnails();
        try {
            ThumbnailCache.generate_for_untransformed_photo(thumbnails, backing.file_format.create_reader(backing.filepath),
                backing.original_orientation, backing.dim);
        } catch (Error err) {
            debug("Unable to make thumbnails of %s from %s: %s", analysis.row.master.filepath, backing.filepath,
                err.message);
            
            return;
        }
        
        analysis.thumbnails = null;
        analysis.pixbuf_thumbnails = null;
        keep_thumbnails(analysis, thumbnails, PhotoFileFormat.RAW);
        if (analysis.result == ImportResult.SUCCESS) {
            analysis.thumbnails_backing = backing;
            analysis.thumbnails_developer = developer;
        }
    }
    
    private static void keep_thumbnails(PhotoAnalysis analysis, Thumbnails thumbnails, PhotoFileFormat format) {
        PhotoFileFormat thumbnail_format = format.can_write_image() ? format : PhotoFileFormat.get_system_default_format();
        if (thumbnail_format != PhotoFileFormat.JFIF) {
            analysis.pixbuf_thumbnails = thumbnails;
            
            return;
        }
        
        EncodedThumbnail[] encoded = new EncodedThumbnail[ThumbnailCache.ALL_SIZES.length];
        for (int ctr = 0; ctr < encoded.length; ctr++) {
            Gdk.Pixbuf thumbnail = thumbnails.get(ThumbnailCache.ALL_SIZES[ctr]);
            if (thumbnail.bits_per_sample != 8 || thumbnail.n_channels < 3) {
                analysis.result = ImportResult.UNSUPPORTED_FORMAT;
                
                return;
            }
            
            Bytes pixels;
            int rowstride;
            if (thumbnail.has_alpha) {
                Bytes? flat = JpegScaled.strip_alpha(thumbnail.get_pixels(), thumbnail.width, thumbnail.height,
                    thumbnail.rowstride);
                if (flat == null) {
                    analysis.result = ImportResult.FILE_ERROR;
                    
                    return;
                }
                pixels = flat;
                rowstride = thumbnail.width * 3;
            } else {
                pixels = thumbnail.read_pixel_bytes();
                rowstride = thumbnail.rowstride;
            }
            
            Bytes? jpeg = JpegScaled.encode(pixels.get_data(), thumbnail.width, thumbnail.height, rowstride,
                ThumbnailMaker.QUALITY);
            if (jpeg == null) {
                analysis.result = ImportResult.FILE_ERROR;
                
                return;
            }
            encoded[ctr] = new EncodedThumbnail(thumbnail.width, thumbnail.height, jpeg, (ctr == 0) ? pixels : null,
                rowstride);
        }
        analysis.thumbnails = encoded;
    }
}
