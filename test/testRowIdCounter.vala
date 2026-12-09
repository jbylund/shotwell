// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// RowIdCounter: ids handed out from several threads are unique and larger than any the table had, a row inserted with
// one of them gets it, and an id that was handed out and not inserted is not handed out again

const int THREADS = 8;
const int PER_THREAD = 1000;

Sqlite.Database open_table() {
    Sqlite.Database db;
    assert(Sqlite.Database.open_v2(":memory:", out db) == Sqlite.OK);
    assert(db.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)") == Sqlite.OK);
    for (int i = 1; i <= 5; i++)
        assert(db.exec("INSERT INTO t (name) VALUES ('before %d')".printf(i)) == Sqlite.OK);

    return db;
}

int64 largest(Sqlite.Database db) {
    Sqlite.Statement stmt;
    assert(db.prepare_v2("SELECT MAX(id) FROM t", -1, out stmt) == Sqlite.OK);

    return (stmt.step() == Sqlite.ROW) ? stmt.column_int64(0) : 0;
}

void ids_from_threads_are_unique_and_new() {
    Sqlite.Database db = open_table();
    int64 before = largest(db);
    var counter = new RowIdCounter(before);

    var taken = new int64[THREADS * PER_THREAD];
    var threads = new Thread<bool>[THREADS];
    for (int t = 0; t < THREADS; t++) {
        int offset = t * PER_THREAD;
        threads[t] = new Thread<bool>("reserve", () => {
            for (int i = 0; i < PER_THREAD; i++)
                taken[offset + i] = counter.reserve();

            return true;
        });
    }
    foreach (Thread<bool> thread in threads)
        assert(thread.join());

    var seen = new Gee.HashSet<int64?>((v) => { return (uint) v; }, (a, b) => { return a == b; });
    foreach (int64 id in taken) {
        assert(id > before);
        assert(seen.add(id));
    }
}

void a_row_gets_its_id_and_a_gap_is_not_reused() {
    Sqlite.Database db = open_table();
    var counter = new RowIdCounter(largest(db));

    // handed out and never inserted: a gap
    int64 gap = counter.reserve();
    // inserted, out of the order they were handed out in
    int64 second = counter.reserve();
    int64 first = counter.reserve();
    assert(db.exec("INSERT INTO t (id, name) VALUES (%s, 'first')".printf(first.to_string())) == Sqlite.OK);
    assert(db.exec("INSERT INTO t (id, name) VALUES (%s, 'second')".printf(second.to_string())) == Sqlite.OK);

    Sqlite.Statement stmt;
    assert(db.prepare_v2("SELECT name FROM t WHERE id = %s".printf(first.to_string()), -1, out stmt) == Sqlite.OK);
    assert(stmt.step() == Sqlite.ROW && stmt.column_text(0) == "first");

    // the next id is past all of them, the gap included
    int64 next = counter.reserve();
    assert(next > gap && next > first && next > second);
}

void an_empty_table_starts_at_one() {
    var counter = new RowIdCounter(0);
    assert(counter.reserve() == 1);
}

int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/row-id-counter/threads", ids_from_threads_are_unique_and_new);
    Test.add_func("/row-id-counter/rows", a_row_gets_its_id_and_a_gap_is_not_reused);
    Test.add_func("/row-id-counter/empty", an_empty_table_starts_at_one);

    return Test.run();
}
