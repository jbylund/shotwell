# Usage (in a container with the corpus volume mounted rw at /corpus): python3 -I mk-real-corpus.py 3000 /corpus/sets/real3k/photos
# real3k: N files made from the real camera JPEGs of /corpus/derived (they have no EXIF dates): 16 to 8,192 random bytes
# appended after the end of the image (ignored by decoders), so that every file has its own hash and size, and
# increasing modification times.
import os, random, re, struct, sys, datetime
N = int(sys.argv[1]); out = sys.argv[2]
src = sorted(os.path.join('/corpus/derived', f) for f in os.listdir('/corpus/derived') if f.lower().endswith('.jpg'))
def dims(d):
    i = 2
    while i < len(d):
        if d[i] != 0xFF: i += 1; continue
        m = d[i+1]
        if m in (0xC0, 0xC1, 0xC2): return struct.unpack('>HH', d[i+5:i+9])[::-1]
        i += 2 + struct.unpack('>H', d[i+2:i+4])[0]
datepat = re.compile(rb'\d{4}:\d\d:\d\d \d\d:\d\d:\d\d')
data = [open(p, 'rb').read() for p in src]
for p, d in zip(src, data): print(os.path.basename(p), len(d), 'bytes', dims(d), len(datepat.findall(d)), 'date strings')
rnd = random.Random(7); t0 = datetime.datetime(2012, 1, 1, 8, 0, 0)
os.makedirs(out, exist_ok=True)
for i in range(N):
    d = data[i % len(data)]
    stamp = (t0 + datetime.timedelta(seconds=i * 137 + rnd.randrange(0, 100))).strftime('%Y:%m:%d %H:%M:%S').encode()
    d = datepat.sub(stamp, d) + rnd.randbytes(rnd.randrange(16, 8192))
    sub = os.path.join(out, 'DCIM', '%04d-%02d' % (2012 + i // 4000, 1 + (i // 300) % 12))
    os.makedirs(sub, exist_ok=True)
    path = os.path.join(sub, 'IMG_%06d.JPG' % i)
    open(path, 'wb').write(d)
    ts = (t0 + datetime.timedelta(seconds=i * 137)).timestamp(); os.utime(path, (ts, ts))
print('wrote', N, 'files to', out)
