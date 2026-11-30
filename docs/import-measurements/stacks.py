import subprocess, collections, sys, re
out = subprocess.run(['perf','script','-i',sys.argv[2],'--comm','shotwell','-F','ip,sym'],
                     capture_output=True, text=True).stdout
blocks = [b for b in out.split('\n\n') if b.strip()]
n = len(blocks); incl = collections.Counter(); leaf = collections.Counter()
for b in blocks:
    syms = []
    for line in b.strip().split('\n'):
        parts = line.split(None, 1)
        syms.append(parts[1].strip() if len(parts) > 1 else '[unknown]')
    if syms: leaf[syms[0]] += 1
    for s in set(syms): incl[s] += 1
print(f"main-thread samples: {n}")
skip = re.compile(r'^(main|_start|__libc|_vala_main|real_main|__GI|clone|start_thread|\[unknown\]|g_main|g_application|g_signal|g_closure|g_source|g_idle|gtk_|g_cclosure|_g_closure|g_type_|ffi_|g_object_)')
want = int(sys.argv[1])
print("inclusive % of main-thread samples:")
shown = 0
for s, c in incl.most_common():
    if skip.match(s) or s.startswith('0x'): continue
    print(f"  {100*c/n:5.1f}%  {s[:100]}"); shown += 1
    if shown >= want: break
