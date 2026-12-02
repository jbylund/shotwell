/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Puts the results of work that finishes in any order back into the order the work was started in.
//
// Each piece of work gets a sequence number when it is started: 0, 1, 2 and so on, one number
// once. Its thread calls put() with the number and the result, or skip() when there is no result
// (the file failed, or was a duplicate). One consumer calls take() and gets the results in the
// order of the numbers, whatever the order of the put() calls. take() blocks until the next
// number has arrived.
//
// With a window (more than 0), put() and skip() block while their number is `window` or more
// ahead of the next one to be taken, so the results that wait for a slow piece of work are limited.
// The window has to be at least the number of threads that put, and the numbers have to be handed
// to the threads in order: the thread of the next number is then never the one that waits.
//
// The producer calls close() with the number of sequence numbers it handed out; take() returns
// null after the last one. Results must therefore be of a type that can be null (objects).
// abort() is for cancellation and for errors, as in BoundedQueue.
//
// A consumer that must not block (a main loop) sets an arrival function: it is called when the next
// number arrives, and after close() and abort(), and the consumer then takes with take_until() and a
// deadline that has passed.
public delegate void ReorderArrivalFunc();

public class ReorderBuffer<G> {
    private class Slot<T> {
        public T? item;
        public bool skipped;

        public Slot(T? item, bool skipped) {
            this.item = item;
            this.skipped = skipped;
        }
    }

    private Mutex mutex = Mutex();
    private Cond arrived = Cond();
    private Cond advanced = Cond();

    // slots[i] is the sequence number next + i; null until it has arrived
    private Gee.ArrayList<Slot<G>?> slots = new Gee.ArrayList<Slot<G>?>();
    private int64 next = 0;
    private int64 window;
    private int64 total = -1;

    private bool failed = false;
    private Quark failure_domain;
    private int failure_code;
    private string failure_message;

    // called with the mutex held, on the thread that made the next number take-able
    private ReorderArrivalFunc? arrival_func = null;

    public ReorderBuffer(int64 window = 0) {
        assert(window >= 0);

        this.window = window;
    }

    // The function is called with the lock of the buffer held: it must not call into the buffer.
    public void set_arrival_func(owned ReorderArrivalFunc? func) {
        mutex.lock();
        arrival_func = (owned) func;
        mutex.unlock();
    }

    // Blocks while `sequence` is `room` or more ahead of the next number to be taken. For the thread that
    // hands out the numbers, in order: then at most `room` numbers are out at a time, and put() can be used
    // without a window, by threads that finish in any order.
    public void wait_for_room(int64 sequence, int64 room) throws Error {
        assert(room > 0);

        mutex.lock();
        while (!failed && sequence >= next + room)
            advanced.wait(mutex);

        if (failed) {
            Error error = make_error();
            mutex.unlock();

            throw error;
        }
        mutex.unlock();
    }

    // Blocks while the number is `window` or more ahead of the next one to be taken.
    public void put(int64 sequence, G item) throws Error {
        place(sequence, new Slot<G>(item, false));
    }

    // Nothing will come for this number: take() goes on to the one after it.
    public void skip(int64 sequence) throws Error {
        place(sequence, new Slot<G>(null, true));
    }

    // Blocks until the next number has arrived. Returns null after the last one (see close()).
    public G? take() throws Error {
        mutex.lock();
        for (;;) {
            if (failed) {
                Error error = make_error();
                mutex.unlock();

                throw error;
            }

            if (total >= 0 && next >= total) {
                mutex.unlock();

                return null;
            }

            if (slots.size > 0 && slots[0] != null) {
                Slot<G> slot = slots.remove_at(0);
                next++;
                advanced.broadcast();

                if (slot.skipped)
                    continue;

                G? result = slot.item;
                mutex.unlock();

                return result;
            }

            arrived.wait(mutex);
        }
    }

    // Like take(), but gives up when the monotonic clock (get_monotonic_time()) reaches
    // deadline_us: timed_out is then true and the result null. For a consumer that has something
    // else to do when the next number is slow, such as handing on what it already has.
    public G? take_until(int64 deadline_us, out bool timed_out) throws Error {
        timed_out = false;
        
        mutex.lock();
        for (;;) {
            if (failed) {
                Error error = make_error();
                mutex.unlock();
                
                throw error;
            }
            
            if (total >= 0 && next >= total) {
                mutex.unlock();
                
                return null;
            }
            
            if (slots.size > 0 && slots[0] != null) {
                Slot<G> slot = slots.remove_at(0);
                next++;
                advanced.broadcast();
                
                if (slot.skipped)
                    continue;
                
                G? result = slot.item;
                mutex.unlock();
                
                return result;
            }
            
            if (!arrived.wait_until(mutex, deadline_us)) {
                // the clock may have been reached while the number arrived: look once more
                if (slots.size > 0 && slots[0] != null)
                    continue;
                
                timed_out = true;
                mutex.unlock();
                
                return null;
            }
        }
    }
    
    // The numbers handed out are 0 to count - 1, and no more will come.
    public void close(int64 count) {
        mutex.lock();
        total = count;
        arrived.broadcast();
        if (arrival_func != null)
            arrival_func();
        mutex.unlock();
    }

    // Everybody who waits, and everybody who comes later, gets the error. What is held is dropped.
    public void abort(Error error) {
        mutex.lock();
        if (!failed) {
            failed = true;
            failure_domain = error.domain;
            failure_code = error.code;
            failure_message = error.message;
            slots.clear();
        }
        arrived.broadcast();
        advanced.broadcast();
        if (arrival_func != null)
            arrival_func();
        mutex.unlock();
    }

    // The sequence number that take() waits for next, for tests and logging
    public int64 get_next() {
        mutex.lock();
        int64 result = next;
        mutex.unlock();

        return result;
    }

    private void place(int64 sequence, Slot<G> slot) throws Error {
        mutex.lock();
        while (!failed && window > 0 && sequence >= next + window)
            advanced.wait(mutex);

        if (failed) {
            Error error = make_error();
            mutex.unlock();

            throw error;
        }

        if (sequence < next || (total >= 0 && sequence >= total)) {
            mutex.unlock();

            throw new IOError.INVALID_ARGUMENT("Sequence number %s is not expected",
                sequence.to_string());
        }

        int index = (int) (sequence - next);
        while (slots.size <= index)
            slots.add(null);

        if (slots[index] != null) {
            mutex.unlock();

            throw new IOError.INVALID_ARGUMENT("Sequence number %s arrived twice",
                sequence.to_string());
        }

        slots[index] = slot;
        arrived.broadcast();
        if (index == 0 && arrival_func != null)
            arrival_func();
        mutex.unlock();
    }

    // call with the mutex held
    private Error make_error() {
        return new Error.literal(failure_domain, failure_code, failure_message);
    }
}
