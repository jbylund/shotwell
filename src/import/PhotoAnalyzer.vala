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
    // its thumbnails, and the image they were made from
    public PhotoThumbnails thumbnails = new PhotoThumbnails();
    // For a RAW file that was imported with the JPEG its camera made: the JPEG (its bytes, its metadata, and the row
    // that is its development, which the writer completes with the file it made of it). The thumbnails are of that
    // JPEG if the photo shows it
    public Bytes? camera_contents = null;
    public PhotoMetadata? camera_metadata = null;
    public BackingPhotoRow? camera_backing = null;
}

// The thumbnails of a photo, as the import writes them, and the image they were made from
public class PhotoThumbnails {
    // LARGE then BIG then MEDIUM (ThumbnailCache.Size), as JPEG files
    public EncodedThumbnail[]? encoded = null;
    // or, for a photo whose thumbnails are kept in its own format (PNG, TIFF, BMP: formats that can be written),
    // the pixbufs, which the thumbnail writer writes in that format as it always did
    public Thumbnails? pixbufs = null;
    // the image the thumbnails were made from, and its developer, for a RAW+JPEG pair (see
    // ThumbnailCache.generate_for_untransformed_photo()): null if they are made from the RAW file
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
    // for the writer to copy it, and the row of its development from what the bytes tell, whatever the developer.
    // When the JPEG is what the photo shows (its developer is the camera's) the thumbnails are made from it; if they
    // cannot be made that way they are the RAW file's. A JPEG whose size the bytes do not tell has no row here: the
    // writer reads it from the copy (RawDevelopment.camera()).
    private static void add_camera_jpeg(PhotoAnalysis analysis, FileFacts jpeg, bool shows_it) {
        analysis.camera_contents = jpeg.contents;
        analysis.camera_metadata = new PhotoMetadata();
        try {
            analysis.camera_metadata.read_from_buffer(jpeg.contents.get_data());
        } catch (Error err) {
            analysis.camera_metadata = null;
        }
        
        int width = 0, height = 0;
        if (!JpegScaled.dimensions(jpeg.contents.get_data(), out width, out height))
            return;
        
        Orientation orientation = (analysis.camera_metadata != null) ? analysis.camera_metadata.get_orientation()
            : Orientation.TOP_LEFT;
        BackingPhotoRow backing = new BackingPhotoRow();
        backing.file_format = PhotoFileFormat.JFIF;
        backing.dim = Dimensions(width, height);
        backing.filesize = jpeg.size;
        backing.original_orientation = orientation;
        analysis.camera_backing = backing;
        if (!shows_it)
            return;
        
        try {
            analysis.thumbnails.encoded = JpegAnalyzer.analyze(jpeg.contents, thumbnail_sizes_of_image,
                (int) orientation).thumbnails;
        } catch (Error err) {
            debug("Not making the thumbnails of the camera JPEG %s from its bytes: %s", jpeg.path, err.message);
            
            return;
        }
        
        analysis.thumbnails.backing = backing;
        analysis.thumbnails.developer = RawDeveloper.CAMERA;
    }
    
    // Never throws: a file that cannot be imported is a PhotoAnalysis with the reason the import always gave for it.
    // `camera_jpeg` is the JPEG that the camera made with a RAW file (a RAW+JPEG pair), read by the caller;
    // `shows_camera_jpeg` is whether the photo shows it (the developer is not Shotwell's).
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis analyze(FileFacts facts, ImportID import_id, FileFacts? camera_jpeg = null,
        bool shows_camera_jpeg = true) {
        PhotoAnalysis analysis = new PhotoAnalysis();
        
        PhotoFileInterrogator interrogator = new PhotoFileInterrogator(File.new_for_path(facts.path),
            PhotoFileSniffer.Options.NO_MD5, facts.contents);
        interrogator.keep_decoded = true;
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
        
        DetectedPhotoInformation? detected = interrogator.get_detected_photo_information();
        if (detected == null || detected.file_format == PhotoFileFormat.UNKNOWN) {
            analysis.result = ImportResult.UNSUPPORTED_FORMAT;
            
            return analysis;
        }
        
        // verify basic mechanics of photo: RGB 8-bit encoding
        if (detected.colorspace != Gdk.Colorspace.RGB || detected.channels < 3 || detected.bits_per_channel != 8) {
            message("Not importing %s: Unsupported color format", facts.path);
            analysis.result = ImportResult.UNSUPPORTED_FORMAT;
            
            return analysis;
        }
        
        PhotoFileFormat format = detected.file_format;
        describe(analysis, facts, import_id, detected.metadata, detected.image_dim, format);
        
        if (camera_jpeg != null && format == PhotoFileFormat.RAW)
            add_camera_jpeg(analysis, camera_jpeg, shows_camera_jpeg);
        
        // the thumbnails by the format that the bytes have, which is the row's (a file whose name says another
        // format is imported as what it is)
        if (analysis.thumbnails.encoded == null && analysis.thumbnails.pixbufs == null) {
            switch (format) {
                case PhotoFileFormat.JFIF:
                    make_jpeg_thumbnails(analysis, facts, detected);
                    break;
                
                case PhotoFileFormat.RAW:
                    make_raw_thumbnails(analysis, facts);
                    break;
                
                default:
                    make_thumbnails(analysis, new DecodedPictureReader(facts.path, format, detected.decoded), format);
                    break;
            }
        }
        
        return analysis;
    }
    
    // The thumbnails of a JPEG: at the DCT scale of the first one, or, for a picture that is smaller than its
    // thumbnails (they are scaled up) or that libjpeg cannot make RGB of, decoded whole.
    private static void make_jpeg_thumbnails(PhotoAnalysis analysis, FileFacts facts, DetectedPhotoInformation detected) {
        try {
            JpegAnalysis jpeg = JpegAnalyzer.analyze(facts.contents, thumbnail_sizes, (int) analysis.row.orientation);
            analysis.thumbnails.encoded = jpeg.thumbnails;
            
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
                    analysis.thumbnails.encoded = thumbnails;
                    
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
        
        ImportResult kept = keep_thumbnails(analysis.thumbnails, thumbnails, format);
        if (kept != ImportResult.SUCCESS)
            analysis.result = kept;
    }
    
    // The thumbnails of a RAW+JPEG pair whose photo shows a development that was made of the RAW file: from that
    // image, as ThumbnailCache.generate_for_untransformed_photo() makes them. If they cannot be made, `thumbnails`,
    // the thumbnails of the RAW file, stay. `path` names the photo in the log.
    public static PhotoThumbnails make_development_thumbnails(PhotoThumbnails thumbnails, string path,
        BackingPhotoRow backing, RawDeveloper developer) {
        Thumbnails made = new Thumbnails();
        try {
            ThumbnailCache.generate_for_untransformed_photo(made, backing.file_format.create_reader(backing.filepath),
                backing.original_orientation, backing.dim);
        } catch (Error err) {
            debug("Unable to make thumbnails of %s from %s: %s", path, backing.filepath, err.message);
            
            return thumbnails;
        }
        
        PhotoThumbnails development = new PhotoThumbnails();
        development.backing = thumbnails.backing;
        development.developer = thumbnails.developer;
        if (keep_thumbnails(development, made, PhotoFileFormat.RAW) == ImportResult.SUCCESS) {
            development.backing = backing;
            development.developer = developer;
        }
        
        return development;
    }
    
    // Keeps `thumbnails` in `target`, as pixbufs or encoded (see make_thumbnails()). Not SUCCESS if they cannot be
    // encoded.
    private static ImportResult keep_thumbnails(PhotoThumbnails target, Thumbnails thumbnails, PhotoFileFormat format) {
        PhotoFileFormat thumbnail_format = format.can_write_image() ? format : PhotoFileFormat.get_system_default_format();
        if (thumbnail_format != PhotoFileFormat.JFIF) {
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
            
            Bytes? jpeg = JpegScaled.encode(pixels.get_data(), thumbnail.width, thumbnail.height, rowstride,
                ThumbnailMaker.QUALITY);
            if (jpeg == null)
                return ImportResult.FILE_ERROR;
            encoded[ctr] = new EncodedThumbnail(thumbnail.width, thumbnail.height, jpeg, (ctr == 0) ? pixels : null,
                rowstride);
        }
        target.encoded = encoded;
        
        return ImportResult.SUCCESS;
    }
}
