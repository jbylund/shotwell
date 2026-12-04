/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */



// A photo or a video that the import has put into the library, on its way to the observers of the import
private class CompletedImportObject {
    public MediaSource source;
    public BatchImportJob original_job;
    public BatchImportResult batch_result;
    // the picture that the `imported` signal reports for it
    public Gdk.Pixbuf? user_preview;
    // what was written for it, whose files are taken off the LibraryMonitor's blacklist when the photo is in the
    // collections of the library
    public ImportMadeFiles made;
    
    public CompletedImportObject(MediaSource source, BatchImportJob original_job, BatchImportResult batch_result,
        Gdk.Pixbuf? user_preview, ImportMadeFiles made) {
        this.source = source;
        this.original_job = original_job;
        this.batch_result = batch_result;
        this.user_preview = user_preview;
        this.made = made;
    }
}

// BatchImport performs the work of taking a file (supplied by BatchImportJob's) and properly importing
// it into the system, including database additions and thumbnail creation.  It can be monitored by
// multiple observers, but only one ImportReporter can be registered.
public class BatchImport : Object {
    private const int WORK_SNIFFER_THROBBER_MSEC = 125;
    
    // The pipeline of an import: its threads and the bytes of files it holds in memory at most. A cold NVMe disk
    // gives 6 GB/s to 4 read threads and 3.5 to one (commit 059fd057). The workers wait for the disk when they
    // copy, so there are 1.5 for each processor: 36 against 17 gave 575 to 615 JPEG files/s and 5% more for RAW
    // files (commit e4ad3e9c). The budget of 2 GB (about 80 RAW files of 25 MB ahead of the workers) was not
    // measured against other values.
    private const int READ_THREADS = 4;
    private const int64 BUDGET_MB = 2048;
    
    private static int get_work_threads() {
        return int.max(1, (int) get_num_processors() * 3 / 2);
    }
    
    private const int READY_SOURCES_COUNT_OVERFLOW = 10;
    
    // the time the main loop gives the import at a time: for the outcomes of the pipeline, and for the photos that
    // are handed over to the observers of the import
    private const int MAIN_LOOP_TICK_BUDGET_MSEC = 10;
    
    private const int DISPLAY_QUEUE_TIMER_MSEC = 125;
    
    private static Workers feeder_workers = new Workers(1, false);
    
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
    private Cancellable? cancellable = null;
    private ulong last_preparing_ms = 0;
    private Gee.HashSet<File> skipset;
    private Library library = new Library();
    private uint throbber_id = 0;
    private bool untrash_duplicates = true;
    private bool mark_duplicates_online = true;
    
    // These queues are staging queues, holding batches of work that must happen in the import
    // process, working on them all at once to minimize overhead.
    private Gee.List<CompletedImportObject> display_imported_queue =
        new Gee.LinkedList<CompletedImportObject>();
    private Gee.List<CompletedImportObject> ready_sources = new Gee.LinkedList<CompletedImportObject>();
    
    // The pipeline that reads, analyzes and writes the files, and gives their outcomes to the main loop, and the
    // journal of the files it writes into the library (for a process that is killed before it registers them)
    private ImportPipeline<ImportRequest, ImportAnalysis, ImportWritten>? pipeline = null;
    private ImportJournal? journal = null;
    private Cancellable pipeline_cancellable = new Cancellable();
    private ImportResult abort_result = ImportResult.SUCCESS;
#if BENCHMARK
    // the files of the import that its jobs made when their turn came
    public int ordered_prepare_count = 0;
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
        Gee.ArrayList<BatchImportJob>? prefailed = null,
        Gee.ArrayList<BatchImportJob>? pre_already_imported = null,
        Cancellable? cancellable = null, BatchImportRoll? import_roll = null,
        ImportManifest? skip_manifest = null) {
        this.jobs = jobs;
        this.name = name;
        this.reporter = reporter;
        this.manifest = new ImportManifest(prefailed, pre_already_imported);
        this.cancellable = (cancellable != null) ? cancellable : new Cancellable();
        this.import_roll = import_roll != null ? import_roll : new BatchImportRoll();
        
        if (skip_manifest != null) {
            skipset = new Gee.HashSet<File>(file_hash, file_equal);
            foreach (MediaSource source in skip_manifest.imported) {
                skipset.add(source.get_file());
            }
        }
        
        // watch for user exit in the application
        Application.get_instance().exiting.connect(user_halt);
        
        // Use a timer to report imported photos to observers
        Timeout.add(DISPLAY_QUEUE_TIMER_MSEC, display_imported_timer);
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
    
    // False for a failure that stops the import (one that is not the user's), which is signalled as fatal_error
    // each time it is reported
    private bool report_failure(BatchImportResult import_result) {
        manifest.add_result(import_result);
        
        if (import_result.result != ImportResult.SUCCESS) {
            import_job_failed(import_result);
            
            if (import_result.file != null && !import_result.result.is_abort()) {
                uint64 filesize = 0;
                try {
                    // A BatchImportResult file is guaranteed to be a single file
                    filesize = query_total_file_size(import_result.file);
                } catch (Error err) {
                    warning("Unable to query file size of %s: %s", import_result.file.get_path(),
                        err.message);
                }
                
                report_progress(filesize);
            }
        }
        
        if (!import_result.result.is_nonuser_abort())
            return true;

        fatal_error(import_result.result, import_result.errmsg);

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
            if (!report_failure(import_result))
                proceed = false;
        }
        
        return proceed;
    }
    
    private void report_completed(string where) {
        if (completed)
            error("Attempted to complete already-completed import: %s", where);
        
        completed = true;
        
        flush_ready_sources();
        // what the import wrote is registered now, or was deleted
        if (journal != null)
            journal.remove();
        
        debug("Import complete after %f", manifest.timer.elapsed());
        
        // report completed to the reporter (called prior to the "import_complete" signal)
        if (reporter != null)
            reporter(manifest, import_roll);
        
        import_complete(manifest, import_roll);
    }
    
    // This should be called whenever a file's import process is complete, successful or otherwise
    private void file_import_complete() {
        // mark this job as completed
        file_imports_completed++;
        if (file_imports_to_perform != -1)
            assert(file_imports_completed <= file_imports_to_perform);
        
        // because notifications can come in after completions, have to watch if this is the
        // last file
        if (file_imports_to_perform != -1 && file_imports_completed == file_imports_to_perform)
            report_completed("completed preparing files, all outstanding imports completed");
    }
    
    public void schedule() {
        assert(scheduled == false);
        scheduled = true;
        
        starting();
        
        // fire off a background job to list the files of the import
        feeder_workers.enqueue(new ImportListJob(this, jobs, skipset, on_work_sniffed_out, cancellable,
            on_sniffer_cancelled));
        throbber_id = Timeout.add(WORK_SNIFFER_THROBBER_MSEC, on_sniffer_working);
    }
    
    //
    // Listing the files
    
    private bool on_sniffer_working() {
        report_progress(0);
        
        return true;
    }
    
    private void on_work_sniffed_out(BackgroundJob j) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_LISTED); bench_scope.start();
#endif
        assert(!completed);
        
        ImportList source = ((ImportListJob) j).source;
        
        
        if (!report_failures(source.failures) || source.requests.size == 0) {
            report_completed("work sniffed out: nothing to do");
            
            return;
        }
        
        total_bytes = source.total_bytes;
        
        start_import(source.requests);
        
        if (throbber_id > 0) {
            Source.remove(throbber_id);
            throbber_id = 0;
        }
    }
    
    private void on_sniffer_cancelled(BackgroundJob j) {
        assert(!completed);
        
        ImportList source = ((ImportListJob) j).source;
        
        
        report_failures(source.failures);
        report_completed("work sniffer cancelled");
        
        if (throbber_id > 0) {
            Source.remove(throbber_id);
            throbber_id = 0;
        }
    }
    
    //
    // Importing the files: the pipeline and what the library decides about each outcome
    //
    
    // What the library has, for ImportDecision.decide(): its collections and tables, and the contents of the files of
    // this import seen so far
    private class Library : Object, ImportLibraryView<ImportRequest> {
        // the index of the workers, which knows the first file of each contents in this import
        public ImportIndex? index = null;
        
        
        public Object? photo_of_file(File file, out ImportLibraryState state) {
            LibraryPhotoSourceCollection.State photo_state;
            LibraryPhoto? photo = LibraryPhoto.global.get_state_by_file(file, out photo_state);
            state = (photo_state == LibraryPhotoSourceCollection.State.TRASH) ? ImportLibraryState.TRASH
                : (photo_state == LibraryPhotoSourceCollection.State.OFFLINE) ? ImportLibraryState.OFFLINE
                : ImportLibraryState.REGISTERED;
            
            return photo;
        }
        
        public Object? video_of_file(File file, out ImportLibraryState state) {
            VideoSourceCollection.State video_state;
            Video? video = Video.global.get_state_by_file(file, out video_state);
            state = (video_state == VideoSourceCollection.State.TRASH) ? ImportLibraryState.TRASH
                : (video_state == VideoSourceCollection.State.OFFLINE) ? ImportLibraryState.OFFLINE
                : ImportLibraryState.REGISTERED;
            
            return video;
        }
        
        public bool is_duplicate_video(File file, ContentHashes hashes) {
            return Video.is_duplicate(file, hashes);
        }
        
        public int64 duplicate_video_id(File file, ContentHashes hashes) {
            return VideoTable.get_instance().get_duplicate_ids(file, hashes)[0].id;
        }
        
        public bool is_duplicate_photo(ImportRequest source, ContentHashes hashes) {
            return Photo.is_duplicate(source.file, null, hashes, source.format);
        }
        
        public int64 duplicate_photo_id(ImportRequest source, ContentHashes hashes) {
            return PhotoTable.get_instance().get_duplicate_ids(source.file, null, hashes, source.format)[0].id;
        }
        
        public Object? offline_video_of_file(File file) {
            return Video.global.get_offline_bin().fetch_by_master_file(file);
        }
        
        public Object? offline_video_of_hashes(ContentHashes hashes) {
            return Video.global.get_offline_bin().fetch_by_hashes(hashes);
        }
        
        public Object? trashed_photo_of_file(File file) {
            return LibraryPhoto.global.get_trashed_by_file(file);
        }
        
        public Object? trashed_photo_of_hashes(ContentHashes hashes) {
            return LibraryPhoto.global.get_trashed_by_hashes(hashes);
        }
        
        public Object? offline_photo_of_file(File file) {
            return LibraryPhoto.global.get_offline_by_file(file);
        }
        
        public Object? offline_photo_of_hashes(ContentHashes hashes) {
            return LibraryPhoto.global.get_offline_by_hashes(hashes);
        }
        
        public File? earlier_in_import(ContentHashes hashes, int64 sequence) {
            return index.earlier_in_import(hashes.xxh3, sequence);
        }
    }
    
    // The file that the reports of an outcome name: its source, but for a download that was written, its copy in
    // the library (the source is a path on the camera)
    private static File reported_file(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        ImportRequest request = outcome.source;
        
        return (request.job.downloads() && outcome.written != null) ? outcome.written.file : request.file;
    }
    
    // What decide() needs to know about an outcome
    private static ImportCase<ImportRequest> case_of(
        ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        ImportRequest request = outcome.source;
        ImportCase<ImportRequest> file = new ImportCase<ImportRequest>();
        file.file = reported_file(outcome);
        file.source = request;
        file.sequence = outcome.sequence;
        file.path = file.file.get_path();
        file.is_video = request.is_video;
        FileFacts? read = outcome.facts_of(0);
        file.hashes = (read != null) ? read.hashes : null;
        file.error = outcome.error;
        ImportAnalysis? analysis = outcome.analysis;
        if (analysis != null) {
            file.analyzed = true;
            file.kind = analysis.kind;
            file.analysis_result = analysis.result;
            file.refused_file = analysis.refused_file;
        }
        // written, and then refused
        ImportWritten? written = outcome.written;
        if (written != null && written.refused != ImportResult.SUCCESS) {
            file.kind = ImportAnalysisKind.REFUSED;
            file.analysis_result = written.refused;
            file.refused_file = written.file;
        }
        
        return file;
    }
    
    // Does what ImportDecision.decide() said about the file of an outcome. Every file that is not imported is
    // reported here, after what the import made for it is undone; one that is imported goes on to its thumbnails.
    private void apply(ImportDecision decision, ImportCase<ImportRequest> case_,
        ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        ImportRequest request = outcome.source;
        ImportWritten? written = outcome.written;
        BatchImportJob job = request.job;
        File file = case_.file;
        
        if (decision.warning != null)
            warning("%s", decision.warning);
        
        if (decision.kind != ImportDecisionKind.IMPORT && written != null)
            written.made.undo();
        
        switch (decision.kind) {
            case ImportDecisionKind.FAILED:
                report_outcome_failure(failure_of(decision, case_, outcome));
                break;
            
            case ImportDecisionKind.EXISTS:
                if (decision.mark_online != null)
                    ((MediaSource) decision.mark_online).mark_online();
                file_failed(result_of(job, file, ImportResult.PHOTO_EXISTS, duplicate_of(decision)));
                break;
            
            case ImportDecisionKind.REVIVED:
                MediaSource source = revive(decision, file);
                manifest.imported.add(source);
                manifest.add_result(result_of(job, file, ImportResult.SUCCESS));
                file_imported(source.get_filesize());
                break;
            
            case ImportDecisionKind.IMPORT:
                report_progress(0);
                import_ready(request, outcome.analysis, written);
                break;
        }
    }
    
    // The report of a file that is not imported, as decide() says it is named
    private static BatchImportResult failure_of(ImportDecision decision, ImportCase<ImportRequest> case_,
        ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        BatchImportJob job = outcome.source.job;
        File file = case_.file;
        string path = case_.path;
        
        switch (decision.naming) {
            case ImportReportNaming.FROM_ERROR:
                return new BatchImportResult.from_error(job, file, path, path, outcome.error, ImportResult.FILE_ERROR);
            
            case ImportReportNaming.BY_REFUSED_FILE:
                return result_of(job, case_.refused_file, decision.result);
            
            default:
                return new BatchImportResult(job, file, job.get_source_identifier(), path, null, decision.result);
        }
    }
    
    // The report of a file that is named by its path
    private static BatchImportResult result_of(BatchImportJob job, File file, ImportResult result,
        DuplicatedFile? duplicate_of = null) {
        return new BatchImportResult(job, file, file.get_path(), file.get_path(), duplicate_of, result);
    }
    
    private static DuplicatedFile duplicate_of(ImportDecision decision) {
        if (decision.duplicate_source != null)
            return DuplicatedFile.create_from_file(((MediaSource) decision.duplicate_source).get_master_file());
        if (decision.duplicate_file != null)
            return DuplicatedFile.create_from_file(decision.duplicate_file);
        if (decision.duplicate_video_id >= 0)
            return DuplicatedFile.create_from_video_id(VideoID(decision.duplicate_video_id));
        
        return DuplicatedFile.create_from_photo_id(PhotoID(decision.duplicate_photo_id));
    }
    
    // Brings back the photo or the video of a decision to revive, with `file` as its master
    private static MediaSource revive(ImportDecision decision, File file) {
        if (decision.revived_is_video) {
            Video video = (Video) decision.revived;
            debug("duplicate video found offline, marking as online: %s", file.get_path());
            video.set_master_file(file);
            video.mark_online();
            
            return video;
        }
        
        LibraryPhoto photo = (LibraryPhoto) decision.revived;
        switch (decision.revival) {
            case ImportRevival.UNTRASH:
                debug("duplicate linked photo found in trash, untrashing and removing transforms for %s",
                    file.get_path());
                photo.set_master_file(file);
                photo.untrash();
                photo.remove_all_transformations();
                break;
            
            case ImportRevival.MARK_ONLINE:
                debug("duplicate photo found marked offline, marking online: %s", file.get_path());
                photo.set_master_file(file);
                photo.mark_online();
                break;
            
            default:
                break;
        }
        
        return photo;
    }
    
    // A file is done, and not imported
    private void file_failed(BatchImportResult result) {
        report_failure(result);
        file_import_complete();
    }
    
    // A file is done, and imported (or brought back): `size` is its part of the progress
    private void file_imported(uint64 size) {
        report_progress(size);
        file_import_complete();
    }
    
    // Puts a file that has been copied and prepared into the library: its row, its tombstone, the RAW developer
    // and the association of its RAW+JPEG pair. What is left to do for it is its thumbnails.
    private void import_ready(ImportRequest request, ImportAnalysis analysis, ImportWritten written) {
        // the user cancelled the import: a file whose outcome comes after that is not imported (no row is made for
        // it), as the writer of the thumbnails did not import a photo whose job it had not run yet
        if (cancellable.is_cancelled()) {
            not_imported(request, written, ImportResult.USER_ABORT);
            
            return;
        }
        
        PhotoAnalysis? photo_analysis = analysis.photo;
        Tombstone? tombstone = Tombstone.global.locate(written.file);
        if (tombstone != null)
            Tombstone.global.resurrect(tombstone);
    
        // import ready photos into database
        MediaSource? source = null;
        ImportResult result;
        bool regenerate_thumbnails = false;
        if (request.is_video) {
            result = Video.import_create(written.video_row, out source, written.video_id);
        } else {
            // the row is the analysis's, with the file that was written
            PhotoRow row = photo_analysis.row;
            row.master.filepath = written.file.get_path();
            row.master.timestamp = written.final_timestamp;
            result = LibraryPhoto.import_create(row, photo_analysis.keywords,
                photo_analysis.hierarchical_keywords, out source, written.photo_id);
            if (result != ImportResult.SUCCESS) {
                not_imported(request, written, result);
                
                return;
            }
            
            Photo photo = source as Photo;
            // the worker made the thumbnails from the image the photo shows; setting its developer and its
            // orientation to what that image says must not make them again
            LibraryPhoto library_photo = source as LibraryPhoto;
            library_photo.block_thumbnail_generation = true;
            
            // the camera JPEG of a pair, which the worker read, is the photo's CAMERA development
            if (written.camera_development != null) {
                debug("Associating %s with sibling %s", photo.get_file().get_path(),
                    written.camera_jpeg.get_path());
                try {
                    // no notification, which would regenerate the thumbnails; see below
                    photo.add_development(written.camera_development, false);
                } catch (Error e) {
                    warning("Unable to associate JPEG with RAW. File: %s Error: %s",
                        written.camera_jpeg.get_path(), e.message);
                }
            }
            
            // the developer of a RAW file and its development, which the worker chose and made for the default
            // developer; the photo chooses again by the same rule, and develops itself only if it has not the
            // camera JPEG that the worker expected
            if (written.raw_development != null) {
                RawDevelopment development = written.raw_development;
                photo.set_default_raw_developer(development.developer);
                photo.set_raw_developer(development.wanted, false, false, development);
                
                // set_raw_developer() made a different development than the import worker
                development.delete_if_unused();
            }
            
            // The import worker made the thumbnails of a RAW+JPEG pair from the image it
            // expected the photo to show. If the photo shows anything else, they are
            // regenerated from what it shows once they have been written, as attaching the
            // camera JPEG with a notification did before
            if (written.camera_jpeg != null) {
                BackingPhotoRow? thumbnails_backing = written.thumbnails.backing;
                regenerate_thumbnails = thumbnails_backing == null || !photo.is_untransformed_development(
                    written.thumbnails.developer, thumbnails_backing);
            }
            library_photo.block_thumbnail_generation = false;
        }
        
        if (result != ImportResult.SUCCESS) {
            not_imported(request, written, result);
            
            return;
        }
        
        // the thumbnails are written already, under the id of the row (LibraryImportStages.write_thumbnails())
        BatchImportResult imported = result_of(request.job, written.file, result);
        manifest.imported.add(source);
        manifest.add_result(imported);
        if (regenerate_thumbnails) {
            debug("Regenerating the thumbnails of %s", source.to_string());
            ((LibraryPhoto) source).notify_altered(new Alteration("image", "developer"));
        }
        
        Gdk.Pixbuf? preview = request.is_video ? written.video_thumbnails.get(ThumbnailCache.Size.LARGEST)
            : written.thumbnails.get_preview();
        display_imported_queue.add(new CompletedImportObject(source, request.job, imported, preview, written.made));
    }
    
    // The library refused a file that was copied and made ready: what was made for it is not wanted
    private void not_imported(ImportRequest request, ImportWritten written, ImportResult result) {
        debug("on_import_file_completed: %s", result.to_string());
        
        written.made.undo();
        file_failed(result_of(request.job, written.file, result));
    }
    
    //
    // ImportPipeline reads, hashes, analyzes and writes the files, in parallel and in memory, and gives the
    // outcomes in the order of the files. What is left here is what only the library can decide, on the main
    // thread and in that order: what a duplicate, a file in the trash or an offline photo is, the row, the
    // tombstone, the RAW developer, and the reports.
    //
    
    // A value of the pipeline, or in a benchmark build the one that `variable` gives (for the thread cases of the
    // equivalence matrix and for measurements)
    private static int64 tuned(string variable, int64 value, int64 max) {
#if BENCHMARK
        string? text = Environment.get_variable(variable);
        int64 parsed = (text == null || text == "") ? 0 : int64.parse(text);
        if (parsed >= 1 && parsed <= max)
            return parsed;
#endif
        return value;
    }
    
    private void start_import(Gee.List<ImportRequest> requests) {
        // a file that is there is given as it is; a download is made when its turn comes, in the order of the
        // files, on the thread that hands them out (a camera gives one at a time)
        var items = new Gee.ArrayList<ImportItem<ImportRequest, ImportAnalysis, ImportWritten>>();
        foreach (ImportRequest request in requests) {
            if (request.needs_prepare()) {
                items.add(new ImportItem<ImportRequest, ImportAnalysis, ImportWritten>.lazy(request.prepare, request));
#if BENCHMARK
                ordered_prepare_count++;
#endif
            } else {
                items.add(new ImportItem<ImportRequest, ImportAnalysis, ImportWritten>(request));
            }
        }
        
        file_imports_to_perform = items.size;
        
        journal = new ImportJournal(import_roll.import_id);
        
        // a failure that stops the import (a full disk) is reported for each of the files that are left,
        // as the stages above do; it is not the user's cancel
        cancellable.cancelled.connect(() => { pipeline_cancellable.cancel(); });
        
#if NO_DUPE_DETECTION
        library.index = new ImportIndex(new Gee.HashSet<string>(), false);
#else
        library.index = new ImportIndex(get_known_hashes());
#endif
        LibraryImportStages stages = new LibraryImportStages(import_roll.import_id,
            Config.Facade.get_instance().get_default_raw_developer(), library.index, journal);
        pipeline = new ImportPipeline<ImportRequest, ImportAnalysis, ImportWritten>(stages,
            (int) tuned("SHOTWELL_HASH_THREADS", READ_THREADS, 64),
            (int) tuned("SHOTWELL_IMPORT_WORKERS", get_work_threads(), 64),
            tuned("SHOTWELL_HASH_AHEAD_MB", BUDGET_MB, 1 << 20) * 1024 * 1024, LegacyHashes.may_match_any());
        pipeline.start(items, pipeline_cancellable);
        // at a low priority, so that the main loop draws the window between two ticks of the import
        pipeline.deliver((outcome) => {
            process_outcome(outcome);
        }, null, Priority.LOW, MAIN_LOOP_TICK_BUDGET_MSEC * 1000);
    }
    
    // The contents the library has, of photos and videos in any state
    private static Gee.HashSet<string> get_known_hashes() {
        Gee.HashSet<string> known = PhotoTable.get_instance().get_all_xxh3();
        known.add_all(VideoTable.get_instance().get_all_xxh3());
        
        return known;
    }
    
    private void report_outcome_failure(BatchImportResult result) {
        file_failed(result);
        
        if (result.result.is_nonuser_abort() && abort_result == ImportResult.SUCCESS) {
            abort_result = result.result;
            pipeline_cancellable.cancel();
        }
    }
    
    private void process_outcome(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_PROCESS_PREPARED_FILE); bench_scope.start();
#endif
        ImportCase<ImportRequest> case_ = case_of(outcome);
        apply(ImportDecision.decide(case_, library, abort_result, untrash_duplicates, mark_duplicates_online),
            case_, outcome);
    }
    
    //
    // Display imported sources and integrate into system
    //
    
    private void flush_ready_sources() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_FLUSH_READY_SOURCES); bench_scope.start();
#endif
        if (ready_sources.size == 0)
            return;
        
        // the user_preview and thumbnails in the CompletedImportObjects are not available at 
        // this stage
        
        
        Gee.ArrayList<MediaSource> all = new Gee.ArrayList<MediaSource>();
        Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
        Gee.ArrayList<Video> videos = new Gee.ArrayList<Video>();
        Gee.HashMap<MediaSource, BatchImportJob> completion_list =
            new Gee.HashMap<MediaSource, BatchImportJob>();
        foreach (CompletedImportObject completed in ready_sources) {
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
        // the collections have the photos and the videos now: the LibraryMonitor knows their files
        foreach (CompletedImportObject completed in ready_sources)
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
        Event.generate_many_events(all, import_roll.generated_events);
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
#endif
        
        ready_sources.clear();
    }
    
    // This is called throughout the import process to notify watchers of imported photos in such
    // a way that the GTK event queue gets a chance to operate.
    private bool display_imported_timer() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_DISPLAY_IMPORTED_TIMER); bench_scope.start();
#endif
        if (display_imported_queue.size == 0)
            return !completed;
        
        if (cancellable.is_cancelled())
            debug("Importing %d photos at once", display_imported_queue.size);
        
        
        // hand over every source that is ready, in the order they finished, until the time budget
        // of this tick is used up; the rest wait for the next tick, so the GTK event queue still
        // gets a chance to operate
        int64 deadline = get_monotonic_time() + MAIN_LOOP_TICK_BUDGET_MSEC * 1000;
        bool more = true;
        while (more) {
            CompletedImportObject completed_object = display_imported_queue.remove_at(0);
            
            // stash preview for reporting progress
            Gdk.Pixbuf user_preview = completed_object.user_preview;
            
            // the expensive pixbuf is no longer needed
            completed_object.user_preview = null;
            
            // Stage the number of ready media objects to incorporate into the system rather than
            // doing them one at a time, to keep the UI thread responsive.
            // NOTE: completed_object must be added prior to file_import_complete()
            ready_sources.add(completed_object);
            
            // decide now whether another source follows in this burst, as "imported" reports it
            more = display_imported_queue.size > 0 && get_monotonic_time() < deadline;
#if BENCHMARK
            var signal_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_IMPORTED_SIGNAL); signal_scope.start();
#endif
            imported(completed_object.source, user_preview, more ? display_imported_queue.size : 0);
#if BENCHMARK
            signal_scope = null;
#endif
            // If we have a photo, use master size. For RAW import, we might end up with reporting
            // the size of the (much smaller) JPEG which will look like no progress at all
            if (completed_object.source is PhotoSource)
                file_imported(((PhotoSource) completed_object.source).get_master_filesize());
            else
                file_imported(completed_object.source.get_filesize());
        }
        
        if (ready_sources.size >= READY_SOURCES_COUNT_OVERFLOW || cancellable.is_cancelled())
            flush_ready_sources();
        
        return true;
    }
} /* class BatchImport */

