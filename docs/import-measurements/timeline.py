import os, sys, time
out = open(sys.argv[1], 'w'); t0 = time.time()
def cpu():
    with open('/proc/stat') as f: v = list(map(int, f.readline().split()[1:])); return sum(v), v[3] + v[4]
def procs():
    n = 0
    for p in filter(str.isdigit, os.listdir('/proc')):
        try:
            with open(f'/proc/{p}/comm') as f: c = f.read().strip()
            if c == 'shotwell': n = 1
        except Exception: pass
    return n
a = cpu()
while True:
    time.sleep(0.25); b = cpu(); d = b[0]-a[0]
    out.write(f"{time.time()-t0:6.2f} {100*(1-(b[1]-a[1])/d):5.1f} {procs()}\n"); out.flush(); a = b
