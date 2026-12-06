/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A photo or a video put into the library, on its way to the observers and the collections
private class CompletedImportObject {
    public MediaSource source;
    public BatchImportJob original_job;
    public Gdk.Pixbuf? user_preview;
    // its files leave the LibraryMonitor's blacklist when the photo is in the collections
    public ImportMadeFiles made;
    public uint64 size;
    
    public CompletedImportObject(MediaSource source, BatchImportJob original_job, Gdk.Pixbuf? user_preview,
        ImportMadeFiles made, uint64 size) {
        this.source = source;
        this.original_job = original_job;
        this.user_preview = user_preview;
        this.made = made;
        this.size = size;
    }
}

// The photos and videos that an import put into the library, in the order of their files, until they are in the
// collections. A tick of the main loop (tick()) reports some of them to the observers; they go into the collections
// together (flush()) at FLUSH_COUNT, and at the end of the import. Each holds its preview until it is reported, so the
// committer takes no more outcomes while `most_not_reported` are not (has_room()).
public class ImportHandOver {
    // BatchImport.imported, and the end of a file of the import
    public delegate void ImportedFunc(MediaSource source, Gdk.Pixbuf pixbuf, int to_follow);
    public delegate void DoneFunc(uint64 size);
    
    private const int FLUSH_COUNT = 10;
    private const int TICK_BUDGET_MSEC = 10;
    
    private Gee.List<CompletedImportObject> list = new Gee.LinkedList<CompletedImportObject>();
    // the first ones of the list, which have been reported to the observers
    private int handed_over = 0;
    private BatchImportRoll import_roll;
    private Cancellable cancellable;
    private int most_not_reported;
#if BENCHMARK || STAGE_COUNTS
    private int64 preview_bytes = 0;
#endif
#if BENCHMARK
    private int flushes = 0;
#endif
    
    // `cancellable` is the user's: once it is cancelled, the photos go into the collections at each tick
    public ImportHandOver(BatchImportRoll import_roll, Cancellable cancellable, int most_not_reported) {
        this.import_roll = import_roll;
        this.cancellable = cancellable;
        this.most_not_reported = most_not_reported;
    }
    
    public bool has_room() {
        return list.size - handed_over < most_not_reported;
    }
    
    public void add(MediaSource source, BatchImportJob job, Gdk.Pixbuf? preview, ImportMadeFiles made, uint64 size) {
        list.add(new CompletedImportObject(source, job, preview, made, size));
#if BENCHMARK || STAGE_COUNTS
        preview_bytes += (preview != null) ? (int64) preview.get_byte_length() : 0;
        ImportStageCounts.raise(ref ImportStageCounts.most_handed, list.size);
        ImportStageCounts.raise(ref ImportStageCounts.most_unreported, list.size - handed_over);
        ImportStageCounts.raise(ref ImportStageCounts.most_preview_kb, (int) (preview_bytes / 1024));
#endif
    }
    
    // The sources not reported yet are reported to the observers, in order, until the time budget of the tick is used
    // up, so that the GTK event queue still runs; each one is then done. False if there was none.
    public bool tick(ImportedFunc imported, DoneFunc done) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_DISPLAY_IMPORTED_TIMER); bench_scope.start();
#endif
        if (handed_over == list.size)
            return false;
        
        if (cancellable.is_cancelled())
            debug("Importing %d photos at once", list.size - handed_over);
        
        int64 deadline = get_monotonic_time() + TICK_BUDGET_MSEC * 1000;
        bool more = true;
        while (more) {
            CompletedImportObject completed_object = list.get(handed_over);
            // reported before it is done, so that the last one goes into the collections when the import completes
            handed_over++;
            
            Gdk.Pixbuf user_preview = completed_object.user_preview;
            completed_object.user_preview = null;
#if BENCHMARK || STAGE_COUNTS
            preview_bytes -= (user_preview != null) ? (int64) user_preview.get_byte_length() : 0;
#endif
            
            // decide now whether another source follows in this burst, as "imported" reports it
            int to_follow = list.size - handed_over;
            more = to_follow > 0 && get_monotonic_time() < deadline;
#if BENCHMARK
            var signal_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_IMPORTED_SIGNAL); signal_scope.start();
#endif
            imported(completed_object.source, user_preview, more ? to_follow : 0);
#if BENCHMARK
            signal_scope = null;
#endif
            done(completed_object.size);
        }
        
        if (handed_over >= FLUSH_COUNT || cancellable.is_cancelled())
            flush();
        
        return true;
    }
    
    // The sources reported to the observers go into the collections, in one transaction
    public void flush() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_FLUSH_READY_SOURCES); bench_scope.start();
#endif
        if (handed_over == 0)
            return;
        
        Gee.List<CompletedImportObject> ready = new Gee.ArrayList<CompletedImportObject>();
        for (; handed_over > 0; handed_over--)
            ready.add(list.remove_at(0));
        
        Gee.ArrayList<MediaSource> all = new Gee.ArrayList<MediaSource>();
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        Gee.ArrayList<Video> videos = new Gee.ArrayList<Video>();
        Gee.HashMap<MediaSource, BatchImportJob> completion_list =
            new Gee.HashMap<MediaSource, BatchImportJob>();
        foreach (CompletedImportObject completed in ready) {
            all.add(completed.source);
            
            if (completed.source is LibraryPhoto)
                photos.add((LibraryPhoto) completed.source);
            else if (completed.source is Video)
                videos.add((Video) completed.source);
            
            completion_list.set(completed.source, completed.original_job);
        }
        
        MediaCollectionRegistry.get_instance().begin_transaction_on_all();
        Event.global.freeze_notifications();
        Tag.global.freeze_notifications();

#if BENCHMARK
        var import_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_FLUSH_IMPORT_MANY); import_scope.start();
#endif
        LibraryPhoto.global.import_many(photos);
        Video.global.import_many(videos);
#if BENCHMARK
        import_scope = null;
#endif
        foreach (CompletedImportObject completed in ready)
            completed.made.release();
        
        // allow the BatchImportJob to perform final work on the MediaSource
#if BENCHMARK
        var complete_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_FLUSH_COMPLETE_JOBS); complete_scope.start();
#endif
        foreach (MediaSource media in completion_list.keys) {
            try {
                completion_list.get(media).complete(media, import_roll);
            } catch (Error err) {
                warning("Completion error when finalizing import of %s: %s", media.to_string(),
                    err.message);
            }
        }
#if BENCHMARK
        complete_scope = null;
#endif
        
        // generate events for MediaSources not yet assigned
#if BENCHMARK
        var events_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_FLUSH_EVENTS); events_scope.start();
#endif
        Event.generate_many_events(all, import_roll.events);
#if BENCHMARK
        events_scope = null;
#endif

#if BENCHMARK
        var commit_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_FLUSH_COMMIT); commit_scope.start();
#endif
        Tag.global.thaw_notifications();
        Event.global.thaw_notifications();
        MediaCollectionRegistry.get_instance().commit_transaction_on_all();
#if BENCHMARK
        commit_scope = null;
        if (++flushes == (int) LibraryImportStages.tuned("SHOTWELL_BENCHMARK_EDIT_EVENTS_AFTER_FLUSH"))
            import_roll.events.edit_as_a_user();
#endif
    }
}
