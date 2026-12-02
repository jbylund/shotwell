// Times the scaling steps of ThumbnailCache.generate_for_photo() on synthetic pixbufs.
//   valac --pkg gdk-pixbuf-2.0 --pkg posix -X -lm scalebench.vala -o scalebench && ./scalebench
// Per input size: A = current (HYPER full -> 720, then HYPER 720 -> 512, 360, 128),
// B = BILINEAR for the first step, C = HYPER full -> 512 then 512 -> 360, 128,
// D = BILINEAR everywhere, E = BILINEAR full -> 512 then HYPER 512 -> 360, 128.
double now() { return get_monotonic_time() / 1000.0; }

Gdk.Pixbuf scale_to(Gdk.Pixbuf p, int max, Gdk.InterpType t) {
    double f = (double) max / (p.width > p.height ? p.width : p.height);   // best fit, scale up
    return p.scale_simple((int) Math.round(p.width * f), (int) Math.round(p.height * f), t);
}

double run(Gdk.Pixbuf src, string v) {
    double t0 = now();
    Gdk.InterpType H = Gdk.InterpType.HYPER, B = Gdk.InterpType.BILINEAR;
    switch (v) {
    case "A": { var l = scale_to(src, 720, H); scale_to(l, 512, H); scale_to(l, 360, H); scale_to(l, 128, H); break; }
    case "B": { var l = scale_to(src, 720, B); scale_to(l, 512, H); scale_to(l, 360, H); scale_to(l, 128, H); break; }
    case "C": { var l = scale_to(src, 512, H); scale_to(l, 360, H); scale_to(l, 128, H); break; }
    case "D": { var l = scale_to(src, 720, B); scale_to(l, 512, B); scale_to(l, 360, B); scale_to(l, 128, B); break; }
    case "E": { var l = scale_to(src, 512, B); scale_to(l, 360, H); scale_to(l, 128, H); break; }
    }
    return now() - t0;
}

int main() {
    int[,] dims = { {100, 75}, {640, 480}, {2048, 1536}, {3264, 2448}, {4032, 3024} };
    for (int i = 0; i < dims.length[0]; i++) {
        var px = new Gdk.Pixbuf(Gdk.Colorspace.RGB, false, 8, dims[i, 0], dims[i, 1]);
        uint8[] pixels = px.get_pixels_with_length();
        for (int j = 0; j < pixels.length; j++) pixels[j] = (uint8) ((j * 31 + (j >> 7) * 17) & 0xff);
        stdout.printf("%dx%d (%.2f MP):", dims[i, 0], dims[i, 1], dims[i, 0] * dims[i, 1] / 1e6);
        foreach (var v in new string[] {"A", "B", "C", "D", "E"}) {
            double best = 1e9;
            for (int r = 0; r < 7; r++) { double t = run(px, v); if (t < best) best = t; }
            stdout.printf("  %s %.2f ms", v, best);
        }
        stdout.printf("\n");
    }
    return 0;
}
