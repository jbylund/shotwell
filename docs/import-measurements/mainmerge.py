# mainmerge.py WINDOW_RE SCRIPT[@SECONDS]...: several runs' perf script --show-mmap-events output (DWARF stacks of the main
# thread), each named as mainprof.py names frames and cut to its own import (the first to the last sample with a frame
# matching WINDOW_RE; with @SECONDS, from the first such sample for that long: the import's wall_s), merged. Prints: the samples and seconds of each run; the share of samples that reach main();
# what the main loop dispatched (the first named frames below g_main_dispatch, or the frames below the main loop
# for a sample in a nested loop); the self (leaf) functions; and the inclusive count of each function. With
# MAINMERGE_BELOW=FUNC[,FUNC...] (and MAINMERGE_DEPTH, 4), for each FUNC: what its samples ran below it, by the
# next DEPTH named frames, and the self functions of its samples.
import bisect, collections, os, re, subprocess, sys
win = re.compile(sys.argv[1])
cache = {}
GLIB_LOOP = re.compile(r"^(g_main_|g_timeout_dispatch|g_idle_dispatch|g_source_|g_child_watch|_gdk_marshal|g_closure_invoke|"
                       r"signal_emit|g_signal_emit|g_application_run|application_start|library_exec|main$|__libc_start|_start$)")
def load(path, secs=None):
    maps, samples, cur = [], [], None
    with open(path, errors="replace") as fh:
        for line in fh:
            if "PERF_RECORD_MMAP" in line:
                m = re.search(r"\[(0x[0-9a-f]+)\((0x[0-9a-f]+)\) @ (0x[0-9a-f]+|0) .*?\]: [rwxps-]+ (/\S+)", line)
                if m:
                    s, l, off = int(m.group(1), 16), int(m.group(2), 16), int(m.group(3), 16)
                    maps.append((s, s + l, off, m.group(4)))
                continue
            if "cpu-clock:" in line:
                if cur: samples.append(cur)
                t = re.search(r" (\d+\.\d+):", line)
                cur = (float(t.group(1)) if t else 0.0, [])
                continue
            if cur is not None and line.startswith("\t"):
                parts = line.split()
                if parts: cur[1].append((parts[0], " ".join(parts[1:])))
    if cur: samples.append(cur)
    maps.sort(); starts = [m[0] for m in maps]
    def name(addr):
        a = addr & 0xffffffffffff
        i = bisect.bisect_right(starts, a) - 1
        if i < 0 or a >= maps[i][1]: return None
        s, e, off, p = maps[i]; key = (p, a - s + off - 4)
        if key not in cache:
            out = subprocess.run(["addr2line", "-f", "-C", "-e", p, hex(a - s + off - 4)], capture_output=True, text=True).stdout.split("\n")
            cache[key] = out[0] if out and out[0] != "??" else "?@" + p.rsplit("/", 1)[-1]
        return cache[key]
    named = []
    for t, smp in samples:
        fr = []
        for ip, desc in smp:
            if "[unknown]" in desc:
                try: n = name(int(ip, 16))
                except ValueError: n = None
                fr.append(n or "?")
            else: fr.append(desc.split("+")[0].split(" ")[0])
        named.append((t, fr))
    hits = [t for t, fr in named if any(win.search(f) for f in fr)]
    lo, hi = min(hits), max(hits)
    if secs is not None: hi = lo + secs
    return [fr for t, fr in named if lo <= t <= hi], hi - lo
# frames of GLib's signal machinery, left out of the frames below a function so that its handlers show
SIGNAL_FRAMES = re.compile(r"^(g_signal_emit|signal_emit|_g_closure_invoke|g_closure_invoke|g_cclosure|ffi_|_gdk_marshal|g_type_class_meta_marshal)")
allw = []
for arg in sys.argv[2:]:
    p, _, sec = arg.partition("@")
    w, secs = load(p, float(sec) if sec else None)
    print("%s: %d samples in %.2f s" % (p.rsplit("/", 1)[-1], len(w), secs))
    allw += w
n = len(allw)
print("all: %d samples; reaching main %.1f%%" % (n, 100 * sum(1 for fr in allw if "main" in fr) / n))
def dispatched(fr):
    # fr is leaf first; walk from the root down past the main loop's own frames
    root = [f for f in reversed(fr) if not f.startswith("?")]
    if "main" not in root: return "(stack does not reach main)"
    below = [f for f in root[root.index("main"):] if not GLIB_LOOP.search(f)]
    return " > ".join(below[:3]) if below else "(the main loop itself)"
d = collections.Counter(dispatched(fr) for fr in allw)
print("\n== what the main loop ran (first 3 named frames below it)")
for k, v in d.most_common(45): print("%6d %5.1f%%  %s" % (v, 100 * v / n, k))
self_ = collections.Counter(next((f for f in fr if not f.startswith("?")), "?") for fr in allw)
print("\n== below the top entries (frames 1-5 below the main loop)")
def below(fr, k):
    root = [f for f in reversed(fr) if not f.startswith("?")]
    if "main" not in root: return None
    b = [f for f in root[root.index("main"):] if not GLIB_LOOP.search(f)]
    return b
for top, cnt in d.most_common(6):
    sub = collections.Counter()
    for fr in allw:
        if dispatched(fr) == top:
            b = below(fr, 0); sub[" > ".join(b[3:8]) if b and len(b) > 3 else "(nothing below)"] += 1
    print("-- %s (%.1f%%)" % (top, 100 * cnt / n))
    for k, v in sub.most_common(10): print("   %6d %5.1f%%  %s" % (v, 100 * v / n, k))
print("\n== self (leaf)")
for k, v in self_.most_common(40): print("%6d %5.1f%%  %s" % (v, 100 * v / n, k))
inc = collections.Counter()
for fr in allw:
    for f in set(fr):
        if not f.startswith("?"): inc[f] += 1
print("\n== inclusive")
for k, v in inc.most_common(150): print("%6d %5.1f%%  %s" % (v, 100 * v / n, k))

for func in [f for f in os.environ.get("MAINMERGE_BELOW", "").split(",") if f]:
    depth = int(os.environ.get("MAINMERGE_DEPTH", "4"))
    sub = collections.Counter(); leaf = collections.Counter(); total = 0
    for fr in allw:
        named = [f for f in fr if not f.startswith("?")]
        if func not in named: continue
        total += 1
        i = named.index(func)  # leaf first: frames below func are named[:i]
        below = [f for f in reversed(named[:i]) if not SIGNAL_FRAMES.search(f)]
        sub[" > ".join(below[:depth]) if below else "(self)"] += 1
        leaf[named[0]] += 1
    print("\n== below %s (%d samples, %.1f%%)" % (func, total, 100 * total / n))
    for k, v in sub.most_common(25): print("   %6d %5.1f%%  %s" % (v, 100 * v / n, k))
    print("   -- its self functions")
    for k, v in leaf.most_common(12): print("   %6d %5.1f%%  %s" % (v, 100 * v / n, k))
