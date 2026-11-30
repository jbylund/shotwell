import re,sys,collections,glob
files=sys.argv[1:]
total=0; idle=0; incl=collections.Counter(); leaf=collections.Counter()
SKIP={'main','_vala_main','library_exec','welcome_dialog_execute','g_main_loop_run','???','g_main_context_iterate_unlocked','g_main_context_dispatch_unlocked','g_main_context_iteration','g_main_context_dispatch','g_main_context_iterate'}
for fn in files:
    cur=None
    for line in open(fn):
        if line.startswith('=== sample'): continue
        m=re.match(r'Thread (\d+) ',line)
        if m: cur=[]; stacks.append(cur) if 'stacks' in globals() else None; continue
    # second pass proper
import itertools
def parse(fn):
    out=[];cur=None
    for line in open(fn):
        if line.startswith('=== sample'): cur=None; continue
        if line.startswith('Thread '): cur=[];out.append(cur);continue
        m=re.match(r'#\d+\s+0x[0-9a-f]+\s+(?:\[PAC\]\s+)?in\s+(\S+)',line)
        if m and cur is not None: cur.append(m.group(1))
    return out
for fn in files:
    for fr in parse(fn):
        if 'main' not in fr and '_vala_main' not in fr: continue   # not the GTK main thread
        total+=1
        if fr and fr[0] in ('ppoll','poll','__poll') and not any(f.startswith(('properties','library_window','import_page','view_collection','checkerboard','data_collection')) for f in fr):
            idle+=1; continue
        leaf[fr[0]]+=1
        for f in set(fr):
            if f not in SKIP: incl[f]+=1
print('main-thread samples:',total,'| idle in main loop poll:',idle,'(%.0f%%)'%(100*idle/total),'| working:',total-idle)
print('--- top inclusive functions (of working samples)')
for f,c in incl.most_common(40): print('%4d %4.0f%%  %s'%(c,100*c/(total-idle),f))
print('--- top leaves');[print('%4d %s'%(c,f)) for f,c in leaf.most_common(12)]
