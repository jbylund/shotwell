/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// How the import uses threads
//
// The import does not use Shotwell's Workers and BackgroundJob for its files, where a pool runs a job and calls back
// on the main loop, which makes every decision (only the listing of the files, before the pipeline starts, is an
// ImportListJob). Each import has one pipeline with threads of its own that only pass files on, and one place where
// the library decides about each file: the main context, in the order of the files.
//
//   dispatcher, 1 thread    Numbers the items in their order. Waits while an item is `window` or more ahead of the
//                           next outcome to be taken. Runs the prepare function of a lazy item: a camera downloads its
//                           file there, one at a time and in order. A plain item, a file that is there, needs nothing.
//   readers, N threads      Read each file once into memory and hash it, and the file that goes with it (the JPEG of
//                           a pair) if the stages want it. The bytes are held in the ByteBudget. The bytes of a
//                           download are hashed and not read.
//   workers, M threads      ImportStages.analyze(), a pure function of the bytes, then ImportStages.write(), which
//                           writes the files of the import into staging. Neither may use the collections of the
//                           library, its database, or anything else of the main thread, and neither waits for the
//                           main context. Then the bytes are let go.
//   reorder buffer          Puts the outcomes back into the order of the files.
//   main context            deliver(): one idle source takes the outcomes that are there, for a tick budget at a
//                           time, and gives them to the committer (BatchImport).
//
// Nothing after the dispatcher waits for the window, so the next outcome can always be made. Memory is bounded
// twice: the bytes of files by the budget, and the files that are out (and so the outcomes that wait) by the window.
//
// One file of a folder import that is copied into the library, from its item to its row:
//
//   1. The listing makes an ImportRequest for it; BatchImport gives the pipeline a plain ImportItem with its path.
//   2. A reader reads and hashes it into a FileFacts.
//   3. A worker analyzes it (LibraryImportStages.analyze(): an ImportAnalysis of one of five kinds) and, if it is a
//      photo or a video to import, writes into the file's own staging folder (ImportStaging) the copy of its bytes,
//      the copy of the camera JPEG of a pair, the development of a RAW file, and its thumbnails. Each staged file is
//      in the request's record of what the import made (ImportMadeFiles), with what its final name is made from
//      (StagedFile).
//   4. On the main context, ImportDecision.decide() says what the library makes of it, from the outcome and from
//      what the library has (a duplicate, a photo in the trash or offline, a failure, or a file to import), and
//      BatchImport.apply() does it.
//   5. For a file to import, the committer gives each staged file its final name, in the order of the files
//      (StagedFile.place_in_library(), which never renames over a file), makes the row, and gives the thumbnails
//      the names of the row's id (ThumbnailCache.adopt_staged()). The photo then goes to the observers of the import.
//   6. For any other decision, and if anything in 5 fails, the committer undoes the record: it deletes what the
//      import made for the file, and nothing else. What is left in staging is deleted when the import ends, and
//      what a killed process left is deleted at the next start.
//
// So a file that the import copies into the library appears there only in the step that makes its row. A file
// imported where it is stays where it is, and its development is written next to it by the worker, as before.
//
// Cancel: every item still gets an outcome, in its place (IOError.CANCELLED for the ones not done), and nothing
// stays held in the budget; a file whose outcome comes after the user cancelled gets no row. After the last outcome
// the pipeline joins its threads.
//
// The dispatcher orders only lazy items, which is what a camera needs. A source whose files take long to make but
// can be made at the same time would not be lazy: its items would carry what the readers need to make the bytes
// (as ImportItem.contents carries a download), or the readers would run a prepare function of a second kind.
//
// A class with no base class that a thread is the first to use must be registered on the main thread first
// (TypeRegistration.register_types_used_by_threads()); a -Dbenchmark build stops the process if it is not.

// Makes a file that does not exist yet, on the thread that gives the files their order (a camera gives its
// files one at a time, in order): returns its path, or throws. It may set what else the item has (its
// associated_path). See ImportItem.lazy().
public delegate string ImportPrepareFunc(ImportItem item, Cancellable cancellable) throws Error;

// One file of an import, as the source of the import gives it.
public class ImportItem {
    public string path;
    // for a file that is made when its turn comes; null for a file that is there
    public ImportPrepareFunc? prepare = null;
    // the place of the file in the enumeration; the pipeline sets it, and the outcomes come back in this order
    public int64 sequence = -1;
    // a file that goes with it and is read with it (the JPEG of a RAW+JPEG pair): FileFacts.associated
    public string? associated_path = null;
    // The bytes of the file (and of the associated file), when its source has them in memory already (a
    // download): the readers hash them and do not read the file. Counted in the budget by `hold` (reserve()).
    public Bytes? contents = null;
    public Bytes? associated_contents = null;
    public BudgetHold? hold = null;
    // the budget of the pipeline, while the item is prepared
    internal ByteBudget? budget = null;
    // whatever the source wants to get back with the outcome (the job a file came from, for one)
    public Object? source_data;
    
    // For prepare: holds `bytes` in the budget of the pipeline for the contents it is about to make, and waits
    // for room. False if the cancellable was cancelled first. The hold goes with the contents to the facts.
    public bool reserve(int64 bytes, Cancellable cancellable) {
        assert(budget != null && hold == null);
        
        BudgetHold reserved = new BudgetHold(budget, bytes);
        if (!reserved.acquire(cancellable))
            return false;
        
        hold = reserved;
        
        return true;
    }
    
    // Gives back what reserve() holds, and the contents
    public void release_contents() {
        contents = null;
        associated_contents = null;
        if (hold != null)
            hold.release();
        hold = null;
    }
    
    public ImportItem(string path, Object? source_data = null) {
        this.path = path;
        this.source_data = source_data;
    }
    
    // A file that is made by `prepare` when the files before it have been given: the files are prepared one at
    // a time, in order, and the pipeline reads, analyzes and writes the ones prepared while it prepares the next.
    // If prepare throws, the file has an outcome with that error, in its place.
    public ImportItem.lazy(owned ImportPrepareFunc prepare, Object? source_data = null) {
        this.path = "";
        this.prepare = (owned) prepare;
        this.source_data = source_data;
    }
}

// What became of one file: what was made from it, or why nothing was. The bytes of the file are not here any
// more: they were let go of as soon as the file was analyzed and written.
public class ImportOutcome<A> {
    public ImportItem item;
    public FileFacts? facts;
    public A? analysis;
    public Error? error;
    
    public ImportOutcome(ImportItem item, FileFacts? facts, A? analysis, Error? error) {
        this.item = item;
        this.facts = facts;
        this.analysis = analysis;
        this.error = error;
    }
    
    public bool is_success() {
        return error == null;
    }
}

// Takes one outcome on the main context of ImportPipeline.deliver().
public delegate void ImportOutcomeFunc<A>(ImportOutcome<A> outcome);

// What a kind of import does with a file whose bytes are in memory. analyze() and write() are called from the
// worker threads, many at a time, and must not share anything that is not safe to share.
public abstract class ImportStages<A> : Object {
    // Makes everything that is known from the file: a pure function of the facts. Throws for a file that
    // cannot be imported.
    public abstract A analyze(FileFacts facts) throws Error;
    
    // Whether the file that goes with this one (ImportItem.associated_path) is to be read too: asked by a reader
    // when it has read and hashed the file. Called from the reader threads.
    public virtual bool wants_associated(FileFacts facts) {
        return true;
    }
    
    // Writes what the import writes for the file, with its bytes still in memory (the copy into the
    // library, the thumbnails, the developed image of a RAW file).
    public virtual void write(FileFacts facts, A analysis) throws Error {
    }
}

private class LoadedFile {
    public ImportItem item;
    public FileFacts facts;
    
    public LoadedFile(ImportItem item, FileFacts facts) {
        this.item = item;
        this.facts = facts;
    }
}

// The stages of the import (the threads at the top of this file), without knowing what is imported. A file that
// fails is an outcome with an error, not a gap, so the committer sees it in its place. The outcomes are taken on a
// main context (deliver()) or by a thread that may wait (take_outcome(), for tests and the headless driver).
public class ImportPipeline<A> : Object {
    private ImportStages<A> stages;
    private int read_thread_count;
    private int work_thread_count;
    private ByteBudget budget;
    private bool with_md5;
    
    private BoundedQueue<ImportItem> read_queue;
    private BoundedQueue<LoadedFile> work_queue;
    private ReorderBuffer<ImportOutcome<A>> results;
    // the most files that are out at a time, from the dispatcher to the outcomes not yet taken
    private int64 window;
    private Cancellable cancellable;
    
    private Thread<bool> dispatcher;
    private Thread<bool>[] readers;
    private Thread<bool>[] workers;
    private int readers_running = 0;
    private bool started = false;

    // deliver(): the outcomes go to `deliver_func` on `deliver_context`
    private ImportOutcomeFunc<A>? deliver_func = null;
    private MainContext? deliver_context = null;
    private int deliver_priority;
    private int64 deliver_tick_us;
    private int deliver_scheduled = 0;
    private bool delivered_all = false;
    
    public ImportPipeline(ImportStages<A> stages, int read_threads, int work_threads, int64 budget_bytes,
        bool with_md5 = false) {
        assert(read_threads >= 1 && work_threads >= 1);
        
        this.stages = stages;
        this.read_thread_count = read_threads;
        this.work_thread_count = work_threads;
        this.budget = new ByteBudget(budget_bytes);
        this.with_md5 = with_md5;
    }
    
    // Starts the stages and returns. Take the outcomes with take_outcome() until it gives null.
    public void start(Gee.List<ImportItem> items, Cancellable? cancellable = null) {
        assert(!started);
        started = true;
        this.cancellable = (cancellable != null) ? cancellable : new Cancellable();
        
        // created here and not in a field initializer: the type of A is not known before
        read_queue = new BoundedQueue<ImportItem>(read_thread_count * 2);
        work_queue = new BoundedQueue<LoadedFile>(work_thread_count * 2);
        // The dispatcher hands out a file only while it is less than `window` after the next outcome to be
        // taken. The window is not in the reorder buffer: its put() would wait in a worker, and the readers
        // finish files out of order, so the next file could be behind the workers that wait for it.
        window = 4 * (read_thread_count + work_thread_count) + 16;
        results = new ReorderBuffer<ImportOutcome<A>>();
        
        readers_running = read_thread_count;
        readers = new Thread<bool>[read_thread_count];
        workers = new Thread<bool>[work_thread_count];
        for (int ctr = 0; ctr < work_thread_count; ctr++)
            workers[ctr] = new Thread<bool>("import-work", work_loop);
        for (int ctr = 0; ctr < read_thread_count; ctr++)
            readers[ctr] = new Thread<bool>("import-read", read_loop);
        
        Gee.List<ImportItem> to_do = items;
        dispatcher = new Thread<bool>("import-dispatch", () => { return dispatch_loop(to_do); });
    }
    
    // Gives the outcomes, in the order of the files, to `func` on `context` (the default main context if
    // null), at `priority`, for at most `tick_us` at a time before the context runs anything else. Call it
    // once, after start(), instead of taking the outcomes with take_outcome(). The outcomes that wait for
    // the context are at most the window (get_outcome_window()): the dispatcher waits while it is full. After
    // the last outcome the threads are joined.
    public void deliver(owned ImportOutcomeFunc<A> func, MainContext? context = null,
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
        // an outcome that arrives from here on schedules another call
        AtomicInt.set(ref deliver_scheduled, 0);
        if (delivered_all)
            return Source.REMOVE;

        int64 deadline = get_monotonic_time() + deliver_tick_us;
        for (;;) {
            bool timed_out;
            // a deadline that has passed: take what is there, do not wait
            ImportOutcome<A>? outcome = results.take_until(0, out timed_out);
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

    // The next outcome in the order of the files, waiting for it; null when every file has been given.
    public ImportOutcome<A>? take_outcome() {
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
    
    private bool dispatch_loop(Gee.List<ImportItem> items) {
        int64 count = 0;
        foreach (ImportItem item in items) {
            item.sequence = count++;
            results.wait_for_room(item.sequence, window);
            
            if (item.prepare != null) {
                try {
                    cancellable.set_error_if_cancelled();
                    item.budget = budget;
                    item.path = item.prepare(item, cancellable);
                } catch (Error err) {
                    item.release_contents();
                    results.put(item.sequence, new ImportOutcome<A>(item, null, null, err));
                    
                    continue;
                }
            }
            
            read_queue.put(item);
        }
        
        read_queue.close();
        results.close(count);
        
        return true;
    }
    
    private bool read_loop() {
        for (;;) {
            ImportItem? item = read_queue.take();
            if (item == null)
                break;
            
            FileFacts facts;
            try {
                if (item.contents != null) {
                    // a download: the bytes are here, and held in the budget already
                    facts = BufferedFileReader.from_memory(item.sequence, item.path, item.contents, with_md5,
                        item.hold, item.associated_path, item.associated_contents);
                    item.contents = null;
                    item.associated_contents = null;
                    item.hold = null;
                } else {
                    int64 extra = (item.associated_path != null)
                        ? BufferedFileReader.size_of(item.associated_path) : 0;
                    facts = BufferedFileReader.read(item.sequence, item.path, with_md5, budget, cancellable,
                        extra);
                }
                if (facts.associated == null && item.associated_path != null && stages.wants_associated(facts)) {
                    try {
                        BufferedFileReader.read_associated(facts, item.associated_path, cancellable);
                    } catch (Error err) {
                        facts.release();
                        
                        throw err;
                    }
                }
            } catch (Error err) {
                results.put(item.sequence, new ImportOutcome<A>(item, null, null, err));
                
                continue;
            }
            
            facts.source_data = item.source_data;
            work_queue.put(new LoadedFile(item, facts));
        }
        
        // the last reader ends the work of the workers
        if (AtomicInt.dec_and_test(ref readers_running))
            work_queue.close();
        
        return true;
    }
    
    private bool work_loop() {
        for (;;) {
            LoadedFile? loaded = work_queue.take();
            if (loaded == null)
                break;
            
            ImportOutcome<A> outcome;
            try {
                cancellable.set_error_if_cancelled();
                A analysis = stages.analyze(loaded.facts);
                stages.write(loaded.facts, analysis);
                outcome = new ImportOutcome<A>(loaded.item, loaded.facts, analysis, null);
            } catch (Error err) {
                outcome = new ImportOutcome<A>(loaded.item, loaded.facts, null, err);
            }
            
            // what the budget holds is the bytes of the file: they are not needed after this
            loaded.facts.release();
            results.put(loaded.item.sequence, outcome);
        }
        
        return true;
    }
}
