# usage: mk.sh BUILD   -> builds /work/r5048 library with 5 JPEG masters, 3 of them with editables
set -e
BUILD=$1
export HOME=/work/r5048/home XDG_CONFIG_HOME=/work/r5048/home/.config XDG_CACHE_HOME=/work/r5048/home/.cache XDG_DATA_HOME=/work/r5048/home/.local/share XDG_RUNTIME_DIR=/work/r5048/runtime
T=/work/r5048-thumbs
mkdir -p $T/jpgs
if [ ! -e $T/jpgs/p1.jpg ]; then
  i=1; for f in $(ls /work/r5048/data/thumbs/thumbs512/*.jpg 2>/dev/null | head -5); do cp $f $T/jpgs/p$i.jpg; exiv2 -M"set Exif.Photo.DateTimeOriginal 2024:08:0$i 10:00:00" -M"set Exif.Image.DateTime 2024:08:0$i 10:00:00" $T/jpgs/p$i.jpg; i=$((i+1)); done
fi
rm -rf /work/r5048; mkdir -p $HOME $XDG_RUNTIME_DIR /work/r5048/lib; chmod 700 $XDG_RUNTIME_DIR
cp -r $T/jpgs /work/r5048/lib/photos
export GSETTINGS_BACKEND=memory GSK_RENDERER=cairo GTK_A11Y=none NO_AT_BRIDGE=1
weston --backend=headless --renderer=pixman --socket=wb --idle-time=0 >/work/r5048/weston.log 2>&1 &
W=$!; sleep 2
export WAYLAND_DISPLAY=wb GDK_BACKEND=wayland
dbus-run-session -- /builds/$BUILD/build/src/shotwell --datadir=/work/r5048/data --no-runtime-monitoring --no-startup-progress --benchmark-import=/work/r5048/lib/photos | grep -E '"(imported_files|success)"|results'
kill $W
python3 -I - <<'PY'
import sqlite3,shutil,os,time
c=sqlite3.connect('/work/r5048/data/data/photo.db')
rows=c.execute("select id,filename,width,height,original_orientation,file_format from PhotoTable order by id").fetchall()
print(rows)
c.execute("CREATE TABLE IF NOT EXISTS BackingPhotoTable (id INTEGER PRIMARY KEY, filepath TEXT UNIQUE NOT NULL, timestamp INTEGER, filesize INTEGER, width INTEGER, height INTEGER, original_orientation INTEGER, file_format INTEGER, time_created INTEGER )")
for n,(pid,fn,w,h,oo,ff) in enumerate(rows[:3]):
    ed=fn.rsplit('.',1)[0]+'_modified.'+fn.rsplit('.',1)[1]
    shutil.copy(fn,ed)
    st=os.stat(ed)
    c.execute("insert into BackingPhotoTable(filepath,timestamp,filesize,width,height,original_orientation,file_format,time_created) values(?,?,?,?,?,?,?,?)",(ed,int(st.st_mtime),st.st_size,w,h,oo,ff,int(time.time())))
    c.execute("update PhotoTable set editable_id=? where id=?",(c.execute("select last_insert_rowid()").fetchone()[0],pid))
c.commit()
print(c.execute("select id,editable_id,metadata_dirty from PhotoTable").fetchall())
PY
