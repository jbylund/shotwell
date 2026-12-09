/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// One thumbnail, as the JPEG that is written to the thumbnail cache.
public class EncodedThumbnail {
    public int width;
    public int height;
    public Bytes jpeg;
    // The pixels it was encoded from (8 bit RGB), kept for the largest thumbnail only: the application shows it as the
    // preview.
    public Bytes? pixels;
    public int rowstride;
    
    public EncodedThumbnail(int width, int height, Bytes jpeg, Bytes? pixels = null, int rowstride = 0) {
        this.rowstride = rowstride;
        this.width = width;
        this.height = height;
        this.jpeg = jpeg;
        this.pixels = pixels;
    }
}

// The thumbnails of a picture (docs/import-pipeline-design.md, P5), whatever decoded it: each size is made from the
// smallest picture at hand that has at least its pixels, by one scaler (scale()). A JPEG is decoded here, at the
// smallest DCT scale that has the pixels of the largest thumbnail. Nothing here knows about the library. Quality 90
// with every colour component at full resolution, as docs/jpeg-thumbnail-findings.md measured; the thumbnail cache
// encodes here too (encode_rgb()).
public class ThumbnailMaker {
    public const int QUALITY = 90;
    
    // The picture of `jpeg` as shown (turned to the EXIF orientation, 1 to 8), decoded at the smallest DCT scale that
    // has at least min_width x min_height of it, or whole if it is smaller. Null if it is not a JPEG that libjpeg can
    // turn into RGB.
    public static Gdk.Pixbuf? decode_jpeg(Bytes jpeg, int min_width, int min_height, int orientation = 1) {
        if (orientation < 1 || orientation > 8)
            return null;
        
        bool turned = orientation >= 5;
        int width, height, rowstride;
        Bytes? pixels = JpegScaled.decode_mem(jpeg.get_data(), turned ? min_height : min_width,
            turned ? min_width : min_height, out width, out height, out rowstride);
        if (pixels != null && orientation != 1) {
            // the decode is at the DCT scale of the first thumbnail, so this turns the fewest pixels
            pixels = JpegScaled.rotate(pixels.get_data(), width, height, rowstride, orientation, out width,
                out height);
            rowstride = width * 3;
        }
        if (pixels == null)
            return null;
        
        return new Gdk.Pixbuf.from_bytes(pixels, Gdk.Colorspace.RGB, false, 8, width, height, rowstride);
    }
    
    // The thumbnails of `picture` (as shown), one for each size given, the largest first. Each is made from the
    // smallest picture at hand that has at least its pixels: the picture, or a thumbnail made smaller from it. A size
    // larger than the picture is made from the picture.
    public static Gdk.Pixbuf[] make(Gdk.Pixbuf picture, int[] widths, int[] heights) {
        assert(widths.length == heights.length);
        Gdk.Pixbuf[] thumbnails = new Gdk.Pixbuf[widths.length];
        Gdk.Pixbuf smallest = picture;
        for (int ctr = 0; ctr < widths.length; ctr++) {
            int width = widths[ctr];
            int height = heights[ctr];
            bool smaller = width <= smallest.width && height <= smallest.height;
            Gdk.Pixbuf from = smaller ? smallest : picture;
            thumbnails[ctr] = (width == from.width && height == from.height) ? from : scale(from, width, height);
            if (smaller)
                smallest = thumbnails[ctr];
        }
        
        return thumbnails;
    }
    
    // The scaler of the thumbnails. Made smaller, each pixel is the average of the area it covers: by
    // JpegScaled.scale_area() for 8 bit RGB, about 2.7 times as fast as gdk-pixbuf's HYPER, which is also that average
    // (0.6 to 1.9 of 255 different on average), and by HYPER for any other picture. Made larger, by gdk-pixbuf's
    // BILINEAR.
    public static Gdk.Pixbuf scale(Gdk.Pixbuf pixbuf, int width, int height) {
        if (width > pixbuf.width || height > pixbuf.height)
            return pixbuf.scale_simple(width, height, Gdk.InterpType.BILINEAR);
        
        if (!pixbuf.has_alpha && pixbuf.n_channels == 3 && pixbuf.bits_per_sample == 8) {
            Bytes? scaled = JpegScaled.scale_area(pixbuf.read_pixel_bytes().get_data(), pixbuf.width, pixbuf.height,
                pixbuf.rowstride, width, height);
            if (scaled != null)
                return new Gdk.Pixbuf.from_bytes(scaled, Gdk.Colorspace.RGB, false, 8, width, height, width * 3);
        }
        
        return pixbuf.scale_simple(width, height, Gdk.InterpType.HYPER);
    }
    
    // The thumbnails as JPEG files, alpha laid over white, with the pixels of the first (the preview). Null if one
    // cannot be encoded; each must have 8 bit samples and 3 or 4 channels.
    public static EncodedThumbnail[]? encode_all(Gdk.Pixbuf[] thumbnails) {
        EncodedThumbnail[] encoded = new EncodedThumbnail[thumbnails.length];
        for (int ctr = 0; ctr < thumbnails.length; ctr++) {
            Gdk.Pixbuf thumbnail = thumbnails[ctr];
            assert(thumbnail.bits_per_sample == 8 && thumbnail.n_channels >= 3);
            Bytes? pixels = thumbnail.read_pixel_bytes();
            int rowstride = thumbnail.rowstride;
            if (thumbnail.has_alpha) {
                pixels = JpegScaled.strip_alpha(pixels.get_data(), thumbnail.width, thumbnail.height, rowstride);
                rowstride = thumbnail.width * 3;
            }
            if (pixels == null)
                return null;
            
            encoded[ctr] = encode(pixels, thumbnail.width, thumbnail.height, rowstride, ctr == 0);
            if (encoded[ctr] == null)
                return null;
        }
        
        return encoded;
    }
    
    // The thumbnail of 8 bit RGB `pixels`, as the cache keeps it, with its pixels if `keep_pixels`. Null if the encoder
    // fails.
    public static EncodedThumbnail? encode(Bytes pixels, int width, int height, int rowstride, bool keep_pixels) {
        Bytes? encoded = encode_rgb(pixels.get_data(), width, height, rowstride);
        if (encoded == null)
            return null;
        
        return new EncodedThumbnail(width, height, encoded, keep_pixels ? pixels : null, rowstride);
    }
    
    // The JPEG of a thumbnail of 8 bit RGB `pixels`, as the cache encodes every thumbnail. Null if the encoder fails.
    public static Bytes? encode_rgb(uint8[] pixels, int width, int height, int rowstride) {
        return JpegScaled.encode(pixels, width, height, rowstride, QUALITY);
    }
}
