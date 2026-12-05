// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: Jens Georg <mail@jensge.org>

public abstract class GlycinReader : PhotoFileReader {
    private Bytes? contents = null;
    
    protected GlycinReader(string filepath, PhotoFileFormat file_format) {
        base (filepath, file_format);
    }
    
    // The bytes of the file, which the caller has read: the reader decodes them, and does not read the file
    public void use_contents(Bytes contents) {
        this.contents = contents;
    }
    
    // A glycin loader of `file`, or of its bytes if `contents`, as every decode of a photo makes it: 8 bit RGB or
    // RGBA, not turned by the orientation
    public static Gly.Loader loader_for(File file, Bytes? contents) {
        Gly.Loader loader = (contents != null) ? new Gly.Loader.for_bytes(contents) : new Gly.Loader(file);
        loader.set_accepted_memory_formats(Gly.MemoryFormatSelection.R8G8B8A8 | Gly.MemoryFormatSelection.R8G8B8);
        loader.set_apply_transformations(false);
        
        return loader;
    }
    
    // The whole picture of `image`, at its size
    public static Gdk.Pixbuf full_frame(Gly.Image image) throws Error {
        Gly.FrameRequest request = new Gly.FrameRequest();
        request.set_scale(image.get_width(), image.get_height());
        Gly.Frame frame = image.get_specific_frame(request);
        
        return new Gdk.Pixbuf.from_bytes(frame.get_buf_bytes(), Gdk.Colorspace.RGB,
            frame.get_memory_format().has_alpha(), 8, (int) frame.get_width(), (int) frame.get_height(),
            (int) frame.get_stride());
    }
    
    public override PhotoMetadata read_metadata() throws Error {
        PhotoMetadata metadata = new PhotoMetadata();
        if (contents != null)
            metadata.read_from_buffer(contents.get_data());
        else
            metadata.read_from_file(get_file());
        
        return metadata;
    }
    
    public override Gdk.Pixbuf unscaled_read() throws Error {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope.glycin_decode(get_file()); bench_scope.start();
#endif
        Gly.Image image = loader_for(get_file(), contents).load();
        Gdk.Pixbuf pixbuf = full_frame(image);
        pixbuf.set_option("orientation", image.get_transformation_orientation().to_string());

        return pixbuf;
    }
    
    // The same as pixbuf.scale_simple(width, height, HYPER) for the pixels of a photo (8 bit RGB, no alpha) that
    // are scaled down: each pixel of the result is the average of the area it covers, which gdk-pixbuf's HYPER
    // also is, about 2.7 times as fast (and 0.6 to 1.9 of 255 different on average). Anything else is scaled by
    // gdk-pixbuf.
    public static Gdk.Pixbuf scale_down(Gdk.Pixbuf pixbuf, int width, int height) {
        if (!pixbuf.has_alpha && pixbuf.n_channels == 3 && pixbuf.bits_per_sample == 8
            && width <= pixbuf.width && height <= pixbuf.height) {
            Bytes? scaled = JpegScaled.scale_area(pixbuf.get_pixels(), pixbuf.width, pixbuf.height,
                pixbuf.rowstride, width, height);
            if (scaled != null)
                return new Gdk.Pixbuf.from_bytes(scaled, Gdk.Colorspace.RGB, false, 8, width, height, width * 3);
        }
        
        return pixbuf.scale_simple(width, height, Gdk.InterpType.HYPER);
    }
    
    public override Gdk.Pixbuf scaled_read(Dimensions full, Dimensions scaled) throws Error {
        // Fork only: a JPEG is decoded by libjpeg at the smallest DCT scale that still has the
        // pixels of the thumbnail, so the full-size image is never built. Any file libjpeg cannot
        // turn into RGB goes to glycin as before.
        if (get_file_format() == PhotoFileFormat.JFIF) {
#if BENCHMARK
            var bench_scope = new BenchCounters.Scope.glycin_decode(get_file()); bench_scope.start();
#endif
            int width, height, rowstride;
            Bytes? bytes = (contents != null)
                ? JpegScaled.decode_mem(contents.get_data(), scaled.width, scaled.height, out width, out height,
                    out rowstride)
                : JpegScaled.decode(get_filepath(), scaled.width, scaled.height, out width, out height, out rowstride);
            if (bytes != null) {
                var decoded = new Gdk.Pixbuf.from_bytes(bytes, Gdk.Colorspace.RGB, false, 8, width,
                    height, rowstride);
                if (width == scaled.width && height == scaled.height)
                    return decoded;
                
                return scale_down(decoded, scaled.width, scaled.height);
            }
        }
        
        var result = unscaled_read();

        return result.scale_simple(scaled.width, scaled.height, Gdk.InterpType.HYPER);
    }
}

public abstract class GlycinWriter : PhotoFileWriter {
    protected Gly.Creator creator;
    static string? mime_from_photo_file_format(PhotoFileFormat ffm) {
        switch (ffm) {
            case PhotoFileFormat.JFIF:
                return "image/jpeg";
            case PhotoFileFormat.PNG:
                return "image/png";
            case PhotoFileFormat.TIFF:
                return "image/tiff";
            case PhotoFileFormat.BMP:
                return "image/bmp";
            case PhotoFileFormat.GIF:
                return "image/gif";
            case PhotoFileFormat.WEBP:
                return "image/webp";
            case PhotoFileFormat.AVIF:
                return "image/avif";
            case PhotoFileFormat.HEIF:
                return "image/heif";
            case PhotoFileFormat.JPEGXL:
                return "image/jxl";
            case PhotoFileFormat.JPEG2000:
                return "image/jp2";
            case PhotoFileFormat.SVG:
                return "image/svg+xml";
            default:
                return null;
        }
    }

    protected GlycinWriter(string basepath, PhotoFileFormat ffm) {
        base(basepath, ffm);
    }

    protected void prepare_creator(Gdk.Pixbuf pixbuf) throws Error {
        creator = new Gly.Creator(GlycinWriter.mime_from_photo_file_format(get_file_format()));
        var data = pixbuf.read_pixel_bytes();
        var width = pixbuf.get_width();
        var height = pixbuf.get_height();
        var stride = pixbuf.get_rowstride();
        var format = pixbuf.get_n_channels() == 3 ? Gly.MemoryFormat.R8G8B8 : Gly.MemoryFormat.R8G8B8A8;

        creator.add_frame_with_stride(width, height, stride, format, data);
    }

    protected async void do_write_async(int io_priority, Cancellable? cancellable) throws Error {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope.encode(get_file_format() == PhotoFileFormat.JFIF); bench_scope.start();
#endif
        var image = yield creator.create_async(cancellable);
        var data = image.get_data();

        var file = File.new_for_path(get_filepath());
        var os = yield file.replace_async(null, false, GLib.FileCreateFlags.NONE, io_priority, cancellable);
        unowned uint8[]? raw_data = data.get_data();
        yield os.write_all_async(raw_data, io_priority, cancellable, null);
    }

    protected void do_write() throws Error {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope.encode(get_file_format() == PhotoFileFormat.JFIF); bench_scope.start();
#endif
        var image = creator.create();
        var data = image.get_data();

        var file = File.new_for_path(get_filepath());
        var os = file.replace(null, false, GLib.FileCreateFlags.NONE);
        unowned uint8[]? raw_data = data.get_data();
        os.write_all(raw_data, null);
    }

}

public abstract class GlycinSniffer : PhotoFileSniffer {
    private DetectedPhotoInformation detected = null;
    
    protected GlycinSniffer(File file, PhotoFileSniffer.Options options) {
        base (file, options);
    }

    public static string? format_name_from_mime(string mime_type) {
        switch (mime_type) {
            case "image/png":
                return "png";
            case "image/avif":
                return "avif";
            case "image/bmp":
                return "bmp";
            case "image/gif":
                return "gif";
            case "image/heif":
                return "heif";
            case "image/jxl":
                return "jxl";
            case "image/jp2":
            case "image/x-jp2-codestream":
                return "jpeg2000";
            case "image/svg+xml":
            case "image/svg+xml-compressed":
                return "svg";
            case "image/tiff":
                return "tiff";
            case "image/jpeg":
                return "jpeg";
            default:
                break;
        }

        return null;
    }
    
    public override DetectedPhotoInformation? sniff(out bool is_corrupted) throws Error {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.GLYCIN_SNIFF); bench_scope.start();
#endif
        detected = new DetectedPhotoInformation();
        is_corrupted = false;
        
        var image = GlycinReader.loader_for(file, contents).load();
        var width = image.get_width();
        var height = image.get_height();
        
        detected.colorspace = Gdk.Colorspace.RGB;
        detected.bits_per_channel = 8;
        detected.format_name = GlycinSniffer.format_name_from_mime(image.get_mime_type());
        detected.file_format = PhotoFileFormat.from_pixbuf_name(detected.format_name);
        
        if (image.get_mime_type() == "image/jpeg") {
            // glycin already knows the size from the header, so decoding the whole image here
            // would only be thrown away. A JPEG has no alpha and is always decoded as RGB, even
            // a grayscale one, so channels is 3 as it was with the frame's memory format
            detected.channels = 3;
            detected.image_dim = Dimensions((int)width, (int)height);
        } else {
            Gdk.Pixbuf decoded = GlycinReader.full_frame(image);
            detected.channels = decoded.has_alpha ? 4 : 3;
            detected.image_dim = Dimensions.for_pixbuf(decoded);
            if (keep_decoded)
                detected.decoded = decoded;
        }
            
        ContentHasher? hasher = null;
        if (calc_md5)
            hasher = new ContentHasher(HashAlgorithm.XXH3_128);
        
        detected.metadata = new PhotoMetadata();
        try {
            read_metadata_of_input(detected.metadata);
        } catch (Error err) {
            // no metadata detected
            detected.metadata = null;
        }
        
        if (calc_md5 && detected.metadata != null) {
            detected.thumbnail_xxh3 = detected.metadata.thumbnail_hashes(false).xxh3;
        }
    
        if (calc_md5) {
            // if no MD5, don't read as much, as the needed info will probably be gleaned
            // in the first 8K to 16K
            uint8[] buffer = new uint8[64 * 1024];
            size_t count = 0;
            
            // loop through until all conditions we're searching for are met
            FileInputStream fins = file.read(null);
            for (;;) {
                size_t bytes_read = fins.read(buffer, null);
                if (bytes_read <= 0)
                    break;
                
                count += bytes_read;
                
                hasher.update(buffer, bytes_read);                            
            }
                    
            if (fins != null)
                fins.close(null);
            
            detected.xxh3 = hasher.get_string();
        }
                
        return detected;
    }
}

