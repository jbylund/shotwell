// The area scaler of vapi/jpeg-scaled-shim.h against gdk_pixbuf_scale_simple with HYPER, on the 512, 360, 128 chain of the
// thumbnails: time per photo and the difference of the pixels. resize-bench IMAGE.jpg [REPS]
#include <stdio.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "jpeg-scaled-shim.h"
#include <time.h>
#include <math.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static GdkPixbuf *via_pixbuf(GdkPixbuf *p, int w, int h) { return gdk_pixbuf_scale_simple(p, w, h, GDK_INTERP_HYPER); }
static GdkPixbuf *via_area(GdkPixbuf *p, int w, int h) {
    GBytes *b = shotwell_scale_area(gdk_pixbuf_read_pixels(p), gdk_pixbuf_get_width(p), gdk_pixbuf_get_height(p), gdk_pixbuf_get_rowstride(p), w, h);
    return b ? gdk_pixbuf_new_from_bytes(b, GDK_COLORSPACE_RGB, FALSE, 8, w, h, w * 3) : NULL;
}
int main(int argc, char **argv) {
    int reps = argc > 2 ? atoi(argv[2]) : 100, w, h, rs;
    GBytes *px = shotwell_jpeg_decode_scaled(argv[1], 512, 341, &w, &h, &rs);
    if (!px) { fprintf(stderr, "decode failed\n"); return 1; }
    GdkPixbuf *src = gdk_pixbuf_new_from_bytes(px, GDK_COLORSPACE_RGB, FALSE, 8, w, h, rs);
    int long_side = w > h ? w : h, sizes[3] = {512, 360, 128};
    printf("decoded %dx%d, chain to", w, h);
    GdkPixbuf *(*fn[2])(GdkPixbuf *, int, int) = {via_pixbuf, via_area}; const char *name[2] = {"pixbuf HYPER", "area (shim)"};
    GdkPixbuf *last[2][3];
    int tw[3], th[3];
    for (int k = 0; k < 3; k++) { int s = sizes[k]; tw[k] = w >= h ? s : (int) ((double) w * s / h + 0.5); th[k] = w >= h ? (int) ((double) h * s / w + 0.5) : s; if (k == 0 && long_side <= s) { tw[k] = w; th[k] = h; } printf(" %dx%d", tw[k], th[k]); }
    printf("\n");
    for (int m = 0; m < 2; m++) {
        double t0 = now();
        for (int r = 0; r < reps; r++) {
            GdkPixbuf *cur = src; g_object_ref(cur);
            for (int k = 0; k < 3; k++) {
                GdkPixbuf *n = (tw[k] == gdk_pixbuf_get_width(cur) && th[k] == gdk_pixbuf_get_height(cur)) ? g_object_ref(cur) : fn[m](cur, tw[k], th[k]);
                if (r == reps - 1) last[m][k] = g_object_ref(n);
                g_object_unref(cur); cur = n;
            }
            g_object_unref(cur);
        }
        printf("%-14s %.2f ms per photo (the chain, one thread)\n", name[m], (now() - t0) / reps * 1e3);
    }
    for (int k = 0; k < 3; k++) {
        GdkPixbuf *a = last[0][k], *b = last[1][k]; if (!a || !b) continue;
        int n = gdk_pixbuf_get_width(a) * gdk_pixbuf_get_height(a) * 3; double sum = 0; int mx = 0;
        const guchar *pa = gdk_pixbuf_read_pixels(a), *pb = gdk_pixbuf_read_pixels(b);
        for (int y = 0; y < gdk_pixbuf_get_height(a); y++) for (int x = 0; x < gdk_pixbuf_get_width(a) * 3; x++) {
            int d = abs((int) pa[y * gdk_pixbuf_get_rowstride(a) + x] - (int) pb[y * gdk_pixbuf_get_rowstride(b) + x]); sum += d; if (d > mx) mx = d; }
        printf("size %3d: mean abs difference between the two %.3f of 255, max %d\n", sizes[k], sum / n, mx);
    }
    return 0;
}
