/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// How the import uses threads
//
// The import does not use Shotwell's Workers and BackgroundJob to read, analyze and write its files, where a pool
// runs a job and calls back on the main loop, which makes every decision. Each import has one pipeline with threads
// of its own that only pass files on, and one place where the library decides about each file: the main context, in
// the order of the files. Only the listing of the files, before the pipeline starts, is a Workers job
// (ImportListJob).
//
//   dispatcher, 1 thread    Numbers the items in their order. Waits while an item is `window` or more ahead of the
//                           next outcome to be taken. Runs the prepare function of a lazy item: a camera downloads its
//                           files there, one unit at a time and in order. A plain item, files that are there, needs
//                           nothing.
//   readers, N threads      Read each member of a unit once into memory and hash it: the first, and the others (the
//                           JPEG of a pair) if the stages want them. The bytes are held in the ByteBudget. The bytes
//                           of a download are hashed and not read. A member above `large_bytes` is not held: the
//                           stages stream it (ImportStages.stream_member()).
//   workers, M threads      ImportStages.analyze(), a pure function of the bytes, then ImportStages.write(), which
//                           writes the files of the import (the copy into the library, the development of a RAW
//                           file). Neither may use the collections of the library, its database, or anything else
//                           of the main thread, and neither waits for the main context. Then the bytes are let go.
//   reorder buffer          Puts the outcomes back into the order of the files.
//   main context            deliver(): one idle source takes the outcomes that are there, for a tick budget at a
//                           time, and gives them to the committer (BatchImport).
//
// Nothing after the dispatcher waits for the window, so the next outcome can always be made. Memory is bounded
// twice: the bytes of files by the budget, and the files that are out (and so the outcomes that wait) by the window.
//
// One file of a folder import that is copied into the library, from its item to its row:
//
//   1. The listing makes an ImportRequest for it, which nothing changes after that; BatchImport gives the pipeline a
//      plain ImportItem with the request (ImportItem.source), which names the unit's members.
//   2. A reader reads and hashes it into a FileFacts (one for each member of its unit: the RAW file and its JPEG).
//   3. A worker analyzes it (LibraryImportStages.analyze(): an ImportAnalysis of one of five kinds) and, if it is a
//      photo or a video to import, writes its copy into the library, the copy of the camera JPEG of a pair, the
//      development of a RAW file, and its thumbnails, under the id its row is to have (PhotoTable.reserve_id(): the
//      thumbnails are named after it). write() returns the record of it (ImportWritten), whose ImportMadeFiles has
//      each file, and gives each to the import's journal (ImportJournal). A write that fails undoes what it made.
//   4. On the main context, ImportDecision.decide() says what the library makes of it, from the outcome and from
//      what the library has (a duplicate, a photo in the trash or offline, a failure, or a file to import), and
//      BatchImport.apply() does it: a file to import gets its row, with the files and the id of the record.
//   5. For any other decision, and if the row cannot be made, the committer undoes the record: it deletes what the
//      import made for the file, and nothing else.
//
// Cancel: every item still gets an outcome, in its place (IOError.CANCELLED for the ones not done), and nothing
// stays held in the budget. After the last outcome the pipeline joins its threads.
//
// The dispatcher orders only lazy items, which is what a camera needs. A source whose files take long to make but
// can be made at the same time would not be lazy: its items would carry what the readers need to make the bytes
// (as the reads that the prepare function of a download makes carry its bytes), or the readers would run a prepare
// function of a second kind.
//
// A class with no base class that a thread is the first to use must be registered on the main thread first
// (TypeRegistration.register_types_used_by_threads()); a -Dbenchmark build stops the process if it is not.

// Makes the files of a unit that does not exist yet, on the thread that gives the files their order (a camera gives
// its files one at a time, in order): may give the item the read of each member (ImportItem.facts: the bytes of a
// download, which the reader hashes), or throws. See ImportItem.lazy().
public delegate void ImportPrepareFunc<S, A, W>(ImportItem<S, A, W> item, Cancellable cancellable) throws Error;

// One unit of an import, from the source that gives it to its outcome: the one record of it in flight. A unit is
// one file, or a file and the files that go with it (the JPEG of a RAW+JPEG pair): its members, the first one
// first. The source gives what it knows about the unit (`source`, of the type S of the source), which names its
// members (ImportStages.member_count() and member_path()); the stages add what they make of it, the read of each member (`facts`), the analysis (A), the record of
// what was written (W) or the error, and the committer is given the item when the unit is done.
//
// Each field is written by one stage, before the item is put in the queue of the next stage, and is read only after
// that: the dispatcher writes `sequence` and what `prepare` makes, a reader writes `facts` (or hashes the read that
// `prepare` made), a worker writes `analysis`, `written` and `error` (a reader writes `error` for a unit it cannot
// read, and the dispatcher for one that cannot be prepared), and the committer only reads. The locks of the queues
// and of the reorder buffer make the writes of one stage visible to the next.
public class ImportItem<S, A, W> {
    // for a unit that is made when its turn comes; null for one that is there
    public ImportPrepareFunc<S, A, W>? prepare = null;
    // the place of the unit in the enumeration; the pipeline sets it, and the outcomes come back in this order
    public int64 sequence = -1;
    // the budget of the pipeline, while the item is prepared
    internal ByteBudget? budget = null;
    public S source;
    // The read of each member, in the members' order; a member after the first that is not read has none (the
    // stages did not want it, or it could not be read), and a unit that could not be read has no read at all. The
    // bytes are let go of (FileFacts.release()) as soon as the unit has been analyzed and written.
    public FileFacts?[] facts = {};
    // what the stages made of the unit (ImportStages), or why nothing was made
    public A? analysis = null;
    public W? written = null;
    public Error? error = null;
    
    public ImportItem(S source) {
        this.source = source;
    }
    
    // A unit that is made by `prepare` when the ones before it have been given: they are prepared one at a time,
    // in order, and the pipeline reads, analyzes and writes the ones prepared while it prepares the next. If
    // prepare throws, the unit has an outcome with that error, in its place.
    public ImportItem.lazy(owned ImportPrepareFunc<S, A, W> prepare, S source) {
        this.prepare = (owned) prepare;
        this.source = source;
    }
    
    // The read of a member; null if it has none
    public FileFacts? facts_of(int member) {
        return (member < facts.length) ? facts[member] : null;
    }
    
    // For prepare: a hold of `bytes` in the budget of the pipeline, for the contents it is about to make, once
    // there is room; null if the cancellable was cancelled first. The hold goes with the read of the first member.
    public BudgetHold? reserve(int64 bytes, Cancellable cancellable) {
        assert(budget != null);
        
        BudgetHold hold = new BudgetHold(budget, bytes);
        
        return hold.acquire(cancellable) ? hold : null;
    }
    
    public bool is_success() {
        return error == null;
    }
}

// Takes one item that is done on the main context of ImportPipeline.deliver().
public delegate void ImportOutcomeFunc<S, A, W>(ImportItem<S, A, W> item);

// What a kind of import does with a file whose bytes are in memory: S is what its source knows about a file
// (ImportItem.source), A what the import knows from the bytes, W the record of what it wrote. analyze() and
// write() are called from the worker threads, many at a time, and must not share anything that is not safe to
// share. They are given the item with its read (ImportItem.facts).
public abstract class ImportStages<S, A, W> : Object {
    // The members of the unit that `source` names, in their order (at least one), and the path of each: the files
    // that a reader reads, for a unit whose reads prepare did not make. Called from the reader threads.
    public abstract int member_count(S source);
    public abstract string member_path(S source, int member);
    
    // Makes everything that is known from the file: a pure function of the facts. Throws for a file that
    // cannot be imported.
    public abstract A analyze(ImportItem<S, A, W> item) throws Error;
    
    // Whether a member after the first (the JPEG of a pair) is to be read too: asked by a reader when it has read
    // and hashed the first member. Called from the reader threads.
    public virtual bool wants_member(ImportItem<S, A, W> item, int member) {
        return true;
    }
    
    // Reads a member above the size that the pipeline holds in memory, in blocks, and hashes it; the stages may write
    // it where it goes as it is read. The facts have no contents (FileFacts.copy). Called from the reader threads.
    public virtual FileFacts stream_member(ImportItem<S, A, W> item, int member, string path, bool with_md5,
        Cancellable cancellable) throws Error {
        return BufferedFileReader.stream(path, null, with_md5, cancellable);
    }
    
    // Writes what the import writes for the file, with its bytes still in memory (the copy into the library, the
    // thumbnails, the developed image of a RAW file), and returns the record of it. A write that throws leaves
    // nothing behind: the outcome has only the error.
    public abstract W? write(ImportItem<S, A, W> item, A analysis) throws Error;
}

// The stages of the import (the threads at the top of this file), without knowing what is imported. A file that
// fails is an outcome with an error, not a gap, so the committer sees it in its place. The outcomes are taken on a
// main context (deliver()) or by a thread that may wait (take_outcome(), for tests and the headless driver).
public class ImportPipeline<S, A, W> : Object {
    private ImportStages<S, A, W> stages;
    private int read_thread_count;
    private int work_thread_count;
    private ByteBudget budget;
    // a file above this size is streamed (ImportStages.stream_member()), not held; 0: none is
    private int64 large_bytes;
    private bool with_md5;
    
    private BoundedQueue<ImportItem<S, A, W>> read_queue;
    private BoundedQueue<ImportItem<S, A, W>> work_queue;
    private ReorderBuffer<ImportItem<S, A, W>> results;
    // the most files that are out at a time, from the dispatcher to the outcomes not yet taken
    private int64 window;
    private Cancellable cancellable;
    
    // the items that the dispatcher has not handed on yet (start())
    private ImportItem<S, A, W>?[] to_dispatch;
    private Thread<bool> dispatcher;
    private Thread<bool>[] readers;
    private Thread<bool>[] workers;
    private int readers_running = 0;
    private bool started = false;

    // deliver(): the outcomes go to `deliver_func` on `deliver_context`
    private ImportOutcomeFunc<S, A, W>? deliver_func = null;
    private MainContext? deliver_context = null;
    private int deliver_priority;
    private int64 deliver_tick_us;
    private int deliver_scheduled = 0;
    private bool delivered_all = false;
    
    public ImportPipeline(ImportStages<S, A, W> stages, int read_threads, int work_threads, int64 budget_bytes,
        bool with_md5 = false, int64 large_bytes = 0) {
        assert(read_threads >= 1 && work_threads >= 1);
        
        this.stages = stages;
        this.read_thread_count = read_threads;
        this.work_thread_count = work_threads;
        this.budget = new ByteBudget(budget_bytes);
        this.with_md5 = with_md5;
        this.large_bytes = large_bytes;
    }
    
    // Starts the stages and returns. Take the outcomes with take_outcome() until it gives null.
    public void start(Gee.List<ImportItem<S, A, W>> items, Cancellable? cancellable = null) {
        assert(!started);
        started = true;
        this.cancellable = (cancellable != null) ? cancellable : new Cancellable();
        
        // created here and not in a field initializer: the type of A is not known before
        read_queue = new BoundedQueue<ImportItem<S, A, W>>(read_thread_count * 2);
        work_queue = new BoundedQueue<ImportItem<S, A, W>>(work_thread_count * 2);
        // The dispatcher hands out a file only while it is less than `window` after the next outcome to be
        // taken. The window is not in the reorder buffer: its put() would wait in a worker, and the readers
        // finish files out of order, so the next file could be behind the workers that wait for it.
        window = 4 * (read_thread_count + work_thread_count) + 16;
        results = new ReorderBuffer<ImportItem<S, A, W>>();
        
        readers_running = read_thread_count;
        readers = new Thread<bool>[read_thread_count];
        workers = new Thread<bool>[work_thread_count];
        for (int ctr = 0; ctr < work_thread_count; ctr++)
            workers[ctr] = new Thread<bool>("import-work", work_loop);
        for (int ctr = 0; ctr < read_thread_count; ctr++)
            readers[ctr] = new Thread<bool>("import-read", read_loop);
        
        // The dispatcher's own list, which lets go of each item as it hands it on: an item that is done is then
        // held only by whoever was given it, and what the stages made of it (its analysis, its record) goes when
        // the committer is done with it, not at the end of the import. The pipeline keeps nothing of `items`.
        to_dispatch = new ImportItem<S, A, W>?[items.size];
        for (int ctr = 0; ctr < items.size; ctr++)
            to_dispatch[ctr] = items[ctr];
        dispatcher = new Thread<bool>("import-dispatch", dispatch_loop);
    }
    
    // Gives the outcomes, in the order of the files, to `func` on `context` (the default main context if
    // null), at `priority`, for at most `tick_us` at a time before the context runs anything else. Call it
    // once, after start(), instead of taking the outcomes with take_outcome(). The outcomes that wait for
    // the context are at most the window (get_outcome_window()): the dispatcher waits while it is full. After
    // the last outcome the threads are joined.
    public void deliver(owned ImportOutcomeFunc<S, A, W> func, MainContext? context = null,
        int priority = Priority.DEFAULT, int64 tick_us = 10000) {
        assert(started && deliver_func == null);

        deliver_func = (owned) func;
        deliver_context = context;
        deliver_priority = priority;
        deliver_tick_us = tick_us;
        results.set_arrival_func(schedule_delivery);
        // what arrived before the arrival function was set
        schedule_delivery();
    }

    // The most outcomes that wait to be taken while the workers go on
    public int64 get_outcome_window() {
        return window;
    }

    // on any thread, with the lock of the results held when it comes from them
    private void schedule_delivery() {
        if (!AtomicInt.compare_and_exchange(ref deliver_scheduled, 0, 1))
            return;

        IdleSource source = new IdleSource();
        source.set_priority(deliver_priority);
        source.set_callback(deliver_some);
        source.attach(deliver_context);
    }

    // on the context of deliver()
    private bool deliver_some() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_PIPELINE_DELIVERY); bench_scope.start();
#endif
        // an outcome that arrives from here on schedules another call
        AtomicInt.set(ref deliver_scheduled, 0);
        if (delivered_all)
            return Source.REMOVE;

        int64 deadline = get_monotonic_time() + deliver_tick_us;
        for (;;) {
            bool timed_out;
            // a deadline that has passed: take what is there, do not wait
            ImportItem<S, A, W>? outcome = results.take_until(0, out timed_out);
            if (timed_out)
                return Source.REMOVE;

            if (outcome == null) {
                end_delivery();

                return Source.REMOVE;
            }

            deliver_func(outcome);

            if (get_monotonic_time() > deadline) {
                // the rest in another call, unless an arrival has scheduled one already
                return AtomicInt.compare_and_exchange(ref deliver_scheduled, 0, 1)
                    ? Source.CONTINUE : Source.REMOVE;
            }
        }
    }

    private void end_delivery() {
        delivered_all = true;
        results.set_arrival_func(null);
        join();
        // the function may hold the owner of this pipeline
        deliver_func = null;
    }

    // The next item that is done, in the order of the files, waiting for it; null when every file has been given.
    public ImportItem<S, A, W>? take_outcome() {
        return results.take();
    }
    
    // Waits for the threads to end. They end by themselves once every outcome has been taken, or when the
    // import is cancelled and the outcomes have been taken.
    public void join() {
        if (!started)
            return;
        
        dispatcher.join();
        foreach (Thread<bool> reader in readers)
            reader.join();
        foreach (Thread<bool> worker in workers)
            worker.join();
        started = false;
    }
    
    public int64 get_bytes_held() {
        return budget.get_held();
    }
    
    private bool dispatch_loop() {
        int64 count = 0;
        for (int ctr = 0; ctr < to_dispatch.length; ctr++) {
            ImportItem<S, A, W> item = (owned) to_dispatch[ctr];
            // an item is the record of one unit in one run: what the stages write into it is not there yet
            assert(item.sequence < 0 && item.facts.length == 0 && item.error == null);
            item.sequence = count++;
            results.wait_for_room(item.sequence, window);
            
            if (item.prepare != null) {
                try {
                    cancellable.set_error_if_cancelled();
                    item.budget = budget;
                    item.prepare(item, cancellable);
                } catch (Error err) {
                    release_reads(item);
                    item.error = err;
                    results.put(item.sequence, item);
                    
                    continue;
                }
            }
            
            read_queue.put(item);
        }
        
        read_queue.close();
        results.close(count);
        
        return true;
    }
    
    // Lets go of the reads of a unit that is not analyzed: it has no read
    private void release_reads(ImportItem<S, A, W> item) {
        foreach (FileFacts? read in item.facts) {
            if (read != null)
                read.release();
        }
        item.facts = {};
    }
    
    private bool read_loop() {
        for (;;) {
            ImportItem<S, A, W>? item = read_queue.take();
            if (item == null)
                break;
            
            try {
                int members = stages.member_count(item.source);
                if (item.facts.length == 0) {
                    // a unit that is there: the first member is read, with room in the budget for the others
                    int64 others = 0;
                    for (int member = 1; member < members; member++) {
                        int64 size = BufferedFileReader.size_of(stages.member_path(item.source, member));
                        if (!is_large(size))
                            others += size;
                    }
                    FileFacts?[] reads = new FileFacts?[members];
                    string first = stages.member_path(item.source, 0);
                    if (is_large(BufferedFileReader.size_of(first))) {
                        // the hold of the others; freeing it gives it back if the stream throws
                        BudgetHold? hold = (others > 0) ? new BudgetHold(budget, others) : null;
                        if (hold != null && !hold.acquire(cancellable))
                            throw new IOError.CANCELLED("%s: cancelled while waiting for room", first);
                        reads[0] = stages.stream_member(item, 0, first, with_md5, cancellable);
                        reads[0].hold = hold;
                    } else {
                        reads[0] = BufferedFileReader.read(first, with_md5, budget, cancellable, others);
                    }
                    item.facts = (owned) reads;
                }
                // a download's bytes are in its read already, held in the budget (ImportPrepareFunc): hashed here
                for (int member = 0; member < item.facts.length; member++) {
                    if (item.facts[member] != null && item.facts[member].hashes == null)
                        BufferedFileReader.hash(item.facts[member], with_md5 && member == 0, cancellable);
                }
                for (int member = 1; member < members; member++) {
                    if (item.facts[member] == null && stages.wants_member(item, member))
                        item.facts[member] = read_member(item, member);
                }
            } catch (Error err) {
                release_reads(item);
                item.error = err;
                results.put(item.sequence, item);
                
                continue;
            }
            
            // what the workers are given is hashed
            assert(item.facts.length == stages.member_count(item.source));
            foreach (FileFacts? read in item.facts)
                assert(read == null || read.hashes != null);
            work_queue.put(item);
        }
        
        // the last reader ends the work of the workers
        if (AtomicInt.dec_and_test(ref readers_running))
            work_queue.close();
        
        return true;
    }
    
    private bool is_large(int64 size) {
        return large_bytes > 0 && size > large_bytes;
    }
    
    // A member after the first, as BufferedFileReader.read_member() reads it: one that cannot be read has no facts,
    // and only a cancel throws
    private FileFacts? read_member(ImportItem<S, A, W> item, int member) throws Error {
        string path = stages.member_path(item.source, member);
        if (!is_large(BufferedFileReader.size_of(path)))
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
    
    private bool work_loop() {
        for (;;) {
            ImportItem<S, A, W>? item = work_queue.take();
            if (item == null)
                break;
            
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
            
            // what the budget holds is the bytes of the unit: they are not needed after this
            foreach (FileFacts? read in item.facts) {
                if (read != null)
                    read.release();
            }
            results.put(item.sequence, item);
        }
        
        return true;
    }
}
