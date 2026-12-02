python3 -I -c "
import sqlite3;c=sqlite3.connect('/work/r5048/data/data/photo.db');c.execute('update PhotoTable set metadata_dirty=1 where id in (1,2,3,4)');c.commit();print(c.execute('select id,editable_id,metadata_dirty from PhotoTable').fetchall())"
