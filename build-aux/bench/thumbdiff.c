// thumbdiff A B : "width height width height mean_abs_diff max_abs_diff" of two thumbnails (0 to 255, per colour channel).
// A JPEG is read by libjpeg; any other format (the PNG, TIFF and BMP thumbnails of photos in those formats) by
// gdk-pixbuf, its colour channels only.
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <setjmp.h>
#include <jpeglib.h>
typedef struct { struct jpeg_error_mgr pub; jmp_buf j; } JE;
static void ex(j_common_ptr c) { longjmp(((JE *) c->err)->j, 1); }
static unsigned char *load(const char *path, int *w, int *h) {
    struct jpeg_decompress_struct c; JE je; FILE *f = fopen(path, "rb"); unsigned char *px;
    if (!f) return NULL;
    c.err = jpeg_std_error(&je.pub); je.pub.error_exit = ex;
    if (setjmp(je.j)) { fclose(f); return NULL; }
    jpeg_create_decompress(&c); jpeg_stdio_src(&c, f); jpeg_read_header(&c, TRUE); c.out_color_space = JCS_RGB;
    jpeg_start_decompress(&c); *w = c.output_width; *h = c.output_height;
    px = malloc((size_t) *w * *h * 3);
    while (c.output_scanline < c.output_height) { unsigned char *row = px + (size_t) c.output_scanline * *w * 3; jpeg_read_scanlines(&c, &row, 1); }
    jpeg_finish_decompress(&c); jpeg_destroy_decompress(&c); fclose(f);
    return px;
}
static unsigned char *load_other(const char *path, int *w, int *h) {
    GdkPixbuf *p = gdk_pixbuf_new_from_file(path, NULL);
    if (!p || gdk_pixbuf_get_bits_per_sample(p) != 8 || gdk_pixbuf_get_n_channels(p) < 3) return NULL;
    int n = gdk_pixbuf_get_n_channels(p), stride = gdk_pixbuf_get_rowstride(p);
    const unsigned char *src = gdk_pixbuf_read_pixels(p);
    *w = gdk_pixbuf_get_width(p); *h = gdk_pixbuf_get_height(p);
    unsigned char *px = malloc((size_t) *w * *h * 3);
    for (int y = 0; y < *h; y++)
        for (int x = 0; x < *w; x++) memcpy(px + ((size_t) y * *w + x) * 3, src + (size_t) y * stride + (size_t) x * n, 3);
    g_object_unref(p);
    return px;
}
static int is_jpeg(const char *path) {
    const char *dot = strrchr(path, '.');
    return dot && (strcmp(dot, ".jpg") == 0 || strcmp(dot, ".jpeg") == 0);
}
static unsigned char *load_any(const char *path, int *w, int *h) {
    return is_jpeg(path) ? load(path, w, h) : load_other(path, w, h);
}
int main(int argc, char **argv) {
    int aw, ah, bw, bh; unsigned char *a = load_any(argv[1], &aw, &ah), *b = load_any(argv[2], &bw, &bh);
    if (!a || !b) { printf("unreadable\n"); return 1; }
    if (aw != bw || ah != bh) { printf("%d %d %d %d size differs\n", aw, ah, bw, bh); return 0; }
    double total = 0; int max = 0; size_t n = (size_t) aw * ah * 3;
    for (size_t i = 0; i < n; i++) { int d = abs(a[i] - b[i]); total += d; if (d > max) max = d; }
    printf("%d %d %d %d %.3f %d\n", aw, ah, bw, bh, total / n, max);
    return 0;
}
