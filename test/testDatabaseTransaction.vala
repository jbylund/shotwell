// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// What the import's transaction of a tick (ImportCommit) counts on, with SQLite itself: a row that breaks a constraint
// of its table undoes its own statement only, and the rows before it and after it in the transaction are committed.
// And the statements that DatabaseTable keeps (statement_of()): one for each SQL text on the main thread, given out
// reset, and a new one on any other thread.

namespace Db {
    public static unowned string IN_MEMORY_NAME = ":memory:";
}

class AppWindow {
    public static void panic(string args) {}
}

abstract class TestDb : DatabaseTable {
    public static unowned Sqlite.Database get_db() {
        DatabaseTable.init(Db.IN_MEMORY_NAME);
        return DatabaseTable.db;
    }
    
    public static unowned Sqlite.Statement get_statement(string sql, out Sqlite.Statement? own) {
        return DatabaseTable.statement_of(sql, out own);
    }
}

int insert(Sqlite.Database db, int64 id, string filename) {
    Sqlite.Statement stmt;
    assert(db.prepare_v2("INSERT INTO Rows (id, filename) VALUES (?, ?)", -1, out stmt) == Sqlite.OK);
    assert(stmt.bind_int64(1, id) == Sqlite.OK);
    assert(stmt.bind_text(2, filename) == Sqlite.OK);

    return stmt.step();
}

int64 count(Sqlite.Database db) {
    Sqlite.Statement stmt;
    assert(db.prepare_v2("SELECT COUNT(*) FROM Rows", -1, out stmt) == Sqlite.OK);
    assert(stmt.step() == Sqlite.ROW);

    return stmt.column_int64(0);
}

void main(string[] args) {
    Test.init(ref args);
    Test.add_func("/database-transaction/constraint-in-a-tick", () => {
        unowned Sqlite.Database db = TestDb.get_db();
        assert(db.exec("CREATE TABLE Rows (id INTEGER PRIMARY KEY, filename TEXT UNIQUE NOT NULL)") == Sqlite.OK);
        assert(insert(db, 1, "/library/before.jpg") == Sqlite.DONE);

        DatabaseTable.begin_transaction();
        assert(insert(db, 2, "/library/a.jpg") == Sqlite.DONE);
        // the file name that has a row, and the id that has one
        assert(insert(db, 3, "/library/before.jpg") == Sqlite.CONSTRAINT);
        assert(insert(db, 1, "/library/c.jpg") == Sqlite.CONSTRAINT);
        assert(insert(db, 4, "/library/d.jpg") == Sqlite.DONE);
        // a transaction of the tick's own (Tombstone.resurrect(), add_developments()) joins it
        DatabaseTable.begin_transaction();
        assert(insert(db, 5, "/library/e.jpg") == Sqlite.DONE);
        try {
            DatabaseTable.commit_transaction();
            assert(db.get_autocommit() == 0);
            DatabaseTable.commit_transaction();
        } catch (DatabaseError err) {
            error("%s", err.message);
        }

        assert(db.get_autocommit() != 0);
        assert(count(db) == 4);
    });
    Test.add_func("/database-transaction/kept-statement", () => {
        unowned Sqlite.Database db = TestDb.get_db();
        assert(db.exec("CREATE TABLE Kept (id INTEGER PRIMARY KEY, name TEXT)") == Sqlite.OK);
        assert(db.exec("INSERT INTO Kept (id, name) VALUES (1, 'a'), (2, 'b')") == Sqlite.OK);
        string sql = "SELECT name FROM Kept WHERE id = ?";

        Sqlite.Statement? own;
        unowned Sqlite.Statement first = TestDb.get_statement(sql, out own);
        assert(own == null);
        assert(first.bind_int64(1, 1) == Sqlite.OK);
        // stopped before its end: the next one resets it, and its binding is gone
        assert(first.step() == Sqlite.ROW && first.column_text(0) == "a");
        unowned Sqlite.Statement again = TestDb.get_statement(sql, out own);
        assert(own == null && (void*) again == (void*) first);
        assert(again.step() == Sqlite.DONE);
        unowned Sqlite.Statement third = TestDb.get_statement(sql, out own);
        assert((void*) third == (void*) first);
        assert(third.bind_int64(1, 2) == Sqlite.OK);
        assert(third.step() == Sqlite.ROW && third.column_text(0) == "b");

        // another thread gets a statement of its own
        void* other = null;
        Thread<bool> thread = new Thread<bool>("other", () => {
            Sqlite.Statement? mine;
            unowned Sqlite.Statement stmt = TestDb.get_statement(sql, out mine);
            assert(mine != null && (void*) stmt == (void*) mine);
            other = (void*) stmt;
            assert(stmt.bind_int64(1, 1) == Sqlite.OK);
            assert(stmt.step() == Sqlite.ROW && stmt.column_text(0) == "a");

            return true;
        });
        assert(thread.join());
        assert(other != null && other != (void*) first);
    });
    Test.run();
}
