import sqlite3,time,shutil,sys
src="/work/startup-snap/t26-tags-heavy-1000000/data/data/photo.db"
shutil.copy(src,"/tmp/floor.db")
c=sqlite3.connect("/tmp/floor.db",isolation_level=None)
ids=[r[0] for i,r in enumerate(c.execute("select id from PhotoTable order by id")) if i%100==0][:10000]
print("ids",len(ids))
def t(label,f):
    best=[]
    for rep in range(3):
        c.execute("begin"); t0=time.perf_counter(); f(); dt=(time.perf_counter()-t0)*1000; c.execute("rollback"); best.append(dt)
    print("%-52s %s ms"%(label," / ".join("%7.1f"%b for b in best)))
def per_row_flags(): c.executemany("update PhotoTable set flags=flags|4 where id=?",[(i,) for i in ids])
def chunk_flags():
    for k in range(0,len(ids),500):
        ch=ids[k:k+500]; c.execute("update PhotoTable set flags=flags|4 where id in (%s)"%",".join("?"*len(ch)),ch)
def json_flags(): 
    import json; c.execute("update PhotoTable set flags=flags|4 where id in (select value from json_each(?))",(json.dumps(ids),))
def per_row_event(): c.executemany("update PhotoTable set event_id=-1 where id=?",[(i,) for i in ids])
def chunk_event():
    for k in range(0,len(ids),500):
        ch=ids[k:k+500]; c.execute("update PhotoTable set event_id=-1 where id in (%s)"%",".join("?"*len(ch)),ch)
def tag_per_photo(): c.executemany("delete from TagMembership where media_type=0 and media_id=?",[(i,) for i in ids])
def tag_json(): 
    import json; c.execute("delete from TagMembership where media_type=0 and media_id in (select value from json_each(?))",(json.dumps(ids),))
print(c.execute("select count(*) from TagMembership").fetchone(), c.execute("select media_type,count(*) from TagMembership group by 1").fetchall())
c.execute("pragma cache_size=-2000")
import json
c.execute("select count(*) from PhotoTable where id in (select value from json_each(?))",(json.dumps(ids),)).fetchone()
c.execute("select count(*) from TagMembership where media_id in (select value from json_each(?))",(json.dumps(ids),)).fetchone()
for i in range(2): [c.execute("select flags,event_id from PhotoTable where id=?",(x,)).fetchone() for x in ids]
def three(): c.executemany("update PhotoTable set flags=flags|4 where id=?",[(i,) for i in ids]); c.executemany("update PhotoTable set event_id=-1 where id=?",[(i,) for i in ids]); c.executemany("update PhotoTable set backlinks=? where id=?",[("event/x;tag/y",i) for i in ids])
def one(): c.executemany("update PhotoTable set flags=flags|4, event_id=-1, backlinks=? where id=?",[("event/x;tag/y",i) for i in ids])
t("three UPDATEs per photo (flags, event_id, backlinks)",three)
t("ONE combined UPDATE per photo",one)
t("flags: 10k prepared single-row UPDATEs",per_row_flags)
t("flags: 20 UPDATEs of 500 ids (IN list)",chunk_flags)
t("flags: ONE UPDATE, ids from json_each",json_flags)
t("event_id: 10k prepared UPDATEs",per_row_event)
t("event_id: 20 UPDATEs of 500 ids",chunk_event)
t("tag rows: 10k prepared DELETEs by media",tag_per_photo)
t("tag rows: ONE DELETE by json_each",tag_json)
