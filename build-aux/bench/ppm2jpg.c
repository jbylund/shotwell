// SPDX-FileCopyrightText: 2026 Shotwell contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// ppm2jpg QUALITY OUT.JPG < IN.PPM: an 8-bit binary PPM (P6, as dcraw_emu -Z - writes it) as a baseline JPEG file.
// corpus.py raw-sets uses it for the developed JPEG of a sample that the scenes set has none of; the bench image has
// libjpeg but no encoder tool. Build: gcc -O2 -o ppm2jpg ppm2jpg.c -ljpeg
#include <stdio.h>
#include <stdlib.h>
#include <jpeglib.h>

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: ppm2jpg QUALITY OUT.JPG < IN.PPM\n");
        return 2;
    }
    int w, h, maxval;
    if (scanf("P6 %d %d %d", &w, &h, &maxval) != 3 || maxval != 255 || getchar() == EOF) {
        fprintf(stderr, "ppm2jpg: the input is not an 8-bit P6 PPM\n");
        return 1;
    }
    size_t row_bytes = (size_t) w * 3;
    unsigned char *row = malloc(row_bytes);
    FILE *out = fopen(argv[2], "wb");
    if (row == NULL || out == NULL) {
        perror("ppm2jpg");
        return 1;
    }
    struct jpeg_compress_struct c;
    struct jpeg_error_mgr err;
    c.err = jpeg_std_error(&err);
    jpeg_create_compress(&c);
    jpeg_stdio_dest(&c, out);
    c.image_width = w;
    c.image_height = h;
    c.input_components = 3;
    c.in_color_space = JCS_RGB;
    jpeg_set_defaults(&c);
    jpeg_set_quality(&c, atoi(argv[1]), TRUE);
    jpeg_start_compress(&c, TRUE);
    while (c.next_scanline < c.image_height) {
        if (fread(row, 1, row_bytes, stdin) != row_bytes) {
            fprintf(stderr, "ppm2jpg: the input ends at row %u of %d\n", c.next_scanline, h);
            return 1;
        }
        JSAMPROW r = row;
        jpeg_write_scanlines(&c, &r, 1);
    }
    jpeg_finish_compress(&c);
    jpeg_destroy_compress(&c);
    if (fclose(out) != 0) {
        perror("ppm2jpg");
        return 1;
    }
    free(row);
    return 0;
}
