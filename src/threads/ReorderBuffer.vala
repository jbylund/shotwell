/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Puts the results of work that finishes in any order back into the order the work was started in.
//
// Each piece of work gets a sequence number when it is started: 0, 1, 2 and so on, one number
// once. Its thread calls put() with the number and the result, in any order. One consumer takes
// the results in the order of the numbers.
//
// The thread that hands out the numbers calls wait_for_room() before it hands out the next one,
// so that the results that wait for a slow piece of work are limited, and close() with the number
// of numbers it handed out; after the last one, take() returns null. Results must therefore be of
// a type that can be null (objects).
//
// A consumer that must not block (a main loop) sets an arrival function: it is called when the next
// number arrives, and after close(), and the consumer then takes with take_until() and a deadline
// that has passed.
public delegate void ReorderArrivalFunc();

public class ReorderBuffer<G> {
    private Mutex mutex = Mutex();
    private Cond arrived = Cond();
    private Cond advanced = Cond();

    // slots[i] is the result of the sequence number next + i; null until it has arrived. Created in the
    // constructor: a field initializer would run before the type of G is known
    private Gee.ArrayList<G?> slots;
    private int64 next = 0;
    private int64 total = -1;

    // called with the mutex held, on the thread that made the next number take-able
    private ReorderArrivalFunc? arrival_func = null;

    public ReorderBuffer() {
        slots = new Gee.ArrayList<G?>();
    }

    // The function is called with the lock of the buffer held: it must not call into the buffer.
    public void set_arrival_func(owned ReorderArrivalFunc? func) {
        mutex.lock();
        arrival_func = (owned) func;
        mutex.unlock();
    }

    // Blocks while `sequence` is `room` or more ahead of the next number to be taken. For the thread that
    // hands out the numbers, in order: then at most `room` numbers are out at a time, and put() can be used
    // by threads that finish in any order without waiting.
    public void wait_for_room(int64 sequence, int64 room) {
        assert(room > 0);

        mutex.lock();
        while (sequence >= next + room)
            advanced.wait(mutex);
        mutex.unlock();
    }

    // The result of `sequence`, which must not be null. A number arrives once, and not after it was taken.
    public void put(int64 sequence, G item) {
        assert(item != null);

        mutex.lock();
        assert(sequence >= next && (total < 0 || sequence < total));

        int index = (int) (sequence - next);
        while (slots.size <= index)
            slots.add(null);
        assert(slots[index] == null);

        slots[index] = item;
        arrived.broadcast();
        if (index == 0 && arrival_func != null)
            arrival_func();
        mutex.unlock();
    }

    // Blocks until the next number has arrived. Returns null after the last one (see close()).
    public G? take() {
        bool timed_out;

        return take_until(int64.MAX, out timed_out);
    }

    // Like take(), but gives up when the monotonic clock (get_monotonic_time()) reaches
    // deadline_us: timed_out is then true and the result null. For a consumer that has something
    // else to do when the next number is slow, such as handing on what it already has.
    public G? take_until(int64 deadline_us, out bool timed_out) {
        timed_out = false;

        mutex.lock();
        for (;;) {
            if (total >= 0 && next >= total) {
                mutex.unlock();

                return null;
            }

            if (slots.size > 0 && slots[0] != null) {
                G? result = slots.remove_at(0);
                next++;
                advanced.broadcast();
                mutex.unlock();

                return result;
            }

            if (deadline_us == int64.MAX) {
                arrived.wait(mutex);
            } else if (!arrived.wait_until(mutex, deadline_us)) {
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
}
