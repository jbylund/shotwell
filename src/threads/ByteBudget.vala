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

    public void acquire(int64 bytes) {
        mutex.lock();
        while (held > 0 && held + bytes > limit)
            cond.wait(mutex);
        held += bytes;
        mutex.unlock();
    }

    // Like acquire(), but stops waiting when the cancellable is cancelled: it returns false and
    // nothing is held. The wait looks at the cancellable every 100 ms.
    public bool acquire_or_cancel(int64 bytes, Cancellable cancellable) {
        mutex.lock();
        while (held > 0 && held + bytes > limit) {
            if (cancellable.is_cancelled()) {
                mutex.unlock();
                
                return false;
            }
            
            cond.wait_until(mutex, get_monotonic_time() + 100 * 1000);
        }
        held += bytes;
        mutex.unlock();
        
        return true;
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

// The bytes of one file in a ByteBudget. They are given back by release(), or when the hold is
// freed, whichever comes first, and only once, so a file that is dropped on the way cannot keep
// them.
public class BudgetHold {
    private ByteBudget budget;
    private int64 bytes;
    private int held = 0;

    public BudgetHold(ByteBudget budget, int64 bytes) {
        this.budget = budget;
        this.bytes = bytes;
    }

    // Waits until the bytes are free. False if the cancellable was cancelled first: nothing is held.
    public bool acquire(Cancellable cancellable) {
        if (!budget.acquire_or_cancel(bytes, cancellable))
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
