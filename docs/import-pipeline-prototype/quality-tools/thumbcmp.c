// thumbcmp stats PAIRS.tsv  : per pair "name size appdims protodims mean p95 p99 max psnr pct_over8"  (tab separated, to stdout)
// thumbcmp diff A B OUT.jpg GAIN : the absolute difference of two thumbnails, times GAIN, as a JPEG
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <setjmp.h>
#include <jpeglib.h>
typedef struct { struct jpeg_error_mgr pub; jmp_buf j; } JE;
static void ex(j_common_ptr c) { longjmp(((JE *) c->err)->j, 1); }
static unsigned char *load(const char *path, int *w, int *h) {
    FILE *f = fopen(path, "rb"); if (!f) return NULL;
    struct jpeg_decompress_struct c; JE je; unsigned char *volatile px = NULL;
    c.err = jpeg_std_error(&je.pub); je.pub.error_exit = ex;
    if (setjmp(je.j)) { jpeg_destroy_decompress(&c); fclose(f); free(px); return NULL; }
    jpeg_create_decompress(&c); jpeg_stdio_src(&c, f); jpeg_read_header(&c, TRUE); c.out_color_space = JCS_RGB;
    jpeg_start_decompress(&c); *w = c.output_width; *h = c.output_height;
    px = malloc((size_t) *w * *h * 3);
    while (c.output_scanline < c.output_height) { JSAMPROW r = px + (size_t) c.output_scanline * *w * 3; jpeg_read_scanlines(&c, &r, 1); }
    jpeg_finish_decompress(&c); jpeg_destroy_decompress(&c); fclose(f); return px;
}
static void write_jpeg(const char *path, const unsigned char *px, int w, int h, int q) {
    struct jpeg_compress_struct c; struct jpeg_error_mgr er; FILE *o = fopen(path, "wb"); c.err = jpeg_std_error(&er);
    jpeg_create_compress(&c); jpeg_stdio_dest(&c, o); c.image_width = w; c.image_height = h; c.input_components = 3; c.in_color_space = JCS_RGB;
    jpeg_set_defaults(&c); jpeg_set_quality(&c, q, TRUE); jpeg_start_compress(&c, TRUE);
    while (c.next_scanline < c.image_height) { JSAMPROW r = (JSAMPROW) (px + (size_t) c.next_scanline * w * 3); jpeg_write_scanlines(&c, &r, 1); }
    jpeg_finish_compress(&c); jpeg_destroy_compress(&c); fclose(o);
}
// area averaging with fractional coverage, in floats (the reference: from the full size image)
static unsigned char *resize_area(const unsigned char *src, int sw, int sh, int dw, int dh) {
    float *tmp = malloc(sizeof(float) * (size_t) dw * sh * 3); unsigned char *dst = malloc((size_t) dw * dh * 3);
    double xs = (double) sw / dw, ys = (double) sh / dh;
    for (int x = 0; x < dw; x++) { double a = x * xs, b = a + xs; int i0 = (int) a, i1 = (int) b; if (i1 >= sw) i1 = sw - 1;
        for (int y = 0; y < sh; y++) { const unsigned char *row = src + (size_t) y * sw * 3; float acc[3] = {0, 0, 0}; double ws = 0;
            for (int i = i0; i <= i1; i++) { double lo = i > a ? i : a, hi = i + 1 < b ? i + 1 : b, wg = hi - lo; if (wg <= 0) continue;
                acc[0] += wg * row[i*3]; acc[1] += wg * row[i*3+1]; acc[2] += wg * row[i*3+2]; ws += wg; }
            float *o = tmp + ((size_t) y * dw + x) * 3; o[0] = acc[0]/ws; o[1] = acc[1]/ws; o[2] = acc[2]/ws; } }
    for (int y = 0; y < dh; y++) { double a = y * ys, b = a + ys; int j0 = (int) a, j1 = (int) b; if (j1 >= sh) j1 = sh - 1;
        for (int x = 0; x < dw; x++) { float acc[3] = {0, 0, 0}; double ws = 0;
            for (int j = j0; j <= j1; j++) { double lo = j > a ? j : a, hi = j + 1 < b ? j + 1 : b, wg = hi - lo; if (wg <= 0) continue;
                const float *p = tmp + ((size_t) j * dw + x) * 3; acc[0] += wg*p[0]; acc[1] += wg*p[1]; acc[2] += wg*p[2]; ws += wg; }
            unsigned char *o = dst + ((size_t) y * dw + x) * 3; o[0] = acc[0]/ws + 0.5; o[1] = acc[1]/ws + 0.5; o[2] = acc[2]/ws + 0.5; } }
    free(tmp); return dst;
}
static void stats_line(const char *tag, const unsigned char *a, int aw, int ah, const unsigned char *b, int bw, int bh) {
    int w = aw < bw ? aw : bw, h = ah < bh ? ah : bh; long hist[256] = {0}; double se = 0; long n = (long) w * h;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) for (int k = 0; k < 3; k++) {
        int d = abs((int) a[((size_t) y*aw+x)*3+k] - (int) b[((size_t) y*bw+x)*3+k]); hist[d]++; se += (double) d*d; }
    long tot = n * 3, acc = 0; double sum = 0; int p95 = -1, p99 = -1, mxd = 0;
    for (int d = 0; d < 256; d++) { sum += (double) d*hist[d]; acc += hist[d]; if (p95 < 0 && acc >= 0.95*tot) p95 = d; if (p99 < 0 && acc >= 0.99*tot) p99 = d; if (hist[d]) mxd = d; }
    double mse = se / tot; printf("	%s	%.3f	%d	%d	%d	%.2f", tag, sum / tot, p95, p99, mxd, mse > 0 ? 10*log10(255.0*255/mse) : 99);
}
int main(int argc, char **argv) {
    if (!strcmp(argv[1], "ppm2jpg")) {   // IN.ppm OUT.jpg QUALITY
        FILE *f = fopen(argv[2], "rb"); int w, h, mx; if (fscanf(f, "P6 %d %d %d", &w, &h, &mx) != 3) return 1; fgetc(f);
        unsigned char *px = malloc((size_t) w * h * 3); if (fread(px, 1, (size_t) w * h * 3, f) != (size_t) w * h * 3) return 1;
        write_jpeg(argv[3], px, w, h, atoi(argv[4])); return 0; }
    if (!strcmp(argv[1], "ref")) {       // SOURCE.jpg SIZE APP_THUMB PROTO_THUMB REF_OUT.jpg : stats of each against the reference
        int sw, sh; unsigned char *src = load(argv[2], &sw, &sh); int size = atoi(argv[3]); if (!src) return 1;
        int dw = sw >= sh ? size : (int) ((double) sw * size / sh + 0.5), dh = sw >= sh ? (int) ((double) sh * size / sw + 0.5) : size;
        unsigned char *ref = resize_area(src, sw, sh, dw, dh); write_jpeg(argv[6], ref, dw, dh, 95);
        int aw, ah, bw, bh; unsigned char *a = load(argv[4], &aw, &ah), *b = load(argv[5], &bw, &bh); if (!a || !b) return 1;
        printf("%dx%d	%dx%d	%dx%d", sw, sh, dw, dh, aw, ah); printf("	%dx%d", bw, bh);
        stats_line("app_vs_ref", a, aw, ah, ref, dw, dh); stats_line("proto_vs_ref", b, bw, bh, ref, dw, dh); stats_line("app_vs_proto", a, aw, ah, b, bw, bh);
        { char tmp[4096]; snprintf(tmp, sizeof tmp, "%s.q90.jpg", argv[6]); write_jpeg(tmp, ref, dw, dh, 90); int qw, qh; unsigned char *q = load(tmp, &qw, &qh);
          if (q) stats_line("jpeg90_vs_ref", q, qw, qh, ref, dw, dh); remove(tmp); }
        printf("\n"); return 0; }
    if (!strcmp(argv[1], "diff")) {
        int aw, ah, bw, bh; unsigned char *a = load(argv[2], &aw, &ah), *b = load(argv[3], &bw, &bh); if (!a || !b) return 1;
        int w = aw < bw ? aw : bw, h = ah < bh ? ah : bh; double gain = atof(argv[5]);
        unsigned char *d = malloc((size_t) w * h * 3);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) for (int k = 0; k < 3; k++) {
            int v = abs((int) a[((size_t) y * aw + x) * 3 + k] - (int) b[((size_t) y * bw + x) * 3 + k]) * gain; d[((size_t) y * w + x) * 3 + k] = v > 255 ? 255 : v; }
        struct jpeg_compress_struct c; struct jpeg_error_mgr er; FILE *o = fopen(argv[4], "wb"); c.err = jpeg_std_error(&er);
        jpeg_create_compress(&c); jpeg_stdio_dest(&c, o); c.image_width = w; c.image_height = h; c.input_components = 3; c.in_color_space = JCS_RGB;
        jpeg_set_defaults(&c); jpeg_set_quality(&c, 90, TRUE); jpeg_start_compress(&c, TRUE);
        while (c.next_scanline < c.image_height) { JSAMPROW r = d + (size_t) c.next_scanline * w * 3; jpeg_write_scanlines(&c, &r, 1); }
        jpeg_finish_compress(&c); fclose(o); return 0;
    }
    FILE *f = fopen(argv[2], "r"); char line[8192];
    while (fgets(line, sizeof line, f)) {
        char *name = strtok(line, "\t"), *sz = strtok(NULL, "\t"), *pa = strtok(NULL, "\t"), *pb = strtok(NULL, "\t");
        int aw, ah, bw, bh; unsigned char *a = load(pa, &aw, &ah), *b = load(pb, &bw, &bh);
        if (!a || !b) { printf("%s\t%s\tERROR\n", name, sz); continue; }
        int w = aw < bw ? aw : bw, h = ah < bh ? ah : bh; long hist[256] = {0}; double se = 0; long over8px = 0, n = 0;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) { int mx = 0; for (int k = 0; k < 3; k++) {
            int d = abs((int) a[((size_t) y * aw + x) * 3 + k] - (int) b[((size_t) y * bw + x) * 3 + k]); hist[d]++; se += (double) d * d; if (d > mx) mx = d; }
            if (mx > 8) over8px++; n++; }
        long tot = n * 3, acc = 0; double sum = 0; int p95 = -1, p99 = -1, mxd = 0;
        for (int d = 0; d < 256; d++) { sum += (double) d * hist[d]; acc += hist[d]; if (p95 < 0 && acc >= 0.95 * tot) p95 = d; if (p99 < 0 && acc >= 0.99 * tot) p99 = d; if (hist[d]) mxd = d; }
        double mse = se / tot, psnr = mse > 0 ? 10 * log10(255.0 * 255 / mse) : 99;
        printf("%s\t%s\t%dx%d\t%dx%d\t%.3f\t%d\t%d\t%d\t%.2f\t%.3f\n", name, sz, aw, ah, bw, bh, sum / tot, p95, p99, mxd, psnr, 100.0 * over8px / n);
        free(a); free(b);
    }
    return 0;
}
