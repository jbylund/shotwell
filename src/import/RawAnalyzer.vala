/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The analysis of a RAW file from its bytes: the size of the image from libraw, the metadata from exiv2, the
// row of the library as for any photo (PhotoAnalyzer.describe()), and the thumbnails from the JPEG that the
// camera embeds in the file, made as the thumbnails of a JPEG are (ThumbnailMaker) and not by decoding it to a
// pixbuf and scaling that.
public class RawAnalyzer {
    // Never throws, as PhotoAnalyzer.analyze(). A file that libraw cannot open is UNSUPPORTED_FORMAT, as for the
    // sniffer; one that it opens and cannot read the sizes of is a DECODE_ERROR.
    //
    // NOTE: This method is thread-safe.
    public static PhotoAnalysis analyze(FileFacts facts, ImportID import_id, bool with_thumbnails = true) {
        PhotoAnalysis analysis = new PhotoAnalysis();
        
        GRaw.Processor processor = new GRaw.Processor();
        processor.output_params->user_flip = GRaw.Flip.NONE;
        try {
            processor.open_buffer(facts.contents.get_data());
            processor.adjust_sizes_info_only();
        } catch (GRaw.Exception err) {
            analysis.result = (err is GRaw.Exception.UNSUPPORTED_FILE) ? ImportResult.UNSUPPORTED_FORMAT
                : ImportResult.DECODE_ERROR;
            
            return analysis;
        }
        
        Dimensions dim = Dimensions(processor.get_sizes().iwidth, processor.get_sizes().iheight);
        
        PhotoMetadata? metadata = new PhotoMetadata();
        try {
            metadata.read_from_buffer(facts.contents.get_data());
        } catch (Error err) {
            // ignored: the sniffer ignores it too
            metadata = null;
        }
        
        PhotoAnalyzer.describe(analysis, facts, import_id, metadata, dim, PhotoFileFormat.RAW);
        
        // the thumbnails are of the embedded JPEG; any other kind of preview, or none, is left to the old way
        if (!with_thumbnails)
            return analysis;
        
        try {
            processor.unpack_thumb();
            unowned LibRaw.Thumbnail thumbnail = processor.get_thumbnail();
            if (thumbnail.tformat == LibRaw.ThumbnailFormat.JPEG && thumbnail.thumb.length > 0) {
                Bytes preview = new Bytes(thumbnail.thumb);
                int[] widths, heights;
                int orientation = (int) analysis.row.orientation;
                bool turned = orientation >= 5;
                PhotoAnalyzer.thumbnail_sizes(turned ? dim.height : dim.width, turned ? dim.width : dim.height,
                    out widths, out heights);
                
                EncodedThumbnail[]? thumbnails = ThumbnailMaker.from_jpeg(preview, widths, heights, orientation);
                if (thumbnails != null) {
                    analysis.thumbnails = thumbnails;
                    analysis.reads_bytes = true;
                }
            }
        } catch (Error err) {
            debug("No thumbnail of %s from its bytes: %s", facts.path, err.message);
        }
        
        return analysis;
    }
}
