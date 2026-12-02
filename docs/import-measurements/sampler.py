import os, sys, time, collections
def snap():
    procs = {}
    for pid in filter(str.isdigit, os.listdir('/proc')):
        try:
            with open(f'/proc/{pid}/stat') as f: s = f.read()
            comm = s[s.index('(')+1:s.rindex(')')]
            rest = s[s.rindex(')')+2:].split()
            procs[pid] = (comm, int(rest[11]), int(rest[12]), int(rest[17]))  # utime, stime, num_threads
        except Exception: pass
    with open('/proc/stat') as f: cpu = list(map(int, f.readline().split()[1:]))
    return procs, cpu, time.time()
delay, window = float(sys.argv[1]), float(sys.argv[2])
time.sleep(delay)
a = snap(); time.sleep(window); b = snap()
dt = b[2]-a[2]; hz = os.sysconf('SC_CLK_TCK')
agg = collections.defaultdict(lambda: [0.0, 0.0, 0])
for pid, (comm, u, s, n) in b[0].items():
    if pid in a[0]:
        agg[comm][0] += (u - a[0][pid][1]) / hz / dt
        agg[comm][1] += (s - a[0][pid][2]) / hz / dt
        agg[comm][2] += 1
tot = [y-x for x, y in zip(a[1], b[1])]; t = sum(tot)
names = ['user','nice','system','idle','iowait','irq','softirq','steal']
print(f"window {dt:.1f}s; system-wide: " + ', '.join(f"{n} {100*v/t:.0f}%" for n, v in zip(names, tot) if v))
print("cores used (user+sys) by process name, top 10:")
for comm, (u, s, n) in sorted(agg.items(), key=lambda kv: -(kv[1][0]+kv[1][1]))[:10]:
    print(f"  {comm:22s} user {u:5.2f} sys {s:5.2f}  procs {n}")
