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
#include <stdlib.h>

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

/* Encodes 8 bit RGB pixels (3 channels, rowstride bytes per row) as a baseline JPEG in memory. Returns NULL
 * if libjpeg cannot do it. Used for the thumbnails, which are written by the import workers, and for every JPEG
 * file that Shotwell writes (JfifWriter). */
static inline GBytes *shotwell_jpeg_encode(const guchar *pixels, int width, int height, int rowstride,
    int quality) {
    struct jpeg_compress_struct cinfo;
    ShotwellJpegError jerr;
    guchar *volatile buffer = NULL;
    unsigned long size = 0;

    if (pixels == NULL || width <= 0 || height <= 0)
        return NULL;

    cinfo.err = jpeg_std_error(&jerr.pub);
    jerr.pub.error_exit = shotwell_jpeg_error_exit;
    jerr.pub.output_message = shotwell_jpeg_output_message;
    if (setjmp(jerr.jump)) {
        jpeg_destroy_compress(&cinfo);
        free(buffer);

        return NULL;
    }

    jpeg_create_compress(&cinfo);
    jpeg_mem_dest(&cinfo, (unsigned char **) &buffer, &size);
    cinfo.image_width = width;
    cinfo.image_height = height;
    cinfo.input_components = 3;
    cinfo.in_color_space = JCS_RGB;
    jpeg_set_defaults(&cinfo);
    jpeg_set_quality(&cinfo, quality, TRUE);
    /* every colour component at full resolution (4:4:4), as the thumbnails have always been */
    cinfo.comp_info[0].h_samp_factor = 1;
    cinfo.comp_info[0].v_samp_factor = 1;
    jpeg_start_compress(&cinfo, TRUE);
    while (cinfo.next_scanline < cinfo.image_height) {
        JSAMPROW row = (JSAMPROW) (pixels + (gsize) cinfo.next_scanline * rowstride);
        jpeg_write_scanlines(&cinfo, &row, 1);
    }
    jpeg_finish_compress(&cinfo);
    jpeg_destroy_compress(&cinfo);

    return g_bytes_new_with_free_func(buffer, size, (GDestroyNotify) free, buffer);
}

/* Scales 8 bit RGB pixels down to dw x dh by averaging the area of the source that each destination pixel covers
 * (a box filter with fractional coverage, the "hyper" kind of downscale; no upscaling). The vertical pass comes first,
 * along whole rows, which is what the compiler can vectorize; the horizontal pass is then done on the rows that are
 * left. Returns dw * dh * 3 bytes (rowstride dw * 3), or NULL if a dimension is not a reduction. */
static inline GBytes *shotwell_scale_area(const guchar *src, int sw, int sh, int srcstride, int dw, int dh) {
    if (src == NULL || dw <= 0 || dh <= 0 || dw > sw || dh > sh)
        return NULL;

    const double xs = (double) sw / dw, ys = (double) sh / dh;
    const int row_samples = sw * 3;
    float *tmp = g_try_malloc((gsize) dh * row_samples * sizeof(float));
    guchar *dst = g_try_malloc((gsize) dw * dh * 3);
    int max_taps_y = (int) ys + 3, max_taps_x = (int) xs + 3;
    float *wy = g_try_malloc(sizeof(float) * (max_taps_y + max_taps_x));
    if (tmp == NULL || dst == NULL || wy == NULL) {
        g_free(tmp); g_free(dst); g_free(wy);

        return NULL;
    }
    float *wx = wy + max_taps_y;

    /* vertical pass: each destination row is a weighted sum of whole source rows */
    for (int y = 0; y < dh; y++) {
        const double a = y * ys, b = a + ys;
        int j0 = (int) a, j1 = (int) b;
        if (j1 >= sh)
            j1 = sh - 1;
        double total = 0;
        for (int j = j0; j <= j1; j++) {
            const double lo = j > a ? j : a, hi = j + 1 < b ? j + 1 : b;
            const double w = hi > lo ? hi - lo : 0;
            wy[j - j0] = (float) w;
            total += w;
        }
        const float norm = (float) (1.0 / total);
        float *out = tmp + (gsize) y * row_samples;
        for (int x = 0; x < row_samples; x++)
            out[x] = 0;
        for (int j = j0; j <= j1; j++) {
            const guchar *in = src + (gsize) j * srcstride;
            const float w = wy[j - j0] * norm;
            for (int x = 0; x < row_samples; x++)
                out[x] += w * in[x];
        }
    }

    /* horizontal pass, on the dh rows that are left */
    for (int x = 0; x < dw; x++) {
        /* the weights of this column are the same in every row, so they are worked out once, outside the rows */
        const double a = x * xs, b = a + xs;
        int i0 = (int) a, i1 = (int) b;
        if (i1 >= sw)
            i1 = sw - 1;
        double total = 0;
        for (int i = i0; i <= i1; i++) {
            const double lo = i > a ? i : a, hi = i + 1 < b ? i + 1 : b;
            const double w = hi > lo ? hi - lo : 0;
            wx[i - i0] = (float) w;
            total += w;
        }
        const float norm = (float) (1.0 / total);
        for (int i = i0; i <= i1; i++)
            wx[i - i0] *= norm;
        for (int y = 0; y < dh; y++) {
            const float *in = tmp + (gsize) y * row_samples;
            float r = 0, g = 0, bl = 0;
            for (int i = i0; i <= i1; i++) {
                const float w = wx[i - i0];
                r += w * in[i * 3]; g += w * in[i * 3 + 1]; bl += w * in[i * 3 + 2];
            }
            guchar *o = dst + ((gsize) y * dw + x) * 3;
            o[0] = (guchar) (r + 0.5f); o[1] = (guchar) (g + 0.5f); o[2] = (guchar) (bl + 0.5f);
        }
    }

    g_free(tmp);
    g_free(wy);

    return g_bytes_new_take(dst, (gsize) dw * dh * 3);
}

/* The dimensions of a JPEG in memory, from its header; no pixel is decoded. FALSE if it is not a JPEG. */
static inline gboolean shotwell_jpeg_dimensions(const guchar *data, gsize size, int *width, int *height) {
    struct jpeg_decompress_struct cinfo;
    ShotwellJpegError jerr;

    if (data == NULL || size == 0)
        return FALSE;

    cinfo.err = jpeg_std_error(&jerr.pub);
    jerr.pub.error_exit = shotwell_jpeg_error_exit;
    jerr.pub.output_message = shotwell_jpeg_output_message;
    if (setjmp(jerr.jump)) {
        jpeg_destroy_decompress(&cinfo);

        return FALSE;
    }

    jpeg_create_decompress(&cinfo);
    jpeg_mem_src(&cinfo, data, size);
    jpeg_read_header(&cinfo, TRUE);
    *width = (int) cinfo.image_width;
    *height = (int) cinfo.image_height;
    jpeg_destroy_decompress(&cinfo);

    return TRUE;
}

/* The 8 bit RGB pixels turned to an EXIF orientation (1 to 8, the way Orientation.rotate_pixbuf() has them: 2 mirror,
 * 3 upside down, 4 flipped, 5 transposed, 6 clockwise, 7 transversed, 8 counterclockwise). Returns the new pixels
 * with the rowstride of the new width * 3; the new dimensions are in out_width and out_height (swapped for 5 to 8).
 * NULL for an orientation that is not 1 to 8. */
static inline GBytes *shotwell_rotate_rgb(const guchar *src, int sw, int sh, int srcstride, int orientation,
    int *out_width, int *out_height) {
    if (src == NULL || sw <= 0 || sh <= 0 || orientation < 1 || orientation > 8)
        return NULL;

    const int swap = orientation >= 5;
    const int dw = swap ? sh : sw, dh = swap ? sw : sh;
    guchar *dst = g_try_malloc((gsize) dw * dh * 3);
    if (dst == NULL)
        return NULL;

    for (int y = 0; y < sh; y++) {
        const guchar *row = src + (gsize) y * srcstride;
        for (int x = 0; x < sw; x++) {
            int dx, dy;
            switch (orientation) {
                case 2: dx = sw - 1 - x; dy = y; break;
                case 3: dx = sw - 1 - x; dy = sh - 1 - y; break;
                case 4: dx = x; dy = sh - 1 - y; break;
                case 5: dx = y; dy = x; break;
                case 6: dx = sh - 1 - y; dy = x; break;
                case 7: dx = sh - 1 - y; dy = sw - 1 - x; break;
                case 8: dx = y; dy = sw - 1 - x; break;
                default: dx = x; dy = y; break;
            }
            guchar *d = dst + ((gsize) dy * dw + dx) * 3;
            const guchar *p = row + (gsize) x * 3;
            d[0] = p[0]; d[1] = p[1]; d[2] = p[2];
        }
    }
    *out_width = dw;
    *out_height = dh;

    return g_bytes_new_take(dst, (gsize) dw * dh * 3);
}

/* The 8 bit RGB of 8 bit RGBA pixels (not premultiplied) laid over white, as the encoder of the thumbnails of the
 * application always flattened them: w * h * 3 bytes, rowstride w * 3. */
static inline GBytes *shotwell_strip_alpha(const guchar *src, int w, int h, int srcstride) {
    if (src == NULL || w <= 0 || h <= 0)
        return NULL;

    guchar *dst = g_try_malloc((gsize) w * h * 3);
    if (dst == NULL)
        return NULL;

    for (int y = 0; y < h; y++) {
        const guchar *in = src + (gsize) y * srcstride;
        guchar *out = dst + (gsize) y * w * 3;
        for (int x = 0; x < w; x++, in += 4, out += 3) {
            const unsigned a = in[3];
            out[0] = (in[0] * a + 255 * (255 - a) + 127) / 255;
            out[1] = (in[1] * a + 255 * (255 - a) + 127) / 255;
            out[2] = (in[2] * a + 255 * (255 - a) + 127) / 255;
        }
    }

    return g_bytes_new_take(dst, (gsize) w * h * 3);
}

#endif
