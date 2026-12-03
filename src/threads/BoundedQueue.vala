/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A first-in first-out queue of at most `capacity` items, for handing work from one stage of a
// pipeline to the next.
//
// put() blocks while the queue is full and take() blocks while it is empty, so a fast stage cannot
// run ahead of a slow one by more than the capacity.
//
// The producer calls close() when it has no more items. take() then hands out what is left and
// returns null after that. Items must therefore be of a type that can be null (objects).
public class BoundedQueue<G> {
    private Mutex mutex = Mutex();
    private Cond not_full = Cond();
    private Cond not_empty = Cond();
    // created in the constructor: a field initializer would run before the type of G is known
    private Gee.LinkedList<G> items;
    private int capacity;
    private bool closed = false;

    public BoundedQueue(int capacity) {
        assert(capacity > 0);

        this.capacity = capacity;
        this.items = new Gee.LinkedList<G>();
    }

    public int size {
        get {
            mutex.lock();
            int result = items.size;
            mutex.unlock();

            return result;
        }
    }

    // Blocks while the queue is full. A producer that closes the queue must not put after that.
    public void put(G item) {
        mutex.lock();
        while (!closed && items.size >= capacity)
            not_full.wait(mutex);
        assert(!closed);

        items.add(item);
        not_empty.signal();
        mutex.unlock();
    }

    // Blocks while the queue is empty and open. Returns null when the queue is closed and empty.
    public G? take() {
        mutex.lock();
        while (!closed && items.size == 0)
            not_empty.wait(mutex);

        G? result = null;
        if (items.size > 0) {
            result = items.remove_at(0);
            not_full.signal();
        }
        mutex.unlock();

        return result;
    }

    // No more items will be put. What is queued can still be taken.
    public void close() {
        mutex.lock();
        closed = true;
        not_empty.broadcast();
        not_full.broadcast();
        mutex.unlock();
    }
}
