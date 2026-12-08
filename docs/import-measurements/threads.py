# threads.py PID OUT INTERVAL_S: while PID lives, every INTERVAL_S writes one JSON line: the time, the machine's
# /proc/stat cpu line, and for each thread of PID: tid, comm, state, utime+stime (ticks), wchan
import json, os, sys, time
pid, out, every = sys.argv[1], sys.argv[2], float(sys.argv[3])
def read(p):
    with open(p) as f:
        return f.read()
with open(out, "w") as fh:
    while os.path.exists("/proc/%s" % pid):
        t = time.time()
        rows = []
        try:
            tids = os.listdir("/proc/%s/task" % pid)
        except FileNotFoundError:
            break
        for tid in tids:
            base = "/proc/%s/task/%s" % (pid, tid)
            try:
                st = read(base + "/stat")
                wchan = read(base + "/wchan")
            except (FileNotFoundError, ProcessLookupError):
                continue
            comm = st[st.index("(") + 1:st.rindex(")")]
            f = st[st.rindex(")") + 2:].split()
            rows.append([int(tid), comm, f[0], int(f[11]) + int(f[12]), wchan])
        cpu = read("/proc/stat").split("\n", 1)[0]
        fh.write(json.dumps({"t": t, "cpu": cpu, "threads": rows}) + "\n")
        time.sleep(max(0.0, every - (time.time() - t)))
