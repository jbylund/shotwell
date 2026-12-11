import os, sys, subprocess
a, b = sys.argv[1], sys.argv[2]
def devs(root):
    out = {}
    for d, _, files in os.walk(root):
        for f in files:
            if f.lower().endswith("_shotwell.jpg"):
                out[os.path.relpath(os.path.join(d, f), root)] = os.path.join(d, f)
    return out
da, db = devs(a), devs(b)
print("developments", len(da), len(db))
diff = []
for k in sorted(set(da) & set(db)):
    x, y = open(da[k], "rb").read(), open(db[k], "rb").read()
    if x != y:
        i = next((n for n in range(min(len(x), len(y))) if x[n] != y[n]), min(len(x), len(y)))
        diff.append((k, len(x), len(y), i))
print("different", len(diff))
for k, lx, ly, i in diff[:8]:
    print(k, lx, ly, "first differing byte", i)
if diff:
    k = diff[0][0]
    # where the first difference is: the JPEG segments up to it
    x = open(da[k], "rb").read()
    pos = 2
    while pos < len(x) - 4 and x[pos] == 0xFF:
        marker = x[pos + 1]
        length = int.from_bytes(x[pos + 2:pos + 4], "big")
        print("segment %02X at %d length %d" % (marker, pos, length))
        if marker == 0xDA:
            break
        pos += 2 + length
    for f in (da[k], db[k]):
        r = subprocess.run(["exiv2", "-pa", f], capture_output=True, text=True)
        open(f + ".meta", "w").write(r.stdout)
    r = subprocess.run(["diff", da[k] + ".meta", db[k] + ".meta"], capture_output=True, text=True)
    print("metadata diff:", r.stdout[:3000] or "(none)")
