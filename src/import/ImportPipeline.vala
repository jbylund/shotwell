/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// How the import uses threads
//
// Each import has one pipeline with threads of its own that only pass files on. The library decides about each
// file in one place, the main context, in the order of the files.
//
//   dispatcher, 1 thread    Numbers the items in their order. Waits while an item is `window` or more ahead of the
//                           next outcome to be taken. Runs the prepare function of a lazy item (a camera downloads
//                           its files there, one unit at a time and in order).
//   readers, a pool of N    Read each member of a unit once into memory and hash it. The bytes are held in the
//                           ByteBudget. A member above the stages' `large_bytes` is not held: they stream it.
//   workers, a pool of M    ImportStages.analyze(), a pure function of the bytes, then ImportStages.write(). Neither
//                           may use the library's collections or database, or wait for the main context.
//   reorder buffer          Puts the outcomes back into the order of the files.
//   main context            deliver(): gives the outcomes that are there to the committer (ImportCommit), for a
//                           tick budget at a time, while the committer is ready for them (the hand-over has room),
//                           and tells it when each tick ends (the committer writes a tick's rows in one transaction).
//
// An item waits for a slot before each pool: at most 3N are in the read stage and 3M in the work stage, a read that
// waits for a work slot included. A reader gives back its read slot in one place, whatever happens to the item.
// Nothing after the dispatcher waits for the window, so the next outcome can always be made. Memory is bounded three
// times: the bytes of files by the budget, the files that are out by the slots and the window, and the photos that
// wait for the observers by the hand-over (ImportHandOver), which holds the window back when it is full.
//
// A worker writes a file under the id its row is to have (PhotoTable.reserve_id()) and gives it to the
// ImportJournal. If the committer does not import the file, it deletes what the import made for it, and nothing else.
//
// Cancel: every item still gets an outcome, in its place (IOError.CANCELLED for the ones not done), and nothing
// stays held in the budget or in a slot. After the last outcome the pipeline joins its thread and frees its pools.
//
// A class with no base class that a thread is the first to use must be registered on the main thread first
// (TypeRegistration.register_types_used_by_threads()); a -Dbenchmark build stops the process if it is not.

// Makes the files of a unit that does not exist yet, on the thread that gives the files their order: may give the
// item the read of each member (ImportItem.facts), or throws. See ImportItem.lazy().
public delegate void ImportPrepareFunc<S, A, W>(ImportItem<S, A, W> item, Cancellable cancellable) throws Error;

// One unit of an import, from the source that gives it to its outcome: one file, or a file and the files that go
// with it (the JPEG of a RAW+JPEG pair), the first one first. `source` (of the type S) names the members; the
// stages add the read of each member (`facts`), the analysis (A), the record of what was written (W) or the error.
//
// Each field is written by one stage before the item goes to the next stage, and is read only after that (the locks
// of the pools' queues and of the reorder buffer make the writes visible). The dispatcher writes `sequence` and what
// `prepare` makes, a reader `facts`, a worker `analysis` and `written`, any stage that fails `error`; the committer
// only reads.
public class ImportItem<S, A, W> {
    public ImportPrepareFunc<S, A, W>? prepare = null;
    public int64 sequence = -1;
    internal ByteBudget? budget = null;
    public S source;
    // The read of each member, in the members' order; a member that is not read has none. The bytes are let go
    // (FileFacts.release()) once the unit is written.
    public FileFacts?[] facts = {};
    public A? analysis = null;
    public W? written = null;
    public Error? error = null;
    
    public ImportItem(S source) {
        this.source = source;
    }
    
    // A unit that is made by `prepare` when the ones before it have been given. If prepare throws, the unit has an
    // outcome with that error.
    public ImportItem.lazy(owned ImportPrepareFunc<S, A, W> prepare, S source) {
        this.prepare = (owned) prepare;
        this.source = source;
    }
    
    public FileFacts? facts_of(int member) {
        return (member < facts.length) ? facts[member] : null;
    }
    
    // For prepare: a hold of `bytes` in the budget; null if the cancellable was cancelled first. The hold goes with the
    // read of the first member.
    public BudgetHold? reserve(int64 bytes, Cancellable cancellable) {
        assert(budget != null);
        
        BudgetHold hold = new BudgetHold(budget, bytes);
        
        return hold.acquire(cancellable) ? hold : null;
    }
    
    public bool is_success() {
        return error == null;
    }
}

public delegate void ImportOutcomeFunc<S, A, W>(ImportItem<S, A, W> item);
public delegate bool ImportReadyFunc();
public delegate void ImportTickFunc();

#if BENCHMARK || STAGE_COUNTS
// For the benchmark: the most items at once in each stage of the import, and the most bytes held. An item is in a
// stage from when the stage before it starts to give it on (a wait for room included) until it is given on or has
// its outcome.
public class ImportStageCounts {
    public static int reading = 0;
    public static int most_reading = 0;
    public static int working = 0;
    public static int most_working = 0;
    // the units made by a prepare function (a camera's downloads) that a reader has not read yet
    public static int unread = 0;
    public static int most_unread = 0;
    // in KB, as the budget held them just after a stage took some
    public static int most_kb = 0;
    // in the hand-over (ImportHandOver): the most sources held, the most of them not reported yet, and the most KB
    // of the previews of those not reported
    public static int most_handed = 0;
    public static int most_unreported = 0;
    public static int most_preview_kb = 0;
    
    public static void enter(ref int count, ref int most) {
        raise(ref most, AtomicInt.add(ref count, 1) + 1);
    }
    
    public static void raise(ref int most, int now) {
        for (;;) {
            int seen = AtomicInt.get(ref most);
            if (now <= seen || AtomicInt.compare_and_exchange(ref most, seen, now))
                return;
        }
    }
    
    public static void leave(ref int count) {
        AtomicInt.add(ref count, -1);
    }
}
#endif

// What a kind of import does with a file whose bytes are in memory. S is what its source knows about a file, A what
// the import knows from the bytes, W the record of what it wrote. analyze() and write() run on many worker threads.
public abstract class ImportStages<S, A, W> : Object {
    // The members of the unit that `source` names, in their order (at least one), and the path of each. Called from the
    // reader threads.
    public abstract int member_count(S source);
    public abstract string member_path(S source, int member);
    
    public abstract A analyze(ImportItem<S, A, W> item) throws Error;
    
    // A member above this many bytes is streamed (stream_member()) and not held; 0 holds every member
    public int64 large_bytes { get; set; default = 0; }
    
    public bool is_large(int64 size) {
        return large_bytes > 0 && size > large_bytes;
    }
    
    // Whether a member after the first is to be read too, asked once the first is read. Called from the reader threads.
    public virtual bool wants_member(ImportItem<S, A, W> item, int member) {
        return true;
    }
    
    // Reads a member above `large_bytes` in blocks and hashes it. The facts have no contents (FileFacts.copy). Called
    // from the reader threads.
    public virtual FileFacts stream_member(ImportItem<S, A, W> item, int member, string path, bool with_md5,
        Cancellable cancellable) throws Error {
        return BufferedFileReader.stream(path, null, with_md5, cancellable);
    }
    
    // Writes what the import writes for the file, with its bytes still in memory, and returns the record of it. A write
    // that throws leaves nothing behind.
    public abstract W? write(ImportItem<S, A, W> item, A analysis) throws Error;
}

// The stages of the import (the threads at the top of this file), without knowing what is imported. A file that
// fails is an outcome with an error, not a gap. Take the outcomes with deliver(), or take_outcome() on a thread.
public class ImportPipeline<S, A, W> : Object {
    private ImportStages<S, A, W> stages;
    private int read_thread_count;
    private int work_thread_count;
    private ByteBudget budget;
    private bool with_md5;
    
    // A pool's queue has no bound: an item takes one of 3N read slots before it goes to the readers, and one of 3M
    // work slots before it goes to the workers, so that at most 2N items wait for a reader and 2M for a worker
    private ThreadPool<ImportItem<S, A, W>>? readers = null;
    private ThreadPool<ImportItem<S, A, W>>? workers = null;
    private ByteBudget read_slots;
    private ByteBudget work_slots;
    private ReorderBuffer<ImportItem<S, A, W>> results;
    private int64 window;
    private Cancellable cancellable;
    
    private ImportItem<S, A, W>?[] to_dispatch;
    private Thread<bool> dispatcher;
    private bool started = false;

    private ImportOutcomeFunc<S, A, W>? deliver_func = null;
    private ImportReadyFunc? ready_func = null;
    private ImportTickFunc? tick_end_func = null;
    private int deliver_held = 0;
    private MainContext? deliver_context = null;
    private int deliver_priority;
    private int64 deliver_tick_us;
    private int deliver_scheduled = 0;
    private bool delivered_all = false;
    
    public ImportPipeline(ImportStages<S, A, W> stages, int read_threads, int work_threads, int64 budget_bytes,
        bool with_md5 = false) {
        assert(read_threads >= 1 && work_threads >= 1);
        
        this.stages = stages;
        this.read_thread_count = read_threads;
        this.work_thread_count = work_threads;
        this.budget = new ByteBudget(budget_bytes);
        this.with_md5 = with_md5;
    }
    
    public void start(Gee.List<ImportItem<S, A, W>> items, Cancellable? cancellable = null) {
        assert(!started);
        started = true;
        this.cancellable = (cancellable != null) ? cancellable : new Cancellable();
        
        read_slots = new ByteBudget(3 * read_thread_count);
        work_slots = new ByteBudget(3 * work_thread_count);
        // The window is not in the reorder buffer: its put() would wait in a worker, which could block the next file.
        // It holds the items in the stages and the outcomes that wait while the main context does other work (a flush
        // of the hand-over): a window of the slots alone stops the dispatcher, and the workers wait, at each such pause.
        window = 8 * (read_thread_count + work_thread_count) + 32;
        results = new ReorderBuffer<ImportItem<S, A, W>>();
        
        try {
            workers = new ThreadPool<ImportItem<S, A, W>>.with_owned_data(work, work_thread_count, true);
            readers = new ThreadPool<ImportItem<S, A, W>>.with_owned_data(read, read_thread_count, true);
        } catch (ThreadError err) {
            error("Unable to start the threads of the import: %s", err.message);
        }
        
        to_dispatch = new ImportItem<S, A, W>?[items.size];
        for (int ctr = 0; ctr < items.size; ctr++)
            to_dispatch[ctr] = items[ctr];
        dispatcher = new Thread<bool>("import-dispatch", dispatch_loop);
    }
    
    // Gives the outcomes, in order, to `func` on `context` (the default main context if null), at `priority`, for at
    // most `tick_us` at a time. Call it once, after start(), instead of take_outcome(). While `ready` says no, no
    // outcome is given until resume_delivery(), and the window holds the files back. `tick_end` is called at the end of
    // each tick that gave an outcome, before the main loop runs anything else.
    public void deliver(owned ImportOutcomeFunc<S, A, W> func, MainContext? context = null,
        int priority = Priority.DEFAULT, int64 tick_us = 10000, owned ImportReadyFunc? ready = null,
        owned ImportTickFunc? tick_end = null) {
        assert(started && deliver_func == null);

        deliver_func = (owned) func;
        ready_func = (owned) ready;
        tick_end_func = (owned) tick_end;
        deliver_context = context;
        deliver_priority = priority;
        deliver_tick_us = tick_us;
        results.set_arrival_func(schedule_delivery);
        schedule_delivery();
    }

    public int64 get_outcome_window() {
        return window;
    }

    // The delivery goes on if `ready` said no; call it on the context of the delivery
    public void resume_delivery() {
        if (AtomicInt.compare_and_exchange(ref deliver_held, 1, 0))
            schedule_delivery();
    }

    private void schedule_delivery() {
        if (!AtomicInt.compare_and_exchange(ref deliver_scheduled, 0, 1))
            return;

        IdleSource source = new IdleSource();
        source.set_priority(deliver_priority);
        source.set_callback(deliver_some);
        source.attach(deliver_context);
    }

    private bool deliver_some() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_PIPELINE_DELIVERY); bench_scope.start();
#endif
        AtomicInt.set(ref deliver_scheduled, 0);
        if (delivered_all)
            return Source.REMOVE;

        bool delivered = false;
        bool ended = false;
        bool again = deliver_tick(ref delivered, ref ended);
        // the tick ends here, whatever ended it
        if (delivered && tick_end_func != null)
            tick_end_func();
        if (ended)
            end_delivery();

        return again;
    }

    // Gives outcomes until the tick's budget is spent, `ready` says no, no outcome is there yet, or the last one has been
    // given (`ended`). True if the delivery goes on in the next tick.
    private bool deliver_tick(ref bool delivered, ref bool ended) {
        int64 deadline = get_monotonic_time() + deliver_tick_us;
        for (;;) {
            if (ready_func != null && !ready_func()) {
                AtomicInt.set(ref deliver_held, 1);

                return false;
            }

            bool timed_out;
            ImportItem<S, A, W>? outcome = results.take_until(0, out timed_out);
            if (timed_out)
                return false;

            if (outcome == null) {
                ended = true;

                return false;
            }

            deliver_func(outcome);
            delivered = true;

            if (get_monotonic_time() > deadline)
                return AtomicInt.compare_and_exchange(ref deliver_scheduled, 0, 1);
        }
    }

    private void end_delivery() {
        delivered_all = true;
        results.set_arrival_func(null);
        join();
        deliver_func = null;
        ready_func = null;
        tick_end_func = null;
    }

    public ImportItem<S, A, W>? take_outcome() {
        return results.take();
    }
    
    public void join() {
        if (!started)
            return;
        
        // every read is pushed to the workers before the readers are done
        dispatcher.join();
        ThreadPool.free((owned) readers, false, true);
        ThreadPool.free((owned) workers, false, true);
        started = false;
    }
    
    public int64 get_bytes_held() {
        return budget.get_held();
    }
    
    private bool dispatch_loop() {
        int64 count = 0;
        for (int ctr = 0; ctr < to_dispatch.length; ctr++) {
            ImportItem<S, A, W> item = (owned) to_dispatch[ctr];
            assert(item.sequence < 0 && item.facts.length == 0 && item.error == null);
            item.sequence = count++;
            results.wait_for_room(item.sequence, window);
            
            if (item.prepare != null) {
                try {
                    cancellable.set_error_if_cancelled();
                    item.budget = budget;
                    item.prepare(item, cancellable);
#if BENCHMARK || STAGE_COUNTS
                    count_bytes();
                    ImportStageCounts.enter(ref ImportStageCounts.unread, ref ImportStageCounts.most_unread);
#endif
                } catch (Error err) {
                    give_up(item, err);
                    
                    continue;
                }
            }
            
#if BENCHMARK || STAGE_COUNTS
            ImportStageCounts.enter(ref ImportStageCounts.reading, ref ImportStageCounts.most_reading);
#endif
            try {
                take_slot(read_slots);
            } catch (Error err) {
#if BENCHMARK || STAGE_COUNTS
                if (item.prepare != null)
                    ImportStageCounts.leave(ref ImportStageCounts.unread);
                ImportStageCounts.leave(ref ImportStageCounts.reading);
#endif
                give_up(item, err);
                
                continue;
            }
            push(readers, item);
        }
        
        results.close(count);
        
        return true;
    }
    
    // Waits for one of `slots`; throws if the pipeline is cancelled first
    private void take_slot(ByteBudget slots) throws Error {
        if (!slots.acquire(1, cancellable))
            cancellable.set_error_if_cancelled();
    }
    
    private void push(ThreadPool<ImportItem<S, A, W>> pool, ImportItem<S, A, W> item) {
        try {
            pool.add(item);
        } catch (ThreadError err) {
            error("Unable to give a file of the import to its threads: %s", err.message);
        }
    }
    
    // The item's outcome is `err`, and it holds nothing
    private void give_up(ImportItem<S, A, W> item, Error err) {
        foreach (FileFacts? read in item.facts) {
            if (read != null)
                read.release();
        }
        item.facts = {};
        item.error = err;
        results.put(item.sequence, item);
    }
    
    // A task of the readers: reads the item's members and hashes them, then gives it to the workers. The item keeps
    // its read slot while it waits for a work slot.
    private void read(owned ImportItem<S, A, W> item) {
        try {
            try {
                read_members(item);
            } finally {
#if BENCHMARK || STAGE_COUNTS
                if (item.prepare != null)
                    ImportStageCounts.leave(ref ImportStageCounts.unread);
#endif
            }
#if BENCHMARK || STAGE_COUNTS
            ImportStageCounts.enter(ref ImportStageCounts.working, ref ImportStageCounts.most_working);
#endif
            if (!work_slots.acquire(1, cancellable)) {
#if BENCHMARK || STAGE_COUNTS
                ImportStageCounts.leave(ref ImportStageCounts.working);
#endif
                cancellable.set_error_if_cancelled();
            }
            push(workers, item);
        } catch (Error err) {
            give_up(item, err);
        } finally {
#if BENCHMARK || STAGE_COUNTS
            ImportStageCounts.leave(ref ImportStageCounts.reading);
#endif
            read_slots.release(1);
        }
    }
    
    private void read_members(ImportItem<S, A, W> item) throws Error {
        int members = stages.member_count(item.source);
        if (item.facts.length == 0) {
            int64 others = 0;
            for (int member = 1; member < members; member++) {
                int64 size = BufferedFileReader.size_of(stages.member_path(item.source, member));
                if (!stages.is_large(size))
                    others += size;
            }
            FileFacts?[] reads = new FileFacts?[members];
            string first = stages.member_path(item.source, 0);
            if (stages.is_large(BufferedFileReader.size_of(first))) {
                // the hold of the others; freeing it gives it back if the stream throws
                BudgetHold? hold = (others > 0) ? new BudgetHold(budget, others) : null;
                if (hold != null && !hold.acquire(cancellable))
                    throw new IOError.CANCELLED("%s: cancelled while waiting for room", first);
                reads[0] = stages.stream_member(item, 0, first, with_md5, cancellable);
                reads[0].hold = hold;
            } else {
                reads[0] = BufferedFileReader.read(first, with_md5, budget, cancellable, others);
            }
#if BENCHMARK || STAGE_COUNTS
            count_bytes();
#endif
            item.facts = (owned) reads;
        }
        for (int member = 0; member < item.facts.length; member++) {
            if (item.facts[member] != null && item.facts[member].hashes == null)
                BufferedFileReader.hash(item.facts[member], with_md5 && member == 0, cancellable);
        }
        for (int member = 1; member < members; member++) {
            if (item.facts[member] == null && stages.wants_member(item, member))
                item.facts[member] = read_member(item, member);
        }
        
        assert(item.facts.length == stages.member_count(item.source));
        foreach (FileFacts? read in item.facts)
            assert(read == null || read.hashes != null);
    }
    
#if BENCHMARK || STAGE_COUNTS
    private void count_bytes() {
        ImportStageCounts.raise(ref ImportStageCounts.most_kb, (int) (budget.get_held() / 1024));
    }
#endif
    
    // A member after the first, as BufferedFileReader.read_member() reads it: one that cannot be read has no facts,
    // and only a cancel throws
    private FileFacts? read_member(ImportItem<S, A, W> item, int member) throws Error {
        string path = stages.member_path(item.source, member);
        if (!stages.is_large(BufferedFileReader.size_of(path)))
            return BufferedFileReader.read_member(path, cancellable);
        
        try {
            return stages.stream_member(item, member, path, false, cancellable);
        } catch (Error err) {
            if (err is IOError.CANCELLED)
                throw err;
            
            debug("Not reading %s with the file it goes with: %s", path, err.message);
            
            return null;
        }
    }
    
    // A task of the workers: the analysis and the write. The item keeps the read of each member, without the bytes.
    private void work(owned ImportItem<S, A, W> item) {
        // the analysis and the record are the item's only if both are made
        try {
            cancellable.set_error_if_cancelled();
            A analysis = stages.analyze(item);
            W? written = stages.write(item, analysis);
            item.analysis = analysis;
            item.written = written;
        } catch (Error err) {
            item.error = err;
        }
        
        foreach (FileFacts? read in item.facts) {
            if (read != null)
                read.release();
        }
#if BENCHMARK || STAGE_COUNTS
        ImportStageCounts.leave(ref ImportStageCounts.working);
#endif
        work_slots.release(1);
        results.put(item.sequence, item);
    }
}
