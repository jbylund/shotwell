/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

#ifndef SHOTWELL_JPEG_SCALED_SHIM_H
#define SHOTWELL_JPEG_SCALED_SHIM_H

/* Decodes a JPEG file with libjpeg(-turbo) at the smallest DCT scale (1, 1/2, 1/4 or 1/8) that
 * still gives at least min_width x min_height pixels. The IDCT, the color conversion and the
 * upsampling then only run on the scaled image, and the full-size image is never built. */

#include <stdio.h>
#include <setjmp.h>
#include <jpeglib.h>
#include <glib.h>

typedef struct {
    struct jpeg_error_mgr pub;
    jmp_buf jump;
} ShotwellJpegError;

static void shotwell_jpeg_error_exit(j_common_ptr cinfo) {
    longjmp(((ShotwellJpegError *) cinfo->err)->jump, 1);
}

static void shotwell_jpeg_output_message(j_common_ptr cinfo) {
    (void) cinfo;
}

/* The decode, from a source that the caller has set up. On an error it jumps back to the setjmp of
 * the caller, which still owns *pixels. */
static GBytes *shotwell_jpeg_decode_body(struct jpeg_decompress_struct *cinfo, ShotwellJpegError *jerr,
    guchar *volatile *pixels, int min_width, int min_height, int *width, int *height, int *rowstride) {
    jpeg_read_header(cinfo, TRUE);

    /* 8-bit samples only; gray is expanded to RGB, CMYK and YCCK make libjpeg fail (caught above) */
    cinfo->out_color_space = JCS_RGB;

    int denom = 1;
    for (int d = 8; d >= 2; d /= 2) {
        if ((int) ((cinfo->image_width + d - 1) / d) >= min_width
            && (int) ((cinfo->image_height + d - 1) / d) >= min_height) {
            denom = d;
            break;
        }
    }
    cinfo->scale_num = 1;
    cinfo->scale_denom = denom;

    jpeg_start_decompress(cinfo);

    int stride = (int) (cinfo->output_width * cinfo->output_components);
    gsize size = (gsize) stride * cinfo->output_height;
    *pixels = g_try_malloc(size);
    if (*pixels == NULL || cinfo->output_components != 3)
        longjmp(jerr->jump, 1);

    while (cinfo->output_scanline < cinfo->output_height) {
        JSAMPROW rows[16];
        JDIMENSION todo = cinfo->output_height - cinfo->output_scanline;
        if (todo > 16)
            todo = 16;
        for (JDIMENSION i = 0; i < todo; i++)
            rows[i] = *pixels + (gsize) (cinfo->output_scanline + i) * stride;
        jpeg_read_scanlines(cinfo, rows, todo);
    }

    *width = (int) cinfo->output_width;
    *height = (int) cinfo->output_height;
    *rowstride = stride;

    jpeg_finish_decompress(cinfo);

    GBytes *bytes = g_bytes_new_take(*pixels, size);
    *pixels = NULL;

    return bytes;
}

/* Returns the 8-bit RGB pixels, rowstride bytes per row, or NULL if the file is not a JPEG that
 * libjpeg can turn into RGB (CMYK, for one): the caller then uses another decoder. */
static inline GBytes *shotwell_jpeg_decode_scaled(const char *path, int min_width, int min_height,
    int *width, int *height, int *rowstride) {
    FILE *file = fopen(path, "rb");
    if (file == NULL)
        return NULL;

    struct jpeg_decompress_struct cinfo;
    ShotwellJpegError jerr;
    guchar *volatile pixels = NULL;

    cinfo.err = jpeg_std_error(&jerr.pub);
    jerr.pub.error_exit = shotwell_jpeg_error_exit;
    jerr.pub.output_message = shotwell_jpeg_output_message;
    if (setjmp(jerr.jump)) {
        jpeg_destroy_decompress(&cinfo);
        fclose(file);
        g_free(pixels);

        return NULL;
    }

    jpeg_create_decompress(&cinfo);
    jpeg_stdio_src(&cinfo, file);
    GBytes *bytes = shotwell_jpeg_decode_body(&cinfo, &jerr, &pixels, min_width, min_height, width,
        height, rowstride);
    jpeg_destroy_decompress(&cinfo);
    fclose(file);

    return bytes;
}

/* The same for a JPEG in memory (the thumbnail that is embedded in a RAW file, for one). */
static inline GBytes *shotwell_jpeg_decode_scaled_mem(const guchar *data, gsize size, int min_width,
    int min_height, int *width, int *height, int *rowstride) {
    if (data == NULL || size == 0)
        return NULL;

    struct jpeg_decompress_struct cinfo;
    ShotwellJpegError jerr;
    guchar *volatile pixels = NULL;

    cinfo.err = jpeg_std_error(&jerr.pub);
    jerr.pub.error_exit = shotwell_jpeg_error_exit;
    jerr.pub.output_message = shotwell_jpeg_output_message;
    if (setjmp(jerr.jump)) {
        jpeg_destroy_decompress(&cinfo);
        g_free(pixels);

        return NULL;
    }

    jpeg_create_decompress(&cinfo);
    jpeg_mem_src(&cinfo, data, size);
    GBytes *bytes = shotwell_jpeg_decode_body(&cinfo, &jerr, &pixels, min_width, min_height, width,
        height, rowstride);
    jpeg_destroy_decompress(&cinfo);

    return bytes;
}

#endif
