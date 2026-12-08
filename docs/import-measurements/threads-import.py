# threads-import.py DIR (p8.sh THREADS=1): for each *.threads.jsonl with its result JSON, in the import's own window (import_start_s, wall_s):
# the machine's idle share, the CPUs of the pool threads and of the main thread, and the pool threads in state R
import glob, json, os, sys
HZ = 100
for f in sorted(glob.glob(os.path.join(sys.argv[1], "*.threads.jsonl"))):
    rows = [json.loads(l) for l in open(f)]
    j = json.load(open(f.replace(".threads.jsonl", ".json"))); s = j.get("shotwell") or j
    t0 = rows[0]["t"]; a_t = t0 + s["import_start_s"]; b_t = a_t + s["wall_s"]
    win = [r for r in rows if a_t <= r["t"] <= b_t]; a, b = win[0], win[-1]; span = b["t"] - a["t"]
    ca = list(map(int, a["cpu"].split()[1:9])); cb = list(map(int, b["cpu"].split()[1:9])); d = [y - x for x, y in zip(ca, cb)]
    idle = 100 * (d[3] + d[4]) / sum(d)
    start = {x[0]: x[3] for x in a["threads"]}; last = {}
    for r in win:
        for x in r["threads"]: last[x[0]] = x
    pool = sum(e[3] - start.get(t, 0) for t, e in last.items() if e[1].startswith("pool") and e[1] != "pool-spawner") / HZ / span
    main = sum(e[3] - start.get(t, 0) for t, e in last.items() if e[1] == "shotwell") / HZ / span
    run = [sum(1 for x in r["threads"] if x[1].startswith("pool") and x[2] == "R") for r in win]
    print("%-28s import %.2f s  machine idle %4.1f%% of %.0f CPUs  pool %5.2f CPUs  main %.2f  pool in R avg %.1f  (%d samples)" % (
        os.path.basename(f).split(".")[0], s["wall_s"], idle, sum(d) / HZ / span, pool, main, sum(run) / len(run), len(win)))
