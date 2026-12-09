import os, time, threading, sys
files = ['/photos/' + l.strip()[2:] for l in open('/scenario/raw-list.txt')][:200]
total = sum(os.path.getsize(f) for f in files)
def evict_all():
    for f in files:
        fd = os.open(f, os.O_RDONLY); os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.close(fd)
def read_one(f, bufsize, seq):
    fd = os.open(f, os.O_RDONLY)
    if seq: os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_SEQUENTIAL)
    n = 0
    while True:
        b = os.read(fd, bufsize)
        if not b: break
        n += len(b)
    os.close(fd); return n
def trial(label, threads, bufsize, seq=False):
    evict_all(); t0 = time.perf_counter(); idx = [0]; lock = threading.Lock()
    def worker():
        while True:
            with lock:
                i = idx[0]; idx[0] += 1
            if i >= len(files): return
            read_one(files[i], bufsize, seq)
    ts = [threading.Thread(target=worker) for _ in range(threads)]
    [t.start() for t in ts]; [t.join() for t in ts]
    dt = time.perf_counter() - t0
    print(f"{label:34s} {total/1e9/dt:5.2f} GB/s   ({dt:.2f} s for {total/1e9:.1f} GB cold)")
print(f"{len(files)} RAW files, {total/1e9:.1f} GB, cache evicted before each trial")
trial('1 thread, 64 KB reads (today)', 1, 65536)
trial('1 thread, 1 MB reads', 1, 1 << 20)
trial('1 thread, 1 MB + FADV_SEQUENTIAL', 1, 1 << 20, True)
trial('2 threads, 1 MB', 2, 1 << 20)
trial('4 threads, 1 MB', 4, 1 << 20)
trial('8 threads, 1 MB', 8, 1 << 20)
trial('16 threads, 1 MB', 16, 1 << 20)
# warm, for reference: second pass without evict
t0 = time.perf_counter(); [read_one(f, 65536, False) for f in files]; dt = time.perf_counter() - t0
print(f"{'1 thread, 64 KB, WARM cache':34s} {total/1e9/dt:5.2f} GB/s   ({dt:.2f} s)")
