/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

public struct VideoID {
    public const int64 INVALID = -1;

    public int64 id;
    
    public VideoID(int64 id = INVALID) {
        this.id = id;
    }
    
    public bool is_invalid() {
        return (id == INVALID);
    }
    
    public bool is_valid() {
        return (id != INVALID);
    }
    
    public static uint hash(VideoID? a) {
        return int64_hash(a.id);
    }
    
    public static bool equal(void *a, void *b) {
        return ((VideoID *) a)->id == ((VideoID *) b)->id;
    }
    
    public static string upgrade_video_id_to_source_id(VideoID video_id) {
        return ("%s-%016" + int64.FORMAT_MODIFIER + "x").printf(Video.TYPENAME, video_id.id);
    }
}

public class VideoRow {
    public VideoID video_id;
    public string filepath;
    public int64 filesize;
    public DateTime timestamp;
    public int width;
    public int height;
    public double clip_duration;
    public bool is_interpretable;
    public DateTime? exposure_time;
    public ImportID import_id;
    public EventID event_id;
    public string md5;
    // XXH3 (schema version 25); NULL for a row that has not been hashed since
    public string? xxh3;
    public int64 time_created;
    public Rating rating;
    public string title;
    public string? backlinks;
    public int64 time_reimported;
    public uint64 flags;
    public string comment;
}

public class VideoTable : DatabaseTable {
    // the ids of the rows (see RowIdCounter)
    private RowIdCounter ids;
    private static VideoTable instance = null;
    
    private VideoTable() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS VideoTable ("
            + "id INTEGER PRIMARY KEY, "
            + "filename TEXT UNIQUE NOT NULL, "
            + "width INTEGER, "
            + "height INTEGER, "
            + "clip_duration REAL, "
            + "is_interpretable INTEGER, "
            + "filesize INTEGER, "
            + "timestamp INTEGER, "
            + "exposure_time INTEGER, "
            + "import_id INTEGER, "
            + "event_id INTEGER, "
            + "md5 TEXT, "
            + "xxh3 TEXT, "
            + "time_created INTEGER, "
            + "rating INTEGER DEFAULT 0, "
            + "title TEXT, "
            + "backlinks TEXT, "
            + "time_reimported INTEGER, "
            + "flags INTEGER DEFAULT 0, "
	        + "comment TEXT "
            + ")", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal("VideoTable constructor", res);
        
        // index on event_id
        Sqlite.Statement stmt2;
        int res2 = db.prepare_v2("CREATE INDEX IF NOT EXISTS VideoEventIDIndex ON VideoTable (event_id)",
            -1, out stmt2);
        assert(res2 == Sqlite.OK);

        res2 = stmt2.step();
        if (res2 != Sqlite.DONE)
            fatal("VideoTable constructor", res2);

        // XXH3 hash (schema version 25), added to a library that was made before
        add_hash_columns("VideoTable", { "xxh3" });
        ensure_index("CREATE INDEX IF NOT EXISTS VideoTableXxh3 ON VideoTable(xxh3)");
        ensure_index("CREATE INDEX IF NOT EXISTS VideoTableLegacyFilesize ON VideoTable(filesize) WHERE xxh3 IS NULL");

        // the ids of the rows are handed out by a counter (RowIdCounter): the largest id there is, to start from
        Sqlite.Statement max_stmt;
        res2 = db.prepare_v2("SELECT MAX(id) FROM VideoTable", -1, out max_stmt);
        assert(res2 == Sqlite.OK);
        ids = new RowIdCounter((max_stmt.step() == Sqlite.ROW) ? max_stmt.column_int64(0) : 0);

        set_table_name("VideoTable");
    }
    
    // The id of a row that is still to be inserted (add() with it). Any thread.
    public VideoID reserve_id() {
        return VideoID(ids.reserve());
    }
    
    public bool has_row(VideoID video_id) {
        return exists_by_id(video_id.id);
    }
    
    public static VideoTable get_instance() {
        if (instance == null)
            instance = new VideoTable();
        
        return instance;
    }
       
    // VideoRow.video_id, event_id, time_created are ignored on input. All fields are set on exit
    // with values stored in the database. The row gets the id `reserved` (from reserve_id()), or the next of the
    // counter.
    public VideoID add(VideoRow video_row, VideoID reserved = VideoID()) throws DatabaseError {
        int64 id = reserved.is_invalid() ? ids.reserve() : reserved.id;
        Sqlite.Statement stmt;
        int res = db.prepare_v2(
            "INSERT INTO VideoTable (filename, width, height, clip_duration, is_interpretable, "
            + "filesize, timestamp, exposure_time, import_id, event_id, md5, time_created, title, comment, xxh3, id) "
            + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            -1, out stmt);
        assert(res == Sqlite.OK);
        
        var time_created = now_sec();
        
        res = stmt.bind_text(1, video_row.filepath);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(2, video_row.width);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(3, video_row.height);
        assert(res == Sqlite.OK);
        res = stmt.bind_double(4, video_row.clip_duration);
        assert(res == Sqlite.OK);
        res = stmt.bind_int(5, (video_row.is_interpretable) ? 1 : 0);
        assert(res == Sqlite.OK);       
        res = stmt.bind_int64(6, video_row.filesize);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(7, video_row.timestamp.to_unix());
        assert(res == Sqlite.OK);
        if (video_row.exposure_time == null) {
            stmt.bind_null(8);
        } else {
            res = stmt.bind_int64(8, video_row.exposure_time.to_unix());
        }
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(9, video_row.import_id.id);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(10, EventID.INVALID);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(11, video_row.md5);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(12, time_created);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(13, video_row.title);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(14, video_row.comment);
        assert(res == Sqlite.OK);
        res = stmt.bind_text(15, video_row.xxh3);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(16, id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE) {
            if (res != Sqlite.CONSTRAINT)
                throw_error("VideoTable.add", res);

            return VideoID();
        }
        
        // fill in ignored fields with database values
        video_row.video_id = VideoID(id);
        video_row.event_id = EventID();
        video_row.time_created = time_created;
        video_row.flags = 0;
        
        return video_row.video_id;
    }
    
    public bool drop_event(EventID event_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE VideoTable SET event_id = ? WHERE event_id = ?", -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, EventID.INVALID);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, event_id.id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE) {
            fatal("VideoTable.drop_event", res);
            
            return false;
        }
        
        return true;
    }

    public VideoRow? get_row(VideoID video_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2(
            "SELECT filename, width, height, clip_duration, is_interpretable, filesize, timestamp, "
            + "exposure_time, import_id, event_id, md5, time_created, rating, title, backlinks, "
            + "time_reimported, flags, comment, xxh3 FROM VideoTable WHERE id=?", 
            -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, video_id.id);
        assert(res == Sqlite.OK);
        
        if (stmt.step() != Sqlite.ROW)
            return null;
        
        VideoRow row = new VideoRow();
        row.video_id = video_id;
        row.filepath = stmt.column_text(0);
        row.width = stmt.column_int(1);
        row.height = stmt.column_int(2);
        row.clip_duration = stmt.column_double(3);
        row.is_interpretable = (stmt.column_int(4) == 1);
        row.filesize = stmt.column_int64(5);
        if (stmt.column_type(6) == Sqlite.NULL) {
            row.exposure_time = null;
        } else {
            row.exposure_time = new DateTime.from_unix_utc(stmt.column_int64(6));
        }
        row.import_id.id = stmt.column_int64(8);
        row.event_id.id = stmt.column_int64(9);
        row.md5 = stmt.column_text(10);
        row.time_created = stmt.column_int64(11);
        row.rating = Rating.unserialize(stmt.column_int(12));
        row.title = stmt.column_text(13);
        row.backlinks = stmt.column_text(14);
        row.time_reimported = stmt.column_int64(15);
        row.flags = stmt.column_int64(16);
        row.comment = stmt.column_text(17);
        row.xxh3 = stmt.column_text(18);
        
        return row;
    }
    
    // The XXH3 of the contents of every video of the library, of any state (online, offline, in the trash)
    public Gee.HashSet<string> get_all_xxh3() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT xxh3 FROM VideoTable WHERE xxh3 IS NOT NULL", -1, out stmt);
        assert(res == Sqlite.OK);
        
        Gee.HashSet<string> all = new Gee.HashSet<string>();
        while ((res = stmt.step()) == Sqlite.ROW)
            all.add(stmt.column_text(0));
        
        return all;
    }
    
    public Gee.ArrayList<VideoRow?> get_all() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2(
            "SELECT id, filename, width, height, clip_duration, is_interpretable, filesize, "
            + "timestamp, exposure_time, import_id, event_id, md5, time_created, rating, title, "
            + "backlinks, time_reimported, flags, comment, xxh3 FROM VideoTable", 
            -1, out stmt);
        assert(res == Sqlite.OK);
        
        Gee.ArrayList<VideoRow?> all = new Gee.ArrayList<VideoRow?>();
        
        while ((res = stmt.step()) == Sqlite.ROW) {
            VideoRow row = new VideoRow();
            row.video_id.id = stmt.column_int64(0);
            row.filepath = stmt.column_text(1);
            row.width = stmt.column_int(2);
            row.height = stmt.column_int(3);
            row.clip_duration = stmt.column_double(4);
            row.is_interpretable = (stmt.column_int(5) == 1);
            row.filesize = stmt.column_int64(6);
            row.timestamp = new DateTime.from_unix_utc(stmt.column_int64(7));
            if (stmt.column_type(8) == Sqlite.NULL) {
                row.exposure_time = null;
            } else {
                row.exposure_time = new DateTime.from_unix_utc(stmt.column_int64(8));
            }
                row.import_id.id = stmt.column_int64(9);
            row.event_id.id = stmt.column_int64(10);
            row.md5 = stmt.column_text(11);
            row.time_created = stmt.column_int64(12);
            row.rating = Rating.unserialize(stmt.column_int(13));
            row.title = stmt.column_text(14);
            row.backlinks = stmt.column_text(15);
            row.time_reimported = stmt.column_int64(16);
            row.flags = stmt.column_int64(17);
            row.comment = stmt.column_text(18);
            row.xxh3 = stmt.column_text(19);
            
            all.add(row);
        }
        
        return all;
    }
    
    // Gives a row that has no XXH3 its hash; false if it had one (or does not exist).
    public bool set_xxh3(VideoID video_id, string xxh3) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE VideoTable SET xxh3 = ? WHERE id = ? AND xxh3 IS NULL",
            -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_text(1, xxh3);
        assert(res == Sqlite.OK);
        res = stmt.bind_int64(2, video_id.id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            fatal("VideoTable.set_xxh3", res);
        
        return db.changes() > 0;
    }
    
    public void set_filepath(VideoID video_id, string filepath) throws DatabaseError {
        update_text_by_id_2(video_id.id, "filename", filepath);
    }
    
    public void set_title(VideoID video_id, string? new_title) throws DatabaseError {
       update_text_by_id_2(video_id.id, "title", new_title != null ? new_title : "");
    }
    
    public void set_comment(VideoID video_id, string? new_comment) throws DatabaseError {
       update_text_by_id_2(video_id.id, "comment", new_comment != null ? new_comment : "");
    }
    
    public void set_exposure_time(VideoID video_id, DateTime time) throws DatabaseError {
        update_int64_by_id_2(video_id.id, "exposure_time", time.to_unix());
    }

    public void set_rating(VideoID video_id, Rating rating) throws DatabaseError {
        update_int64_by_id_2(video_id.id, "rating", rating.serialize());
    }

    public void set_flags(VideoID video_id, uint64 flags) throws DatabaseError {
        update_int64_by_id_2(video_id.id, "flags", (int64) flags);
    }

    public void update_backlinks(VideoID video_id, string? backlinks) throws DatabaseError {
        update_text_by_id_2(video_id.id, "backlinks", backlinks != null ? backlinks : "");
    }
    
    public void update_is_interpretable(VideoID video_id, bool is_interpretable) throws DatabaseError {
        update_int_by_id_2(video_id.id, "is_interpretable", (is_interpretable) ? 1 : 0);
    }

    public bool set_event(VideoID video_id, EventID event_id) {
        return update_int64_by_id(video_id.id, "event_id", event_id.id);
    }

    public void remove_by_file(File file) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM VideoTable WHERE filename=?", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_text(1, file.get_path());
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("VideoTable.remove_by_file", res);
    }
    
    public void remove(VideoID videoID) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM VideoTable WHERE id=?", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_int64(1, videoID.id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("VideoTable.remove", res);
    }
    
    public bool is_video_stored(File file) {
        return get_id(file).is_valid();
    }
    
    public VideoID get_id(File file) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT ID FROM VideoTable WHERE filename=?", -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_text(1, file.get_path());
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        
        return (res == Sqlite.ROW) ? VideoID(stmt.column_int64(0)) : VideoID();
    }

    public Gee.ArrayList<VideoID?> get_videos() throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id FROM VideoTable", -1, out stmt);
        assert(res == Sqlite.OK);

        Gee.ArrayList<VideoID?> video_ids = new Gee.ArrayList<VideoID?>();
        for (;;) {
            res = stmt.step();
            if (res == Sqlite.DONE) {
                break;
            } else if (res != Sqlite.ROW) {
                throw_error("VideoTable.get_videos", res);
            }
            
            video_ids.add(VideoID(stmt.column_int64(0)));
        }
        
        return video_ids;
    }
    
    // A row is matched on the hash of the algorithm that it has: by its XXH3 if it has one, and
    // otherwise by its MD5 (a legacy row, see LegacyHashes).
    private Sqlite.Statement get_duplicate_stmt(File? file, ContentHashes? hashes) {
        bool have_hashes = hashes != null && !hashes.is_empty();
        assert(file != null || have_hashes);
        
        string sql = "SELECT id FROM VideoTable WHERE";
        bool first = true;
        
        if (file != null) {
            sql += " filename=?";
            first = false;
        }
        
        if (have_hashes && hashes.xxh3 != null) {
            sql += first ? " xxh3=?" : " OR xxh3=?";
            first = false;
        }
        
        if (have_hashes && hashes.md5 != null)
            sql += first ? " (xxh3 IS NULL AND md5=?)" : " OR (xxh3 IS NULL AND md5=?)";
        
        Sqlite.Statement stmt;
        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        
        int col = 1;
        
        if (file != null) {
            res = stmt.bind_text(col++, file.get_path());
            assert(res == Sqlite.OK);
        }
        
        if (have_hashes && hashes.xxh3 != null) {
            res = stmt.bind_text(col++, hashes.xxh3);
            assert(res == Sqlite.OK);
        }
        
        if (have_hashes && hashes.md5 != null) {
            res = stmt.bind_text(col++, hashes.md5);
            assert(res == Sqlite.OK);
        }
        
        return stmt;
    }

    public bool has_duplicate(File? file, ContentHashes? hashes) {
        Sqlite.Statement stmt = get_duplicate_stmt(file, hashes);
        int res = stmt.step();
        
        if (res == Sqlite.DONE) {
            // not found
            return false;
        } else if (res == Sqlite.ROW) {
            // at least one found
            return true;
        } else {
            fatal("VideoTable.has_duplicate", res);
        }
        
        return false;
    }
    
    public VideoID[] get_duplicate_ids(File? file, ContentHashes? hashes) {
        Sqlite.Statement stmt = get_duplicate_stmt(file, hashes);
        
        VideoID[] ids = new VideoID[0];

        int res = stmt.step();
        while (res == Sqlite.ROW) {
            ids += VideoID(stmt.column_int64(0));
            res = stmt.step();
        }

        return ids;
    }

    // The ids of all the rows with the events they are in, ordered by event and then id, which is the
    // order get_event_source_ids() returns the rows of one event in. One scan of the index on event_id.
    public void get_event_ids_of_all(out int64[] event_ids, out int64[] ids) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT event_id, id FROM VideoTable ORDER BY event_id, id", -1, out stmt);
        assert(res == Sqlite.OK);
        
        event_ids = new int64[1024];
        ids = new int64[1024];
        int count = 0;
        for (;;) {
            res = stmt.step();
            if (res == Sqlite.DONE) {
                break;
            } else if (res != Sqlite.ROW) {
                fatal("get_event_ids_of_all", res);
                
                break;
            }
            
            if (count == event_ids.length) {
                event_ids.resize(count * 2);
                ids.resize(count * 2);
            }
            
            event_ids[count] = stmt.column_int64(0);
            ids[count] = stmt.column_int64(1);
            count++;
        }
        
        event_ids.length = count;
        ids.length = count;
    }
    
    public Gee.ArrayList<string> get_event_source_ids(EventID event_id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id FROM VideoTable WHERE event_id = ?", -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, event_id.id);
        assert(res == Sqlite.OK);
        
        Gee.ArrayList<string> result = new Gee.ArrayList<string>();
        for(;;) {
            res = stmt.step();
            if (res == Sqlite.DONE) {
                break;
            } else if (res != Sqlite.ROW) {
                fatal("get_event_source_ids", res);

                break;
            }
            
            result.add(VideoID.upgrade_video_id_to_source_id(VideoID(stmt.column_int64(0))));
        }
        
        return result;
    }
    
    public void set_timestamp(VideoID video_id, DateTime timestamp) throws DatabaseError {
        update_int64_by_id_2(video_id.id, "timestamp", timestamp.to_unix());
    }

    public static void upgrade_for_unset_timestamp() throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("UPDATE VideoTable SET exposure_time = NULL WHERE exposure_time = '0'", -1, out stmt);
        assert(res == Sqlite.OK);
        res = stmt.step();
        if (res != Sqlite.DONE) {
            throw_error("VideoTable.upgrade_for_unset_timestamp", res);
        }
    }

    public static void clean_comments() throws DatabaseError {
        var result = db.exec("UPDATE VideoTable SET comment = regexp_replace('^charset=\\w+\\s*', comment, '') WHERE comment like 'charset=%'");
        if (result != Sqlite.OK) {
            throw_error("Cleaning comments from charset", result);
        }
    }

}

