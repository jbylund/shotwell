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
    // The metadata the row was made from; the writer picks the folder of the copy by its creation time, and then drops
    // it (LibraryImportStages.write())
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
    // the image the thumbnails came from, and its developer, for a pair (make_pair_thumbnails()); else null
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

// The analysis of a photo of any format from its bytes. A JPEG, and the JPEG that a RAW file embeds, are decoded at the
// DCT scale of the first thumbnail; every other picture is decoded once, by the sniffer or the reader of its format.
// Whatever decoded it, ThumbnailMaker makes the thumbnails of the picture.
public class PhotoAnalyzer {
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
                analysis.result = make_thumbnails(analysis.thumbnails, detected.decoded, analysis.row.orientation,
                    format);
                break;
        }
        
        return analysis;
    }
    
    // The thumbnails of a JPEG: at the DCT scale of the first one; a picture that libjpeg cannot make into RGB is read
    // by the reader of the format.
    private static ImportResult make_jpeg_thumbnails(PhotoAnalysis analysis, string path, FileFacts facts) {
        try {
            JpegAnalysis jpeg = JpegAnalyzer.analyze(facts.contents, ThumbnailCache.thumbnail_sizes,
                (int) analysis.row.orientation);
            analysis.thumbnails.encoded = jpeg.thumbnails;
            
            return ImportResult.SUCCESS;
        } catch (Error err) {
            debug("Not making the thumbnails of %s at the DCT scale: %s", path, err.message);
        }
        
        JfifReader reader = new JfifReader(path);
        reader.use_contents(facts.contents);
        Gdk.Pixbuf picture;
        try {
            picture = reader.unscaled_read();
        } catch (Error err) {
            return ImportResult.convert_error(err, ImportResult.FILE_ERROR);
        }
        
        return make_thumbnails(analysis.thumbnails, picture, analysis.row.orientation, PhotoFileFormat.JFIF);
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
                    dim.height, ThumbnailCache.thumbnail_sizes, (int) analysis.row.orientation, false);
                
                return ImportResult.SUCCESS;
            }
        } catch (Error err) {
            debug("No thumbnail of %s from its embedded JPEG: %s", path, err.message);
        }
        
        RawReader reader = new RawReader(path);
        reader.use_contents(facts.contents);
        reader.set_role(PhotoFileReader.Role.THUMBNAIL);
        // developed at the size of the largest thumbnail, or whole if it cannot be
        Dimensions dim = analysis.row.master.dim;
        Gdk.Pixbuf picture;
        try {
            try {
                picture = reader.scaled_read(dim, ThumbnailCache.Size.LARGEST.get_scaling().get_scaled_dimensions(dim));
            } catch (Error err) {
                picture = reader.unscaled_read();
            }
        } catch (Error err) {
            return ImportResult.convert_error(err, ImportResult.FILE_ERROR);
        }
        
        return make_thumbnails(analysis.thumbnails, picture, analysis.row.orientation, PhotoFileFormat.RAW);
    }
    
    // The thumbnails of a decoded picture, turned to `orientation` here, kept as keep_thumbnails() keeps them
    private static ImportResult make_thumbnails(PhotoThumbnails target, Gdk.Pixbuf picture, Orientation orientation,
        PhotoFileFormat format) {
        return keep_thumbnails(target, ThumbnailCache.make_thumbnails(orientation.rotate_pixbuf(picture)), format);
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
        if (shown != null && shown.row != null && shown.readable && make_development_thumbnails(analysis.thumbnails,
            path, shown.row, development.developer, (shown == camera && jpeg != null) ? jpeg.contents : null))
            return ImportResult.SUCCESS;
        
        return make_raw_thumbnails(analysis, path, facts);
    }
    
    // The thumbnails of a development of a RAW file (`backing`), from its file or, for the camera's JPEG, from its bytes
    // (`jpeg`) if they were read: a JPEG at the DCT scale of the first thumbnail, any other picture by the reader of its
    // format. False if they cannot be made. `path` names the photo in the log.
    private static bool make_development_thumbnails(PhotoThumbnails target, string path, BackingPhotoRow backing,
        RawDeveloper developer, Bytes? jpeg) {
        try {
            bool made = false;
            Bytes? contents = jpeg;
            if (contents == null && backing.file_format == PhotoFileFormat.JFIF) {
                uint8[] data;
                FileUtils.get_data(backing.filepath, out data);
                contents = new Bytes.take((owned) data);
            }
            if (contents != null) {
                try {
                    target.encoded = JpegAnalyzer.analyze(contents, ThumbnailCache.thumbnail_sizes,
                        (int) backing.original_orientation).thumbnails;
                    made = true;
                } catch (Error err) {
                    debug("Not making the thumbnails of %s from the JPEG %s: %s", path, backing.filepath, err.message);
                }
            }
            if (!made && make_thumbnails(target, backing.file_format.create_reader(backing.filepath).unscaled_read(),
                backing.original_orientation, PhotoFileFormat.RAW) != ImportResult.SUCCESS)
                return false;
        } catch (Error err) {
            debug("Unable to make thumbnails of %s from %s: %s", path, backing.filepath, err.message);
            
            return false;
        }
        
        target.backing = backing;
        target.developer = developer;
        
        return true;
    }
    
    // Keeps `thumbnails` (in the order of ThumbnailCache.ALL_SIZES) in `target`: a photo that can be written in its own
    // format keeps pixbufs for the thumbnail writer; the others are JPEG files. Not SUCCESS if they cannot be encoded.
    private static ImportResult keep_thumbnails(PhotoThumbnails target, Gdk.Pixbuf[] thumbnails, PhotoFileFormat format) {
        if (Photo.thumbnail_format_for(format) != PhotoFileFormat.JFIF) {
            target.pixbufs = new Thumbnails.of(thumbnails);
            
            return ImportResult.SUCCESS;
        }
        
        foreach (Gdk.Pixbuf thumbnail in thumbnails) {
            if (thumbnail.bits_per_sample != 8 || thumbnail.n_channels < 3)
                return ImportResult.UNSUPPORTED_FORMAT;
        }
        target.encoded = ThumbnailMaker.encode_all(thumbnails);
        
        return (target.encoded != null) ? ImportResult.SUCCESS : ImportResult.FILE_ERROR;
    }
}
