// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// What the import's transaction of a tick (ImportCommit) counts on, with SQLite itself: a row that breaks a constraint
// of its table undoes its own statement only, and the rows before it and after it in the transaction are committed.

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
    Test.run();
}
