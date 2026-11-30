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
}
