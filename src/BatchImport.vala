/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// BatchImport imports the files of its jobs: it lists them (ImportList) and starts the pipeline
// (LibraryImportStages); ImportCommit puts each file into the library, and ImportHandOver gives it to the
// observers and the collections. BatchImport keeps the counts, the progress and the signals. It can be monitored by
// multiple observers, but only one ImportReporter can be registered.
public class BatchImport : Object {
    private const int MAIN_LOOP_TICK_BUDGET_MSEC = 10;
    
    private const int DISPLAY_QUEUE_TIMER_MSEC = 125;
    // the most photos waiting to be reported (ImportHandOver): above two ticks' worth at 1,800 files a second, about
    // 250 MB of previews
    private const int HANDOVER_MOST_NOT_REPORTED = 512;
    
    private Gee.Iterable<BatchImportJob> jobs;
    private BatchImportRoll import_roll;
    private string name;
    private uint64 completed_bytes = 0;
    private uint64 total_bytes = 0;
    private unowned ImportReporter reporter;
    private ImportManifest manifest;
    private bool scheduled = false;
    private bool completed = false;
    private int file_imports_to_perform = -1;
    private int file_imports_completed = 0;
    private Cancellable cancellable = new Cancellable();
    private ulong last_preparing_ms = 0;
    private bool untrash_duplicates = true;
    private bool mark_duplicates_online = true;
    private ImportHandOver handover;
    private ImportPipeline<ImportRequest, ImportAnalysis, ImportWritten>? pipeline = null;
    private ImportCommit? committer = null;
    // for a process that is killed before the files are registered
    private ImportJournal? journal = null;
    private Cancellable pipeline_cancellable = new Cancellable();
    private bool fatal_signalled = false;
#if BENCHMARK
    public int ordered_prepare_count = 0;
    public uint64 bench_completed_bytes { get { return completed_bytes; } }
    public uint64 bench_total_bytes { get { return total_bytes; } }
#endif
    
    // Called at the end of the batched jobs.  Can be used to report the result of the import
    // to the user.  This is called BEFORE import_complete is fired.
    public delegate void ImportReporter(ImportManifest manifest, BatchImportRoll import_roll);
    
    // Called once, when the scheduled task begins
    public signal void starting();
    
    // Called repeatedly while preparing the launched BatchImport
    public signal void preparing();
    
    // Called repeatedly to report the progress of the BatchImport (but only called after the
    // last "preparing" signal)
    public signal void progress(uint64 completed_bytes, uint64 total_bytes);
    
    // Called for each Photo or Video imported to the system. For photos, the pixbuf is
    // screen-sized and rotated. For videos, the pixbuf is a frame-grab of the first frame.
    //
    // The to_follow number is zero for the last source of a burst. Otherwise at least one more
    // source follows in the same burst, and to_follow is the number of sources still queued.
    public signal void imported(MediaSource source, Gdk.Pixbuf pixbuf, int to_follow);
    
    // Called when a fatal error occurs that stops the import entirely.  Remaining jobs will be
    // failed and import_complete() is still fired.
    public signal void fatal_error(ImportResult result, string message);
    
    // Called when a job fails.  import_complete will also be called at the end of the batch
    public signal void import_job_failed(BatchImportResult result);
    
    // Called at the end of the batched jobs; this will be signalled exactly once for the batch
    public signal void import_complete(ImportManifest manifest, BatchImportRoll import_roll);

    public BatchImport(Gee.Iterable<BatchImportJob> jobs, string name, ImportReporter? reporter,
        Gee.ArrayList<BatchImportJob>? pre_already_imported = null, BatchImportRoll? import_roll = null) {
        this.jobs = jobs;
        this.name = name;
        this.reporter = reporter;
        this.manifest = new ImportManifest(pre_already_imported);
        this.import_roll = import_roll != null ? import_roll : new BatchImportRoll();
        
        // watch for user exit in the application
        Application.get_instance().exiting.connect(user_halt);
        
        // Use a timer to report imported photos to observers
        handover = new ImportHandOver(this.import_roll, cancellable,
            (int) LibraryImportStages.tuned("SHOTWELL_HANDOVER_MAX", HANDOVER_MOST_NOT_REPORTED));
        Timeout.add(DISPLAY_QUEUE_TIMER_MSEC, () => {
            bool more = handover.tick((source, pixbuf, to_follow) => imported(source, pixbuf, to_follow), file_done)
                || !completed;
            if (pipeline != null)
                pipeline.resume_delivery();
            
            return more;
        });
    }
    
    ~BatchImport() {
#if TRACE_DTORS
        debug("DTOR: BatchImport (%s)", name);
#endif
        Application.get_instance().exiting.disconnect(user_halt);
    }
    
    public string get_name() {
        return name;
    }
    
    public void user_halt() {
        cancellable.cancel();
    }
    
    public void set_untrash_duplicates(bool untrash_duplicates) {
        this.untrash_duplicates = untrash_duplicates;
    }
    
    public void set_mark_duplicates_online(bool mark_duplicates_online) {
        this.mark_duplicates_online = mark_duplicates_online;
    }
    
    // False for a failure that stops the import; the first is signalled as fatal_error, the rest only reported
    private bool report_failure(BatchImportResult import_result) {
        manifest.add_result(import_result);
        
        if (import_result.result != ImportResult.SUCCESS)
            import_job_failed(import_result);
        
        if (!import_result.result.is_nonuser_abort())
            return true;

        if (!fatal_signalled) {
            fatal_signalled = true;
            fatal_error(import_result.result, import_result.errmsg);
        }

        return false;
    }
    
    private void report_progress(uint64 increment_of_progress) {
        completed_bytes += increment_of_progress;
        
        // only report "progress" if progress has been made (and enough time has progressed),
        // otherwise still preparing
        if (completed_bytes == 0) {
            ulong now = now_ms();
            if (now - last_preparing_ms > 250) {
                last_preparing_ms = now;
                preparing();
            }
        } else if (increment_of_progress > 0) {
            ulong now = now_ms();
            if (now - last_preparing_ms > 250) {
                last_preparing_ms = now;
                progress(completed_bytes, total_bytes);
            }
        }
    }
    
    private bool report_failures(Gee.List<BatchImportResult> failures) {
        bool proceed = true;
        
        foreach (BatchImportResult import_result in failures) {
            if (!file_reported(import_result, 0))
                proceed = false;
        }
        
        return proceed;
    }
    
    private void report_completed(string where) {
        if (completed)
            error("Attempted to complete already-completed import: %s", where);
        
        completed = true;
        
        handover.flush();
        if (journal != null)
            journal.remove();
        
        debug("Import complete after %f", manifest.timer.elapsed());
        
        // report completed to the reporter (called prior to the "import_complete" signal)
        if (reporter != null)
            reporter(manifest, import_roll);
        
        import_complete(manifest, import_roll);
    }
    
    // A file of the import is done, imported or not. The last file completes the import.
    private void file_done(uint64 size) {
        report_progress(size);
        
        file_imports_completed++;
        assert(file_imports_to_perform != -1 && file_imports_completed <= file_imports_to_perform);
        if (file_imports_completed == file_imports_to_perform)
            report_completed("all the files are done");
    }
    
    public void schedule() {
        assert(scheduled == false);
        scheduled = true;
        
        starting();
        
        ImportList.start(this, jobs, cancellable, on_listed, () => {
            report_progress(0);
            
            return true;
        });
    }
    
    private void on_listed(ImportList list, bool cancelled) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_LISTED); bench_scope.start();
#endif
        assert(!completed);
        
        // the last of them completes an import with nothing else to do
        file_imports_to_perform = list.failures.size + list.requests.size;
        if (!report_failures(list.failures) || cancelled || list.requests.size == 0) {
            if (!completed)
                report_completed(cancelled ? "listing cancelled" : "listed: nothing to do");
            
            return;
        }
        
        total_bytes = list.total_bytes;
        
        start_import(list.requests);
    }
    
    // A file that is not imported, or that brought a photo back, is reported and done. False for a failure that stops
    // the import (report_failure()).
    private bool file_reported(BatchImportResult result, uint64 size) {
        bool proceed = report_failure(result);
        file_done(result.result.is_abort() ? 0 : size);
        
        return proceed;
    }
    
    private void start_import(Gee.List<ImportRequest> requests) {
#if BENCHMARK
        foreach (ImportRequest request in requests) {
            if (request.downloads)
                ordered_prepare_count++;
        }
#endif
        journal = new ImportJournal(import_roll.import_id);
        
        // a failure that stops the import (a full disk) is reported for each file that is left; it is not the user's
        // cancel
        cancellable.cancelled.connect(() => { pipeline_cancellable.cancel(); });
        
        LibraryImportView library = new LibraryImportView();
        pipeline = LibraryImportStages.start_pipeline(requests, import_roll.import_id, library, journal,
            pipeline_cancellable);
        committer = new ImportCommit(library, manifest, handover, cancellable, pipeline_cancellable,
            untrash_duplicates, mark_duplicates_online, file_reported, report_progress);
        // at a low priority, so that the main loop draws the window between two ticks of the import
        pipeline.deliver((outcome) => {
            committer.commit(outcome);
        }, null, Priority.LOW, MAIN_LOOP_TICK_BUDGET_MSEC * 1000, handover.has_room, () => {
            committer.end_tick();
        });
    }
} /* class BatchImport */
