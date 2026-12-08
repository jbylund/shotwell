# pairs-summary.py DIR...: for each output directory of pairs.sh, per build: medians of files/s, main ms/file, main busy share, process CPU (user + system) ms/file,
# peak RSS MB, net write MB; and the exact rank test (rank.py) of the second build against the first (by name, in alphabetical order) for each
import glob, json, os, statistics, subprocess, sys
rank = os.path.join(os.path.dirname(os.path.abspath(__file__)), "rank.py")
def row(p):
    d = json.load(open(p)); s = d.get("shotwell") or d
    f = (s.get("imported_files") or 0) + (s.get("associated_files") or 0); t = d.get("t_import_s") or s.get("wall_s")
    io = s["proc_self_io"]
    return {"files/s": f / t, "main ms/file": 1000 * s["main_thread_callbacks_s"] / f, "main busy": s["main_thread_busy_fraction"],
            "cpu ms/file": 1000 * (s["process_cpu_s"]["user"] + s["process_cpu_s"]["system"]) / f, "peak MB": s["peak_rss_mb"], "write MB": (io["write_bytes"] - io["cancelled_write_bytes"]) / 1e6}
for d in sys.argv[1:]:
    r = {}
    for p in glob.glob(os.path.join(d, "*.test100000.json")):
        if os.path.getsize(p): r.setdefault(os.path.basename(p).rsplit("-", 1)[0], []).append(row(p))
    a, b = sorted(r)
    print("==", os.path.basename(d), a, len(r[a]), "vs", b, len(r[b]))
    for k in r[a][0]:
        x = " ".join("%.6g" % v[k] for v in r[a]); y = " ".join("%.6g" % v[k] for v in r[b])
        out = subprocess.run(["python3", "-I", rank, x, y], capture_output=True, text=True, check=True).stdout
        pv = out.split("p=")[1].split()[0]
        print("  %-13s %10.4g %10.4g  %+6.1f%%  p=%s" % (k, statistics.median(v[k] for v in r[a]), statistics.median(v[k] for v in r[b]),
              100 * (statistics.median(v[k] for v in r[b]) / statistics.median(v[k] for v in r[a]) - 1), pv))
