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

// The thumbnails of a JPEG, from its bytes (docs/import-pipeline-design.md, P5): one decode at the smallest DCT scale
// that has the pixels of the largest thumbnail, then each thumbnail by an area average of the one before it. Nothing
// here knows about the library or Gdk. Quality 90 with every colour component at full resolution, as docs/jpeg-
// thumbnail-findings.md measured; the thumbnail cache encodes here too (encode_rgb()).
public class ThumbnailMaker {
    public const int QUALITY = 90;
    
    // The thumbnails of `jpeg`, one for each size given (the largest first; each is made from the one before). Null if
    // the file is not a JPEG that libjpeg can turn into RGB, or if a size is larger than the image it is made from: the
    // caller then uses another way. orientation is the EXIF orientation (1 to 8); the sizes are of the picture as
    // shown, so for 5 to 8 of the decoded picture turned.
    public static EncodedThumbnail[]? from_jpeg(Bytes jpeg, int[] widths, int[] heights, int orientation = 1) {
        assert(widths.length == heights.length && widths.length > 0);
        if (orientation < 1 || orientation > 8)
            return null;
        
        bool turned = orientation >= 5;
        int width, height, rowstride;
        Bytes? decoded = JpegScaled.decode_mem(jpeg.get_data(), turned ? heights[0] : widths[0],
            turned ? widths[0] : heights[0], out width, out height, out rowstride);
        if (decoded == null)
            return null;
        
        Bytes pixels = decoded;
        if (orientation != 1) {
            // the decode is at the DCT scale of the first thumbnail, so this turns the fewest pixels
            Bytes? rotated = JpegScaled.rotate(pixels.get_data(), width, height, rowstride, orientation,
                out width, out height);
            if (rotated == null)
                return null;
            
            pixels = rotated;
            rowstride = width * 3;
        }
        
        EncodedThumbnail[] result = new EncodedThumbnail[widths.length];
        for (int ctr = 0; ctr < widths.length; ctr++) {
            if (widths[ctr] > width || heights[ctr] > height)
                return null;
            
            if (widths[ctr] != width || heights[ctr] != height) {
                Bytes? scaled = JpegScaled.scale_area(pixels.get_data(), width, height, rowstride,
                    widths[ctr], heights[ctr]);
                if (scaled == null)
                    return null;
                
                pixels = scaled;
                width = widths[ctr];
                height = heights[ctr];
                rowstride = width * 3;
            }
            
            result[ctr] = encode(pixels, width, height, rowstride, ctr == 0);
            if (result[ctr] == null)
                return null;
        }
        
        return result;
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
