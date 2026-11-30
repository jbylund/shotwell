import csv,sys,statistics as st
def fit(x,y):
    n=len(x); mx=sum(x)/n; my=sum(y)/n
    sxx=sum((a-mx)**2 for a in x); sxy=sum((a-mx)*(b-my) for a,b in zip(x,y)); syy=sum((b-my)**2 for b in y)
    slope=sxy/sxx; r2=(sxy*sxy)/(sxx*syy) if syy else 0
    return slope,my-slope*mx,r2
for f in sys.argv[1:]:
    rows=list(csv.DictReader(open(f)))
    idx=[int(r['index']) for r in rows]; item=[float(r['item_s']) for r in rows]; spin=[float(r['spin_s']) for r in rows]
    n=len(rows); print(f.split('/')[-1], n,'items; total %.1f s'%sum(item))
    for name,y in (('per-item',item),('spin_event_loop',spin)):
        s,i,r2=fit(idx,y)
        k=max(1,n//10)
        print('  %-16s first10%% mean %.2f ms | last10%% mean %.2f ms | ratio %.1fx | slope %.3f us/item | R2 %.3f'%(name,1000*st.mean(y[:k]),1000*st.mean(y[-k:]),(st.mean(y[-k:])/st.mean(y[:k]) if st.mean(y[:k]) else 0),s*1e6,r2))
    # deciles of per-item time
    k=n//10; print('  per-item mean ms by decile:',' '.join('%.1f'%(1000*st.mean(item[j*k:(j+1)*k])) for j in range(10)))
    print('  spin mean ms by decile:    ',' '.join('%.2f'%(1000*st.mean(spin[j*k:(j+1)*k])) for j in range(10)))
