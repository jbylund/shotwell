import sys
def load(p):
    d = open(p, "rb").read()
    # P6\nW H\nMAX\n
    parts = d.split(b"\n", 3)
    w, h = map(int, parts[1].split())
    mx = int(parts[2])
    return w, h, mx, parts[3]
wa, ha, ma, a = load(sys.argv[1]); wb, hb, mb, b = load(sys.argv[2])
assert (wa, ha, ma) == (wb, hb, mb), ((wa, ha, ma), (wb, hb, mb))
n = len(a); diff = 0; total = 0; mxd = 0; step = 2 if ma > 255 else 1
for i in range(0, n, step):
    x = int.from_bytes(a[i:i+step], "big"); y = int.from_bytes(b[i:i+step], "big")
    if x != y:
        diff += 1; d = abs(x - y); total += d; mxd = max(mxd, d)
samples = n // step
print("size %dx%d max %d: %d of %d samples differ (%.4f%%), mean diff of all %.5f, max %d (of %d)" % (wa, ha, ma, diff, samples, 100.0*diff/samples, total/samples, mxd, ma))
