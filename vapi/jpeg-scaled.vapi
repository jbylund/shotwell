/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

[CCode (cheader_filename = "jpeg-scaled-shim.h")]
namespace JpegScaled {
    // The RGB pixels of a JPEG file, decoded at the smallest DCT scale (1, 1/2, 1/4 or 1/8) that
    // keeps at least min_width x min_height pixels; null if libjpeg cannot decode the file to RGB.
    [CCode (cname = "shotwell_jpeg_decode_scaled")]
    public GLib.Bytes? decode (string path, int min_width, int min_height, out int width,
        out int height, out int rowstride);
    
    // The same for a JPEG that is in memory.
    [CCode (cname = "shotwell_jpeg_decode_scaled_mem")]
    public GLib.Bytes? decode_mem ([CCode (array_length_type = "gsize")] uint8[] data, int min_width,
        int min_height, out int width, out int height, out int rowstride);

    // The RGB pixels (8 bit, 3 channels) as a JPEG in memory; null if libjpeg cannot encode them.
    [CCode (cname = "shotwell_jpeg_encode")]
    public GLib.Bytes? encode ([CCode (array_length = false)] uint8[] pixels, int width, int height,
        int rowstride, int quality);

    // The 8 bit RGB pixels scaled down to dw x dh by averaging the area each destination pixel covers; null if
    // that is not a reduction. The result has the rowstride dw * 3.
    [CCode (cname = "shotwell_scale_area")]
    public GLib.Bytes? scale_area ([CCode (array_length = false)] uint8[] pixels, int width, int height,
        int rowstride, int dest_width, int dest_height);

    // The dimensions of a JPEG in memory from its header, without decoding it; false if it is not a JPEG.
    [CCode (cname = "shotwell_jpeg_dimensions")]
    public bool dimensions ([CCode (array_length_type = "gsize")] uint8[] data, out int width, out int height);

    // The 8 bit RGB pixels turned to an EXIF orientation (1 to 8); null for any other value. The result has
    // the rowstride out_width * 3, and the dimensions are swapped for the orientations 5 to 8.
    [CCode (cname = "shotwell_rotate_rgb")]
    public GLib.Bytes? rotate ([CCode (array_length = false)] uint8[] pixels, int width, int height,
        int rowstride, int orientation, out int out_width, out int out_height);

    // The 8 bit RGB of 8 bit RGBA pixels (not premultiplied) laid over white; the result has the rowstride width * 3.
    [CCode (cname = "shotwell_strip_alpha")]
    public GLib.Bytes? strip_alpha ([CCode (array_length = false)] uint8[] pixels, int width, int height,
        int rowstride);
}
