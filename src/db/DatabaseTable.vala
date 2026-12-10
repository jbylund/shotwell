/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

public errordomain DatabaseError {
    ERROR,
    BACKING,
    MEMORY,
    ABORT,
    LIMITS,
    TYPESPEC
}

public abstract class DatabaseTable {
    /*** 
     * This number should be incremented every time any database schema is altered.
     * 
     * NOTE: Adding or removing tables or removing columns do not need a new schema version, because
     * tables are created on demand and tables and columns are easily ignored when already present.
     * However, the change should be noted in upgrade_database() as a comment.
     ***/
    public const int SCHEMA_VERSION = 26;

    protected static Sqlite.Database db;

    private static int in_transaction = 0;
    
    // The statements prepared once and run again (statement_of()), by their SQL text, and the thread that may use them
    private static HashTable<string, Sqlite.Statement>? kept = null;
    private static void* main_thread = null;

    public string table_name = null;

    static Gee.HashMap<string, Regex> regex_map;

    private static void regexp_replace(Sqlite.Context context, Sqlite.Value[] args) {
        var pattern = args[0].to_text();
        if (pattern == null) {
            context.result_error("Missing regular expression", Sqlite.ERROR);
            return;
        }

        var text = args[1].to_text();
        if (text == null) {
            return;
        }

        var replacement = args[2].to_text();
        if (replacement == null) {
            context.result_value(args[1]);
            return;
        }
        
        Regex re;
        if (regex_map == null) {
            regex_map = new Gee.HashMap<string, Regex>();
        }
        if (regex_map.has_key(pattern)) {
            re = regex_map[pattern];
        } else {
            try {
                re = new Regex(pattern, RegexCompileFlags.DEFAULT, RegexMatchFlags.DEFAULT);
                regex_map[pattern] = re;
            } catch (Error err) {
                context.result_error("Invalid pattern: %s".printf(err.message), Sqlite.ERROR);
                return;
            }
        }

        try {
            var result = re.replace(text, -1, 0, replacement, RegexMatchFlags.DEFAULT);
            context.result_text(result);
        } catch (Error err) {
            context.result_error("Replacement failed: %s".printf(err.message), Sqlite.ERROR);
        }
    }

    [CCode (cname="SQLITE_DETERMINISTIC", cheader_filename="sqlite3.h")]
    extern static int SQLITE_DETERMINISTIC;

    private static void prepare_db(string filename) {
        // the statements of a connection go before it
        kept = null;
        main_thread = (void*) Thread.self<void*>();
        
        // Open DB.
        int res = Sqlite.Database.open_v2(filename, out db, Sqlite.OPEN_READWRITE | Sqlite.OPEN_CREATE, 
            null);

        db.create_function("regexp_replace", 3, Sqlite.UTF8 | SQLITE_DETERMINISTIC, null,
            DatabaseTable.regexp_replace, null, null);

        if (res != Sqlite.OK)
            AppWindow.panic(_("Unable to open/create photo database %s: error code %d").printf(filename,
                res));
        
        // Check if we have write access to database.
        if (filename != Db.IN_MEMORY_NAME) {
            try {
                File file_db = File.new_for_path(filename);
                FileInfo info = file_db.query_info(FileAttribute.ACCESS_CAN_WRITE, FileQueryInfoFlags.NONE);
                if (!info.get_attribute_boolean(FileAttribute.ACCESS_CAN_WRITE))
                    AppWindow.panic(_("Unable to write to photo database file:\n %s").printf(filename));
            } catch (Error e) {
                AppWindow.panic(_("Error accessing database file:\n %s\n\nError was: \n%s").printf(filename,
                    e.message));
            }
        }

        unowned string? sql_debug = Environment.get_variable
                                                         ("SHOTWELL_SQL_DEBUG");

        if (sql_debug != null && sql_debug != "") {
            db.trace (on_trace);
        }
    }

    public static void on_trace (string message) {
        debug ("SQLITE: %s", message);
    }

    public static void init(string filename) {
        // Open DB.
        prepare_db(filename);
        
        // Try a query to make sure DB is intact; if not, try to use the backup
        Sqlite.Statement stmt;
        int res = db.prepare_v2("CREATE TABLE IF NOT EXISTS VersionTable ("
            + "id INTEGER PRIMARY KEY, "
            + "schema_version INTEGER, "
            + "app_version TEXT, "
            + "user_data TEXT NULL"
            + ")", -1, out stmt);

        // Query on db failed, copy over backup and open it
        if(res != Sqlite.OK) {
            db = null;
            
            string backup_path = filename + ".bak";

            try {
                File src = File.new_for_commandline_arg(backup_path);
                File dest = File.new_for_commandline_arg(filename);
                src.copy(dest,
                         FileCopyFlags.OVERWRITE |
                         FileCopyFlags.ALL_METADATA);
                prepare_db(filename);
            } catch (Error error) {
                AppWindow.panic(_("Unable to restore photo database %s").printf(error.message));
            }
        }

        // disable synchronized commits for performance reasons ... this is not vital, hence we
        // don't error out if this fails
        res = db.exec("PRAGMA synchronous=OFF");
        if (res != Sqlite.OK)
            warning("Unable to disable synchronous mode", res);
#if BENCHMARK
        bench_set_pragmas();
#endif
    }
    
#if BENCHMARK
    // The settings that SHOTWELL_BENCHMARK_SQL_PRAGMAS names, such as "journal_mode=WAL;cache_size=-65536", each as
    // the connection reads it back after init() set it; null when the variable is not set. For measurements only. It
    // has no initializer: a static field's initializer runs when the class is first used, which can be after init().
    public static string? bench_pragmas;

    private static void bench_set_pragmas() {
        string? list = Environment.get_variable("SHOTWELL_BENCHMARK_SQL_PRAGMAS");
        if (list == null || list == "")
            return;
        string[] read_back = {};
        foreach (string setting in list.split(";")) {
            setting = setting.strip();
            if (setting == "")
                continue;
            string name = setting.split("=")[0].strip();
            int res = db.exec("PRAGMA " + setting);
            if (res != Sqlite.OK)
                error("PRAGMA %s: [%d] %s", setting, res, db.errmsg());
            Sqlite.Statement stmt;
            res = db.prepare_v2("PRAGMA " + name, -1, out stmt);
            assert(res == Sqlite.OK);
            read_back += "%s=%s".printf(name, stmt.step() == Sqlite.ROW ? stmt.column_text(0) : "");
        }
        bench_pragmas = string.joinv(";", read_back);
        message("SHOTWELL_BENCHMARK_SQL_PRAGMAS: %s", bench_pragmas);
    }

    [CCode (has_target = false)]
    private delegate int SqlTraceFunc(uint type, void* context, void* p, void* x);

    [CCode (cname = "sqlite3_trace_v2")]
    private static extern int sqlite3_trace_v2(Sqlite.Database db, uint mask, SqlTraceFunc? callback, void* context);

    private const uint SQLITE_TRACE_STMT = 0x01;
    private const int SQLITE_STMTSTATUS_RUN = 6;

    // For the benchmark's result: from here to bench_stop_sql_counts(), the commits and the statements run on the
    // connection (SqlCounts)
    public static void bench_start_sql_counts() {
        SqlCounts.start();
        db.commit_hook(() => {
            AtomicInt.inc(ref SqlCounts.commits);

            return 0;
        });
        sqlite3_trace_v2(db, SQLITE_TRACE_STMT, on_sql_trace, null);
    }

    // The transactions open on the connection (begin_transaction() not yet committed)
    public static int bench_transaction_depth() {
        return in_transaction;
    }
    
    public static void bench_stop_sql_counts() {
        sqlite3_trace_v2(db, 0, null, null);
        db.commit_hook(null);
    }

    // A statement starts to run: `p` is the statement, `x` its SQL text. A statement that has not run before
    // (SQLITE_STMTSTATUS_RUN counts the runs that ended in a reset) was prepared for this run.
    private static int on_sql_trace(uint type, void* context, void* p, void* x) {
        if (type == SQLITE_TRACE_STMT) {
            unowned Sqlite.Statement stmt = (Sqlite.Statement) p;
            SqlCounts.ran((string) x, stmt.status((Sqlite.StatementStatus) SQLITE_STMTSTATUS_RUN) == 0);
        }

        return 0;
    }
#endif

    public static void terminate() {
        // freeing the database closes it; sqlite3_close() fails while a statement of it is left
        kept = null;
        db = null;
    }
    
    // XXX: errmsg() is global, and so this will not be accurate in a threaded situation
    protected static void fatal(string op, int res) {
        error("%s: [%d] %s", op, res, db.errmsg());
    }
    
    // XXX: errmsg() is global, and so this will not be accurate in a threaded situation
    protected static void warning(string op, int res) {
        GLib.warning("%s: [%d] %s", op, res, db.errmsg());
    }
    
    protected void set_table_name(string table_name) {
        this.table_name = table_name;
    }
    
    // The ids of the rows of the table (of photos or of videos) whose file is at `path`, or whose contents have the
    // hash `xxh3` or `md5`. Contents are the same when their hash is the row's: by the row's XXH3 if it has one, and
    // otherwise by its MD5 (a legacy row, see LegacyHashes), as ContentHashes.matches() compares two hashes; the name
    // of the file and its format do not count. So `md5` is only needed when a legacy row could be the same file.
    protected int64[] get_duplicate_row_ids(string? path, string? xxh3, string? md5) {
        assert(path != null || xxh3 != null || md5 != null);
        
        string[] terms = {};
        string[] values = {};
        if (path != null) {
            terms += "filename=?";
            values += path;
        }
        if (xxh3 != null) {
            terms += "xxh3=?";
            values += xxh3;
        }
        if (md5 != null) {
            terms += "(xxh3 IS NULL AND md5=?)";
            values += md5;
        }
        
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = statement_of("SELECT id FROM %s WHERE %s".printf(table_name,
            string.joinv(" OR ", terms)), out own);
        int res;
        for (int i = 0; i < values.length; i++) {
            res = stmt.bind_text(i + 1, values[i]);
            assert(res == Sqlite.OK);
        }
        
        int64[] ids = {};
        while ((res = stmt.step()) == Sqlite.ROW)
            ids += stmt.column_int64(0);
        if (res != Sqlite.DONE)
            fatal("get_duplicate_row_ids %s".printf(table_name), res);
        
        return ids;
    }
    
    // This method will throw an error on an SQLite return code unless it's OK, DONE, or ROW, which
    // are considered normal results.
    protected static void throw_error(string method, int res) throws DatabaseError {
        string msg = "(%s) [%d] - %s".printf(method, res, db.errmsg());
        
        switch (res) {
            case Sqlite.OK:
            case Sqlite.DONE:
            case Sqlite.ROW:
                return;
            
            case Sqlite.PERM:
            case Sqlite.BUSY:
            case Sqlite.READONLY:
            case Sqlite.IOERR:
            case Sqlite.CORRUPT:
            case Sqlite.CANTOPEN:
            case Sqlite.NOLFS:
            case Sqlite.AUTH:
            case Sqlite.FORMAT:
            case Sqlite.NOTADB:
                throw new DatabaseError.BACKING(msg);
            
            case Sqlite.NOMEM:
                throw new DatabaseError.MEMORY(msg);
            
            case Sqlite.ABORT:
            case Sqlite.LOCKED:
            case Sqlite.INTERRUPT:
                throw new DatabaseError.ABORT(msg);
            
            case Sqlite.FULL:
            case Sqlite.EMPTY:
            case Sqlite.TOOBIG:
            case Sqlite.CONSTRAINT:
            case Sqlite.RANGE:
                throw new DatabaseError.LIMITS(msg);
            
            case Sqlite.SCHEMA:
            case Sqlite.MISMATCH:
                throw new DatabaseError.TYPESPEC(msg);
            
            case Sqlite.ERROR:
            case Sqlite.INTERNAL:
            case Sqlite.MISUSE:
            default:
                throw new DatabaseError.ERROR(msg);
        }
    }
    
    protected bool exists_by_id(int64 id) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT id FROM %s WHERE id=?".printf(table_name), -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.ROW && res != Sqlite.DONE)
            fatal("exists_by_id [%s] %s".printf(id.to_string(), table_name), res);
        
        return (res == Sqlite.ROW);
    }
    
    protected bool select_by_id(int64 id, string columns, out Sqlite.Statement stmt) {
        string sql = "SELECT %s FROM %s WHERE id=?".printf(columns, table_name);

        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.bind_int64(1, id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.ROW && res != Sqlite.DONE)
            fatal("select_by_id [%s] %s %s".printf(id.to_string(), table_name, columns), res);
        
        return (res == Sqlite.ROW);
    }
    
    // The statement of `sql`, reset and with no bindings. On the main thread (the one that opened the connection) it is
    // prepared once and kept, and `own` is null; the import runs its statements once per file or per event, and a
    // prepare costs more than the run. On any other thread it is a new statement, held by `own`. A kept statement that
    // is not run to its end holds its read until the next statement_of() resets it. SQLite prepares a kept statement
    // again by itself when the schema has changed (prepare_v2()).
    protected static unowned Sqlite.Statement statement_of(string sql, out Sqlite.Statement? own) {
        own = null;
        if ((void*) Thread.self<void*>() != main_thread) {
            int res = db.prepare_v2(sql, -1, out own);
            assert(res == Sqlite.OK);
            
            return own;
        }
        
        if (kept == null)
            kept = new HashTable<string, Sqlite.Statement>(str_hash, str_equal);
        unowned Sqlite.Statement? stmt = kept.lookup(sql);
        if (stmt != null) {
            stmt.reset();
            stmt.clear_bindings();
            
            return stmt;
        }
        
        Sqlite.Statement prepared;
        int res = db.prepare_v2(sql, -1, out prepared);
        assert(res == Sqlite.OK);
        unowned Sqlite.Statement result = prepared;
        kept.insert(sql, (owned) prepared);
        
        return result;
    }
    
    // Caller needs to bind value #1 before calling execute_update_by_id()
    private unowned Sqlite.Statement prepare_update_by_id(int64 id, string column, out Sqlite.Statement? own) {
#if BENCHMARK
        BenchCounters.SignalCounts.hit("sql UPDATE %s.%s".printf(table_name, column));
#endif
        unowned Sqlite.Statement stmt = statement_of("UPDATE %s SET %s=? WHERE id=?".printf(table_name, column),
            out own);
        
        int res = stmt.bind_int64(2, id);
        assert(res == Sqlite.OK);
        
        return stmt;
    }
    
    private bool execute_update_by_id(Sqlite.Statement stmt) {
        int res = stmt.step();
        if (res != Sqlite.DONE) {
            fatal("execute_update_by_id", res);
            
            return false;
        }
        
        return true;
    }
    
    protected bool update_text_by_id(int64 id, string column, string text) {
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = prepare_update_by_id(id, column, out own);
        
        int res = stmt.bind_text(1, text);
        assert(res == Sqlite.OK);
        
        return execute_update_by_id(stmt);
    }
    
    protected void update_text_by_id_2(int64 id, string column, string text) throws DatabaseError {
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = prepare_update_by_id(id, column, out own);
        
        int res = stmt.bind_text(1, text);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("DatabaseTable.update_text_by_id_2 %s.%s".printf(table_name, column), res);
    }
    
    protected bool update_int_by_id(int64 id, string column, int value) {
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = prepare_update_by_id(id, column, out own);
        
        int res = stmt.bind_int(1, value);
        assert(res == Sqlite.OK);
        
        return execute_update_by_id(stmt);
    }

    protected void update_int_by_id_2(int64 id, string column, int value) throws DatabaseError {
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = prepare_update_by_id(id, column, out own);
        
        int res = stmt.bind_int(1, value);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("DatabaseTable.update_int_by_id_2 %s.%s".printf(table_name, column), res);
    }

    protected bool update_int64_by_id(int64 id, string column, int64 value) {
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = prepare_update_by_id(id, column, out own);
        
        int res = stmt.bind_int64(1, value);
        assert(res == Sqlite.OK);
        
        return execute_update_by_id(stmt);
    }
    
    protected void update_int64_by_id_2(int64 id, string column, int64 value) throws DatabaseError {
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = prepare_update_by_id(id, column, out own);
        
        int res = stmt.bind_int64(1, value);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("DatabaseTable.update_int64_by_id_2 %s.%s".printf(table_name, column), res);
    }

    protected void update_double_by_id_2(int64 id, string column, double value) throws DatabaseError {
        Sqlite.Statement? own;
        unowned Sqlite.Statement stmt = prepare_update_by_id(id, column, out own);

        int res = stmt.bind_double(1, value);
        assert(res == Sqlite.OK);

        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("DatabaseTable.update_double_by_id_2 %s.%s".printf(table_name, column), res);
    }

    protected void delete_by_id(int64 id) throws DatabaseError {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("DELETE FROM %s WHERE id=?".printf(table_name), -1, out stmt);
        assert(res == Sqlite.OK);

        res = stmt.bind_int64(1, id);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            throw_error("%s.remove".printf(table_name), res);
    }
    
    public static bool has_column(string table_name, string column_name) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("PRAGMA table_info(%s)".printf(table_name), -1, out stmt);
        assert(res == Sqlite.OK);
        
        for (;;) {
            res = stmt.step();
            if (res == Sqlite.DONE) {
                break;
            } else if (res != Sqlite.ROW) {
                fatal("has_column %s".printf(table_name), res);
                
                break;
            } else {
                string column = stmt.column_text(1);
                if (column != null && column == column_name)
                    return true;
            }
        }
        
        return false;
    }
    
    public static bool has_table(string table_name) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("PRAGMA table_info(%s)".printf(table_name), -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.step();

        return (res != Sqlite.DONE);
    }
    
    public static bool add_column(string table_name, string column_name, string column_constraints) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("ALTER TABLE %s ADD COLUMN %s %s".printf(table_name, column_name,
            column_constraints), -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.DONE) {
            critical("Unable to add column %s %s %s: (%d) %s", table_name, column_name, column_constraints,
                res, db.errmsg());
            
            return false;
        }
        
        return true;
    }
    
    // This method will only add the column if a table exists (relying on the table object
    // to build a new one when first referenced) and only if the column does not exist.  In essence,
    // it's a cleaner way to run has_table(), has_column(), and add_column().
    public static bool ensure_column(string table_name, string column_name, string column_constraints,
        string upgrade_msg) {
        if (!has_table(table_name) || has_column(table_name, column_name))
            return true;
        
        message("%s", upgrade_msg);
        
        return add_column(table_name, column_name, column_constraints);
    }
    
    // The first column of every row of a query without parameters, as integers (NULL is 0)
    public static Gee.ArrayList<int64?> query_int64s(string sql) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2(sql, -1, out stmt);
        assert(res == Sqlite.OK);
        
        Gee.ArrayList<int64?> values = new Gee.ArrayList<int64?>();
        while ((res = stmt.step()) == Sqlite.ROW)
            values.add(stmt.column_int64(0));
        
        if (res != Sqlite.DONE)
            fatal("query_int64s", res);
        
        return values;
    }
    
    // Adds the XXH3 hash columns of a table that has them (see docs/xxhash-migration-plan.md). A
    // row's XXH3 column is NULL until the row has been hashed; the rows of a table that have no
    // XXH3 yet are the "legacy" rows, which can only be matched by their MD5. Fatal on failure,
    // like creating the table.
    protected static void add_hash_columns(string table_name, string[] columns) {
        foreach (string column in columns) {
            if (!ensure_column(table_name, column, "TEXT",
                "%s: adding %s column".printf(table_name, column)))
                fatal("add %s to %s".printf(column, table_name), db.errcode());
        }
    }
    
    // CREATE INDEX IF NOT EXISTS; a failure is not fatal because the index only speeds up queries.
    protected static void ensure_index(string sql) {
        Sqlite.Statement stmt;
        int res = db.prepare_v2(sql, -1, out stmt);
        if (res != Sqlite.OK) {
            warning("Unable to prepare \"%s\"".printf(sql), res);
            
            return;
        }
        
        res = stmt.step();
        if (res != Sqlite.DONE)
            warning("Unable to create an index with \"%s\"".printf(sql), res);
    }
    
    public int get_row_count() {
        Sqlite.Statement stmt;
        int res = db.prepare_v2("SELECT COUNT(id) AS RowCount FROM %s".printf(table_name), -1, out stmt);
        assert(res == Sqlite.OK);
        
        res = stmt.step();
        if (res != Sqlite.ROW) {
            critical("Unable to retrieve row count on %s: (%d) %s", table_name, res, db.errmsg());
            
            return 0;
        }
        
        return stmt.column_int(0);
    }
    
    // This is not thread-safe.
    public static void begin_transaction() {
        if (in_transaction++ != 0)
            return;
        
        Sqlite.Statement? own;
        int res = statement_of("BEGIN TRANSACTION", out own).step();
        assert(res == Sqlite.DONE);
    }
    
    // This is not thread-safe.
    public static void commit_transaction() throws DatabaseError {
        assert(in_transaction > 0);
        if (--in_transaction != 0)
            return;
        
        Sqlite.Statement? own;
        int res = statement_of("COMMIT TRANSACTION", out own).step();
        if (res != Sqlite.DONE)
            throw_error("commit_transaction", res);
    }
}

