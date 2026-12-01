/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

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

// The analysis of a photo of a format that glycin decodes (PNG, TIFF, BMP, GIF, WebP, AVIF, HEIF, JPEG XL, JPEG 2000,
// SVG), and of a JPEG whose thumbnails are larger than it, from the bytes: the picture is decoded once, in memory
// (the old import decoded it twice, from the file, once to find its size and once for the thumbnails), the row is
// made as for every photo (PhotoAnalyzer.describe()), and the thumbnails by ThumbnailCache.generate_for_photo()
// from that decode, then encoded here. The alpha of a picture is laid over white, as the encoder always did.
public class GlycinAnalyzer {
    // Never throws. A file that glycin cannot decode is UNSUPPORTED_FORMAT, as for the sniffers.
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis analyze(FileFacts facts, ImportID import_id) {
        PhotoAnalysis analysis = new PhotoAnalysis();
        
        Gdk.Pixbuf pixbuf;
        PhotoFileFormat format;
        try {
            Gly.Loader loader = new Gly.Loader.for_bytes(facts.contents);
            loader.set_accepted_memory_formats(Gly.MemoryFormatSelection.R8G8B8A8 | Gly.MemoryFormatSelection.R8G8B8);
            loader.set_apply_transformations(false);
            Gly.Image image = loader.load();
            
            string? format_name = GlycinSniffer.format_name_from_mime(image.get_mime_type());
            format = (format_name != null) ? PhotoFileFormat.from_pixbuf_name(format_name) : PhotoFileFormat.UNKNOWN;
            if (format == PhotoFileFormat.UNKNOWN)
                return analysis;
            
            Gly.FrameRequest request = new Gly.FrameRequest();
            request.set_scale(image.get_width(), image.get_height());
            Gly.Frame frame = image.get_specific_frame(request);
            pixbuf = new Gdk.Pixbuf.from_bytes(frame.get_buf_bytes(), Gdk.Colorspace.RGB,
                frame.get_memory_format().has_alpha(), 8, (int) frame.get_width(), (int) frame.get_height(),
                (int) frame.get_stride());
        } catch (Error err) {
            // the old way finds out what is wrong with the file, and tells it as it always did
            debug("Not reading %s from its bytes: %s", facts.path, err.message);
            
            return analysis;
        }
        
        PhotoMetadata? metadata = new PhotoMetadata();
        try {
            metadata.read_from_buffer(facts.contents.get_data());
        } catch (Error err) {
            // no metadata detected
            metadata = null;
        }
        
        PhotoAnalyzer.describe(analysis, facts, import_id, metadata, Dimensions.for_pixbuf(pixbuf), format);
        analysis.reads_bytes = make_thumbnails(analysis, facts.path, format, pixbuf);
        
        return analysis;
    }
    
    // The thumbnails of a decoded picture, by the code that makes them from a file (which is given the picture as
    // its reader), encoded. False if that fails; the old way then imports the file.
    public static bool make_thumbnails(PhotoAnalysis analysis, string path, PhotoFileFormat format,
        Gdk.Pixbuf pixbuf) {
        Thumbnails thumbnails = new Thumbnails();
        try {
            ThumbnailCache.generate_for_photo(thumbnails, new DecodedPictureReader(path, format, pixbuf),
                analysis.row.orientation, analysis.row.master.dim);
        } catch (Error err) {
            debug("No thumbnails of %s from its bytes: %s", path, err.message);
            
            return false;
        }
        
        // the thumbnails of a photo that can be written in its own format are kept in it (a PNG's are PNG files),
        // by the thumbnail writer, as they always were; the others are JPEG files, which are encoded here
        PhotoFileFormat thumbnail_format = format.can_write_image() ? format : PhotoFileFormat.get_system_default_format();
        if (thumbnail_format != PhotoFileFormat.JFIF) {
            analysis.pixbuf_thumbnails = thumbnails;
            
            return true;
        }
        
        EncodedThumbnail[] encoded = new EncodedThumbnail[ThumbnailCache.ALL_SIZES.length];
        for (int ctr = 0; ctr < encoded.length; ctr++) {
            Gdk.Pixbuf thumbnail = thumbnails.get(ThumbnailCache.ALL_SIZES[ctr]);
            if (thumbnail.bits_per_sample != 8 || thumbnail.n_channels < 3)
                return false;
            
            Bytes pixels;
            int rowstride;
            if (thumbnail.has_alpha) {
                Bytes? stripped = JpegScaled.strip_alpha(thumbnail.get_pixels(), thumbnail.width, thumbnail.height,
                    thumbnail.rowstride);
                if (stripped == null)
                    return false;
                
                pixels = stripped;
                rowstride = thumbnail.width * 3;
            } else {
                pixels = thumbnail.read_pixel_bytes();
                rowstride = thumbnail.rowstride;
            }
            
            Bytes? jpeg = JpegScaled.encode(pixels.get_data(), thumbnail.width, thumbnail.height, rowstride,
                ThumbnailMaker.QUALITY);
            if (jpeg == null)
                return false;
            
            encoded[ctr] = new EncodedThumbnail(thumbnail.width, thumbnail.height, jpeg, (ctr == 0) ? pixels : null,
                rowstride);
        }
        analysis.thumbnails = encoded;
        
        return true;
    }
}
