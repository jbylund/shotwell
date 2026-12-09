/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Limits the bytes that are held by work that has been started but is not finished.
//
// A producer thread calls acquire() with the size of what it has produced, and blocks while too
// much is still held. Whoever finishes with that data calls release() with the same size, from
// any thread. A request is always granted when nothing is held, so one item that is larger than the
// whole limit cannot block for ever.
public class ByteBudget {
    private Mutex mutex = Mutex();
    private Cond cond = Cond();
    private int64 limit;
    private int64 held = 0;

    public ByteBudget(int64 limit) {
        this.limit = limit;
    }

    // Waits while too much is held, and holds `bytes`. With a cancellable, the wait stops when it is cancelled: false,
    // nothing held.
    public bool acquire(int64 bytes, Cancellable? cancellable = null) {
        // a cancel wakes the wait. Connected and disconnected without the lock: connect() runs the handler at once if
        // the cancellable is cancelled already, and disconnect() waits for a handler that runs.
        ulong woken = (cancellable != null) ? cancellable.connect(wake) : 0;
        bool granted = true;
        mutex.lock();
        while (held > 0 && held + bytes > limit) {
            if (cancellable != null && cancellable.is_cancelled()) {
                granted = false;
                
                break;
            }
            cond.wait(mutex);
        }
        if (granted)
            held += bytes;
        mutex.unlock();
        if (woken != 0)
            cancellable.disconnect(woken);
        
        return granted;
    }
    
    private void wake() {
        mutex.lock();
        cond.broadcast();
        mutex.unlock();
    }
    
    public void release(int64 bytes) {
        mutex.lock();
        held -= bytes;
        cond.broadcast();
        mutex.unlock();
    }

    public int64 get_held() {
        mutex.lock();
        int64 result = held;
        mutex.unlock();

        return result;
    }
}

// The bytes of one file in a ByteBudget. They are given back once, by release() or when the hold is freed.
public class BudgetHold {
    private ByteBudget budget;
    private int64 bytes;
    private int held = 0;

    public BudgetHold(ByteBudget budget, int64 bytes) {
        this.budget = budget;
        this.bytes = bytes;
    }

    // Waits until the bytes are free. False if the cancellable was cancelled first: nothing is held.
    public bool acquire(Cancellable? cancellable = null) {
        if (!budget.acquire(bytes, cancellable))
            return false;

        AtomicInt.set(ref held, 1);

        return true;
    }

    public void release() {
        if (AtomicInt.compare_and_exchange(ref held, 1, 0))
            budget.release(bytes);
    }

    ~BudgetHold() {
        release();
    }
}
