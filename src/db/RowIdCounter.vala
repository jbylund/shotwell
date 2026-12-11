/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Hands out the ids of the rows of a table, so that a row's id can be known before the row exists (the import's
// workers write a photo's thumbnails, which are named after its id, before the main thread makes its row). Every
// insert into the table takes its id from the counter: an insert that let SQLite choose (max(id) + 1) could take an
// id that is handed out and not yet inserted. An id that is handed out and never inserted is a gap, and ids are not
// reused. Any thread.
public class RowIdCounter {
    private Mutex mutex = Mutex();
    private int64 next;

    // `largest` is the largest id the table has (0 when it is empty)
    public RowIdCounter(int64 largest) {
        next = largest + 1;
    }

    public int64 reserve() {
        mutex.lock();
        int64 id = next++;
        mutex.unlock();

        return id;
    }
}
