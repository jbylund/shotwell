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
//
// abort() is for cancellation and for an error in either stage: it wakes every thread that waits,
// drops what is queued, and makes every later put() and take() throw the error. It is safe to call
// from any thread, any number of times (the first error is the one that is thrown).
public class BoundedQueue<G> {
    private Mutex mutex = Mutex();
    private Cond not_full = Cond();
    private Cond not_empty = Cond();
    // created in the constructor: a field initializer would run before the type of G is known
    private Gee.LinkedList<G> items;
    private int capacity;
    private bool closed = false;

    // the error is kept in pieces: a GLib.Error must not be thrown from several threads at once
    private bool failed = false;
    private Quark failure_domain;
    private int failure_code;
    private string failure_message;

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

    // Blocks while the queue is full. Throws the error of abort(), or IOError.CLOSED when close()
    // has been called: a producer that closes the queue must not put after that.
    public void put(G item) throws Error {
        mutex.lock();
        while (!failed && !closed && items.size >= capacity)
            not_full.wait(mutex);

        if (failed) {
            Error error = make_error();
            mutex.unlock();

            throw error;
        }

        if (closed) {
            mutex.unlock();

            throw new IOError.CLOSED("The queue is closed");
        }

        items.add(item);
        not_empty.signal();
        mutex.unlock();
    }

    // Blocks while the queue is empty and open. Returns null when the queue is closed and empty.
    // Throws the error of abort().
    public G? take() throws Error {
        mutex.lock();
        while (!failed && !closed && items.size == 0)
            not_empty.wait(mutex);

        if (failed) {
            Error error = make_error();
            mutex.unlock();

            throw error;
        }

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

    // Everybody who waits, and everybody who comes later, gets the error. The queued items are
    // dropped.
    public void abort(Error error) {
        mutex.lock();
        if (!failed) {
            failed = true;
            failure_domain = error.domain;
            failure_code = error.code;
            failure_message = error.message;
            items.clear();
        }
        not_empty.broadcast();
        not_full.broadcast();
        mutex.unlock();
    }

    // call with the mutex held
    private Error make_error() {
        return new Error.literal(failure_domain, failure_code, failure_message);
    }
}
