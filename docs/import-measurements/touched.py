import os, sys, ctypes, subprocess, glob, mmap
libc = ctypes.CDLL(None, use_errno=True)
libc.mmap.restype = ctypes.c_void_p
libc.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_long]
PAGE = 4096
def evict(path):
    fd = os.open(path, os.O_RDONLY); os.fdatasync(fd) if False else None
    os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED); os.close(fd)
def resident(path):
    size = os.path.getsize(path); n = (size + PAGE - 1) // PAGE
    fd = os.open(path, os.O_RDONLY)
    addr = libc.mmap(None, size, 1, 1, fd, 0)       # PROT_READ, MAP_SHARED
    vec = (ctypes.c_ubyte * n)()
    libc.mincore(ctypes.c_void_p(addr), ctypes.c_size_t(size), vec)
    libc.munmap(ctypes.c_void_p(addr), ctypes.c_size_t(size)); os.close(fd)
    pages = [i for i, v in enumerate(vec) if v & 1]
    return size, len(pages) * PAGE, (pages[-1] + 1) * PAGE if pages else 0
def run(cmd, path):
    evict(path)
    subprocess.run(cmd + [path], capture_output=True)
    return resident(path)
groups = {}
for line in open('/scenario/raw-list.txt'):
    p = '/photos/' + line.strip()[2:]
    groups.setdefault(p.rsplit('.', 1)[1].lower(), []).append(p)
groups['jpg(embedded)'] = sorted(glob.glob('/jpgs/**/*.jpg', recursive=True))[:200:20]
for ext, files in groups.items():
    for label, cmd in (('metadata  (exiv2 -pa)', ['exiv2', '-pa']), ('preview   (exiv2 -pp)', ['exiv2', '-pp'])):
        rows = [run(cmd, f) for f in files[:10]]
        sz = sum(r[0] for r in rows) / len(rows) / 1e6
        print(f"{ext:14s} {label:22s} avg file {sz:6.1f} MB | cached after read avg {sum(r[1] for r in rows)/len(rows)/1e6:5.2f} MB (max {max(r[1] for r in rows)/1e6:5.2f}) | furthest byte touched avg {sum(r[2] for r in rows)/len(rows)/1e6:6.2f} MB (max {max(r[2] for r in rows)/1e6:6.2f})")
