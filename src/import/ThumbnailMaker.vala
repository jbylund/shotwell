/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// One thumbnail, as the JPEG that is written to the thumbnail cache.
public class EncodedThumbnail {
    public int width;
    public int height;
    public Bytes jpeg;
    
    public EncodedThumbnail(int width, int height, Bytes jpeg) {
        this.width = width;
        this.height = height;
        this.jpeg = jpeg;
    }
}

// The thumbnails of a JPEG, from the bytes of the file (docs/import-pipeline-design.md, P5): one decode at
// the smallest DCT scale that has the pixels of the largest thumbnail, and then each thumbnail by an area
// average of the one before it, encoded as it is made. Nothing here knows about the library or about
// Gdk: it takes the file and the sizes and gives JPEGs, so that it can be tested alone and used by
// everything that makes thumbnails.
//
// What the thumbnails look like is what docs/jpeg-thumbnail-findings.md measured: the encode is
// quality 90 with every colour component at full resolution, as the thumbnails of the application always
// were.
public class ThumbnailMaker {
    public const int QUALITY = 90;
    
    // The thumbnails of the JPEG `jpeg`, one for each of the sizes given (widths and heights of the same
    // length, the largest first; each is made from the one before). Null if the file is not a JPEG that
    // libjpeg can turn into RGB, or if a size is larger than the image it would be made from: the caller
    // then uses another way.
    public static EncodedThumbnail[]? from_jpeg(Bytes jpeg, int[] widths, int[] heights) {
        assert(widths.length == heights.length && widths.length > 0);
        
        int width, height, rowstride;
        Bytes? decoded = JpegScaled.decode_mem(jpeg.get_data(), widths[0], heights[0], out width,
            out height, out rowstride);
        if (decoded == null)
            return null;
        
        EncodedThumbnail[] result = new EncodedThumbnail[widths.length];
        Bytes pixels = decoded;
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
            
            Bytes? encoded = JpegScaled.encode(pixels.get_data(), width, height, rowstride, QUALITY);
            if (encoded == null)
                return null;
            
            result[ctr] = new EncodedThumbnail(width, height, encoded);
        }
        
        return result;
    }
}
