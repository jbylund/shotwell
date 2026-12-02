// thumbdiff A.jpg B.jpg : "width height width height mean_abs_diff max_abs_diff" of two thumbnails (0 to 255, per colour channel)
#include <stdio.h>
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
int main(int argc, char **argv) {
    int aw, ah, bw, bh; unsigned char *a = load(argv[1], &aw, &ah), *b = load(argv[2], &bw, &bh);
    if (!a || !b) { printf("unreadable\n"); return 1; }
    if (aw != bw || ah != bh) { printf("%d %d %d %d size differs\n", aw, ah, bw, bh); return 0; }
    double total = 0; int max = 0; size_t n = (size_t) aw * ah * 3;
    for (size_t i = 0; i < n; i++) { int d = abs(a[i] - b[i]); total += d; if (d > max) max = d; }
    printf("%d %d %d %d %.3f %d\n", aw, ah, bw, bh, total / n, max);
    return 0;
}
