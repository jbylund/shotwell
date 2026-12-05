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

// The part of the analysis of a photo that is a function of the bytes of a JPEG and nothing else
// (docs/import-pipeline-design.md, P4). The application's analyzer adds what comes from the metadata, and
// the orientation, around it.
public class JpegAnalyzer {
    // `orientation` is the EXIF orientation (1 to 8) the picture is shown in: the thumbnails are of the picture
    // turned, and the rule gets its dimensions turned, but width and height of the analysis are those of the
    // file. Throws IOError.INVALID_DATA for what is not a JPEG that can be made into RGB thumbnails.
    public static JpegAnalysis analyze(Bytes jpeg, ThumbnailSizeRule rule, int orientation = 1) throws Error {
        int width, height;
        if (!JpegScaled.dimensions(jpeg.get_data(), out width, out height))
            throw new IOError.INVALID_DATA("not a JPEG");
        
        return new JpegAnalysis(width, height, thumbnails_as(jpeg, width, height, rule, orientation));
    }
    
    // The thumbnails of the JPEG `jpeg` that stand for a picture of width x height (as in its file, not turned):
    // the JPEG itself, or one that a RAW file embeds, sized by the RAW image. Throws as analyze() does.
    public static EncodedThumbnail[] thumbnails_as(Bytes jpeg, int width, int height, ThumbnailSizeRule rule,
        int orientation = 1) throws Error {
        bool turned = orientation >= 5 && orientation <= 8;
        int[] widths, heights;
        rule(turned ? height : width, turned ? width : height, out widths, out heights);
        
        EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(jpeg, widths, heights, orientation);
        if (thumbnails == null)
            throw new IOError.INVALID_DATA("the JPEG cannot be decoded to RGB or is smaller than its thumbnails");
        
        return thumbnails;
    }
}
