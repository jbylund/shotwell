/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What is made of a JPEG from its bytes: its dimensions and its thumbnails.
public class JpegAnalysis {
    public int width;
    public int height;
    public EncodedThumbnail[] thumbnails;
    
    public JpegAnalysis(int width, int height, EncodedThumbnail[] thumbnails) {
        this.width = width;
        this.height = height;
        this.thumbnails = thumbnails;
    }
}

// The sizes of the thumbnails of a picture of width x height, the largest first. What sizes there are, and
// how a side is rounded, is the business of whoever imports (the application has its own rule).
public delegate void ThumbnailSizeRule(int width, int height, out int[] widths, out int[] heights);

// The part of the analysis of a photo that depends on the bytes of a JPEG only (docs/import-pipeline-design.md, P4).
public class JpegAnalyzer {
    // `orientation` is the EXIF orientation (1 to 8): the thumbnails are of the turned picture, width and height are
    // the file's. Throws IOError.INVALID_DATA for a file that is no JPEG that can be made into RGB.
    public static JpegAnalysis analyze(Bytes jpeg, ThumbnailSizeRule rule, int orientation = 1) throws Error {
        int width, height;
        if (!JpegScaled.dimensions(jpeg.get_data(), out width, out height))
            throw new IOError.INVALID_DATA("not a JPEG");
        
        return new JpegAnalysis(width, height, thumbnails_as(jpeg, width, height, rule, orientation, true));
    }
    
    // The thumbnails of a JPEG for a picture of width x height: the JPEG is the picture (`whole`), or a smaller one
    // that a RAW file embeds. Such a preview gives no thumbnail larger than itself: it throws, so that the RAW file
    // is read instead. Throws as analyze() does.
    public static EncodedThumbnail[] thumbnails_as(Bytes jpeg, int width, int height, ThumbnailSizeRule rule,
        int orientation, bool whole) throws Error {
        bool turned = orientation >= 5 && orientation <= 8;
        int[] widths, heights;
        rule(turned ? height : width, turned ? width : height, out widths, out heights);
        
        Gdk.Pixbuf? picture = ThumbnailMaker.decode_jpeg(jpeg, widths[0], heights[0], orientation);
        if (picture == null)
            throw new IOError.INVALID_DATA("the JPEG cannot be decoded to RGB");
        if (!whole && (picture.width < widths[0] || picture.height < heights[0]))
            throw new IOError.INVALID_DATA("the JPEG is smaller than its thumbnails");
        
        EncodedThumbnail[]? thumbnails = ThumbnailMaker.encode_all(ThumbnailMaker.make(picture, widths, heights));
        if (thumbnails == null)
            throw new IOError.FAILED("the thumbnails cannot be encoded");
        
        return thumbnails;
    }
}
