/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

public enum ImportResult {
    SUCCESS,
    FILE_ERROR,
    DECODE_ERROR,
    DATABASE_ERROR,
    USER_ABORT,
    NOT_A_FILE,
    PHOTO_EXISTS,
    UNSUPPORTED_FORMAT,
    NOT_AN_IMAGE,
    DISK_FAILURE,
    DISK_FULL,
    CAMERA_ERROR,
    FILE_WRITE_ERROR,
    PIXBUF_CORRUPT_IMAGE;
    
    public string to_string() {
        switch (this) {
            case SUCCESS:
                return _("Success");
            
            case FILE_ERROR:
                return _("File error");
            
            case DECODE_ERROR:
                return _("Unable to decode file");
            
            case DATABASE_ERROR:
                return _("Database error");
            
            case USER_ABORT:
                return _("User aborted import");
            
            case NOT_A_FILE:
                return _("Not a file");
            
            case PHOTO_EXISTS:
                return _("File already exists in database");
            
            case UNSUPPORTED_FORMAT:
                return _("Unsupported file format");

            case NOT_AN_IMAGE:
                return _("Not an image file");
            
            case DISK_FAILURE:
                return _("Disk failure");
            
            case DISK_FULL:
                return _("Disk full");
            
            case CAMERA_ERROR:
                return _("Camera error");
            
            case FILE_WRITE_ERROR:
                return _("File write error");

            case PIXBUF_CORRUPT_IMAGE:
                return _("Corrupt image file");
            
            default:
                return _("Imported failed (%d)").printf((int) this);
        }
    }
    
    public bool is_abort() {
        switch (this) {
            case ImportResult.DISK_FULL:
            case ImportResult.DISK_FAILURE:
            case ImportResult.USER_ABORT:
                return true;
            
            default:
                return false;
        }
    }
    
    public bool is_nonuser_abort() {
        switch (this) {
            case ImportResult.DISK_FULL:
            case ImportResult.DISK_FAILURE:
                return true;
            
            default:
                return false;
        }
    }
    
    public static ImportResult convert_error(Error err, ImportResult default_result) {
        if (err is FileError) {
            FileError ferr = (FileError) err;
            
            if (ferr is FileError.NOSPC)
                return ImportResult.DISK_FULL;
            else if (ferr is FileError.IO)
                return ImportResult.DISK_FAILURE;
            else if (ferr is FileError.ISDIR)
                return ImportResult.NOT_A_FILE;
            else if (ferr is FileError.ACCES)
                return ImportResult.FILE_WRITE_ERROR;
            else if (ferr is FileError.PERM)
                return ImportResult.FILE_WRITE_ERROR;
            else
                return ImportResult.FILE_ERROR;
        } else if (err is IOError) {
            IOError ioerr = (IOError) err;
            
            if (ioerr is IOError.NO_SPACE)
                return ImportResult.DISK_FULL;
            else if (ioerr is IOError.FAILED)
                return ImportResult.DISK_FAILURE;
            else if (ioerr is IOError.IS_DIRECTORY)
                return ImportResult.NOT_A_FILE;
            else if (ioerr is IOError.CANCELLED)
                return ImportResult.USER_ABORT;
            else if (ioerr is IOError.READ_ONLY)
                return ImportResult.FILE_WRITE_ERROR;
            else if (ioerr is IOError.PERMISSION_DENIED)
                return ImportResult.FILE_WRITE_ERROR;
            else
                return ImportResult.FILE_ERROR;
        } else if (err is GPhotoError) {
            return ImportResult.CAMERA_ERROR;
        } else if (err is Gdk.PixbufError) {
            Gdk.PixbufError pixbuferr = (Gdk.PixbufError) err;

            if (pixbuferr is Gdk.PixbufError.CORRUPT_IMAGE)
                return ImportResult.PIXBUF_CORRUPT_IMAGE;
            else if (pixbuferr is Gdk.PixbufError.INSUFFICIENT_MEMORY)
                return default_result;
            else if (pixbuferr is Gdk.PixbufError.BAD_OPTION)
                return default_result;
            else if (pixbuferr is Gdk.PixbufError.UNKNOWN_TYPE)
                return ImportResult.UNSUPPORTED_FORMAT;
            else if (pixbuferr is Gdk.PixbufError.UNSUPPORTED_OPERATION)
                return default_result;
            else if (pixbuferr is Gdk.PixbufError.FAILED)
                return default_result;
            else
                return default_result;
        }
        
        return default_result;
    }
}

// A BatchImportJob describes a unit of work the BatchImport object should perform.  It returns
// a file to be imported.  If the file is a directory, it is automatically recursed by BatchImport
// to find all files that need to be imported into the library.
//
// NOTE: All methods may be called from the context of a background thread or the main GTK thread.
// Implementations should be able to handle either situation.  The prepare method will always be
// called by the same thread context.
public abstract class BatchImportJob {
    public abstract string get_dest_identifier();
    
    public abstract string get_source_identifier();
    
    public abstract bool is_directory();
    
    public abstract string get_basename();
    
    public abstract string get_path();
    
    public virtual DuplicatedFile? get_duplicated_file() {
        return null;
    }

    public virtual File? get_associated_file() {
        return null;
    }
    
    // Attaches a sibling job (for RAW+JPEG)
    public abstract void set_associated(BatchImportJob associated);
    
    // Returns the file size of the BatchImportJob or returns a file/directory which can be queried
    // by BatchImportJob to determine it.  Returns true if the size is return, false if the File is
    // specified.
    // 
    // filesize should only be returned if BatchImportJob represents a single file.
    public abstract bool determine_file_size(out uint64 filesize, out File file_or_dir);
    
    // NOTE: prepare( ) is called from a background thread in the worker pool.  If the caller
    // supplied a Cancellable, the job may use it to abort long-running work (e.g. a camera
    // download) and should throw IOError.CANCELLED when it is cancelled.
    public abstract bool prepare(out File file_to_import, out bool copy_to_library,
        Cancellable? cancellable = null) throws Error;
    
    // Completes the import for the new library photo once it's been imported.
    // If the job is directory based, this method will be called for each photo
    // discovered in the directory. This method is only called for photographs
    // that have been successfully imported.
    //
    // Returns true if any action was taken, false otherwise.
    //
    // NOTE: complete( )is called from the foreground thread
    public virtual bool complete(MediaSource source, BatchImportRoll import_roll) throws Error {
        return false;
    }
    
    // returns a non-null DateTime value if this has a valid exposure time override, returns zero
    // otherwise
    public virtual DateTime? get_exposure_time_override() {
        return null;
    }

    public virtual bool recurse() {
        return true;
    }
}

public class FileImportJob : BatchImportJob {
    private File file_or_dir;
    private bool copy_to_library;
    private FileImportJob? associated = null;
    private bool _recurse;
    
    public FileImportJob(File file_or_dir, bool copy_to_library, bool recurse) {
        this.file_or_dir = file_or_dir;
        this.copy_to_library = copy_to_library;
        this._recurse = recurse;
    }
    
    public override string get_dest_identifier() {
        return file_or_dir.get_path();
    }
    
    public override string get_source_identifier() {
        return file_or_dir.get_path();
    }
    
    public override bool is_directory() {
        return query_is_directory(file_or_dir);
    }
    
    public override string get_basename() {
        return file_or_dir.get_basename();
    }
    
    public override string get_path() {
        return is_directory() ? file_or_dir.get_path() : file_or_dir.get_parent().get_path();
    }
    
    public override void set_associated(BatchImportJob associated) {
        this.associated = associated as FileImportJob;
    }
    
    public override bool determine_file_size(out uint64 filesize, out File file) {
        filesize = 0;
        file = file_or_dir;
        
        return false;
    }
    
    public override bool prepare(out File file_to_import, out bool copy,
        Cancellable? cancellable = null) {
        file_to_import = file_or_dir;
        copy = copy_to_library;
        
        return true;
    }
    
    public File get_file() {
        return file_or_dir;
    }

    public override bool recurse() {
        return this._recurse;
    }
}

// A BatchImportRoll represents important state for a group of imported media.  If this is shared
// among multiple BatchImport objects, the imported media will appear to have been imported all at
// once.
public class BatchImportRoll {
    public ImportID import_id;
    public ViewCollection generated_events = new ViewCollection("BatchImportRoll generated events");
    
    public BatchImportRoll() {
        this.import_id = ImportID.generate();
    }
}

// A BatchImportResult associates a particular job with a File that an import was performed on
// and the import result.  A BatchImportJob can specify multiple files, so there is not necessarily
// a one-to-one relationship between it and this object.
//
// Note that job may be null (in the case of a pre-failed job that must be reported) and file may
// be null (for similar reasons).
public class BatchImportResult {
    public BatchImportJob job;
    public File? file;
    public string src_identifier;   // Source path
    public string dest_identifier;  // Destination path
    public ImportResult result;
    public string? errmsg = null;
    public DuplicatedFile? duplicate_of;
    
    public BatchImportResult(BatchImportJob job, File? file, string src_identifier, 
        string dest_identifier, DuplicatedFile? duplicate_of, ImportResult result) {
        this.job = job;
        this.file = file;
        this.src_identifier = src_identifier;
        this.dest_identifier = dest_identifier;
        this.duplicate_of = duplicate_of;
        this.result = result;
    }
    
    public BatchImportResult.from_error(BatchImportJob job, File? file, string src_identifier,
        string dest_identifier, Error err, ImportResult default_result) {
        this.job = job;
        this.file = file;
        this.src_identifier = src_identifier;
        this.dest_identifier = dest_identifier;
        this.result = ImportResult.convert_error(err, default_result);
        this.errmsg = err.message;
    }
}

public class ImportManifest {
    public Gee.List<MediaSource> imported = new Gee.ArrayList<MediaSource>();
    public Gee.List<BatchImportResult> success = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> camera_failed = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> failed = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> write_failed = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> skipped_photos = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> skipped_files = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> aborted = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> already_imported = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> corrupt_files = new Gee.ArrayList<BatchImportResult>();
    public Gee.List<BatchImportResult> all = new Gee.ArrayList<BatchImportResult>();
    public GLib.Timer timer;
    
    public ImportManifest(Gee.List<BatchImportJob>? prefailed = null,
        Gee.List<BatchImportJob>? pre_already_imported = null) {
        this.timer = new Timer();
        if (prefailed != null) {
            foreach (BatchImportJob job in prefailed) {
                BatchImportResult batch_result = new BatchImportResult(job, null, 
                    job.get_source_identifier(), job.get_dest_identifier(), null,
                    ImportResult.FILE_ERROR);
                    
                add_result(batch_result);
            }
        }
        
        if (pre_already_imported != null) {
            foreach (BatchImportJob job in pre_already_imported) {
                BatchImportResult batch_result = new BatchImportResult(job,
                    File.new_for_path(job.get_basename()),
                    job.get_source_identifier(), job.get_dest_identifier(),
                    job.get_duplicated_file(), ImportResult.PHOTO_EXISTS);
                
                add_result(batch_result);
            }
        }
    }
    
    public void add_result(BatchImportResult batch_result) {
        bool reported = true;
        switch (batch_result.result) {
            case ImportResult.SUCCESS:
                success.add(batch_result);
            break;

            case ImportResult.USER_ABORT:
                if (batch_result.file != null && !query_is_directory(batch_result.file))
                    aborted.add(batch_result);
                else
                    reported = false;
            break;

            case ImportResult.UNSUPPORTED_FORMAT:
                skipped_photos.add(batch_result);
            break;

            case ImportResult.NOT_A_FILE:
            case ImportResult.NOT_AN_IMAGE:
                skipped_files.add(batch_result);
            break;
            
            case ImportResult.PHOTO_EXISTS:
                already_imported.add(batch_result);
            break;
            
            case ImportResult.CAMERA_ERROR:
                camera_failed.add(batch_result);
            break;
            
            case ImportResult.FILE_WRITE_ERROR:
                write_failed.add(batch_result);
            break;
            
            case ImportResult.PIXBUF_CORRUPT_IMAGE:
                corrupt_files.add(batch_result);
            break;
            
            default:
                failed.add(batch_result);
            break;
        }
        
        if (reported)
            all.add(batch_result);
    }
}

// BatchImport performs the work of taking a file (supplied by BatchImportJob's) and properly importing
// it into the system, including database additions and thumbnail creation.  It can be monitored by
// multiple observers, but only one ImportReporter can be registered.
//
// TODO: With background threads. the better way to implement this is via a FSM (finite state 
// machine) that exists in states and responds to various events thrown off by the background
// jobs.  However, getting this code to a point that it works with threads is task enough, so it
// will have to wait (especially since we'll want to write a generic FSM engine).
public class BatchImport : Object {
    private const int WORK_SNIFFER_THROBBER_MSEC = 125;
    
    // PrepareFilesJob hands the first prepared file to the import workers at once, and the
    // rest in clusters of at most this many files or this much time. Every cluster blocks
    // PrepareFilesJob until the main thread has taken it, so do not send them too often.
    private const int64 DEFAULT_HASH_AHEAD_MB = 2048;
    
    private static int64 get_hash_ahead_bytes() {
        string? value = Environment.get_variable("SHOTWELL_HASH_AHEAD_MB");
        int64 mb = (value == null || value == "") ? DEFAULT_HASH_AHEAD_MB : int64.parse(value);
        
        return ((mb > 0) ? mb : DEFAULT_HASH_AHEAD_MB) * 1024 * 1024;
    }
    
    public const int REPORT_EVERY_N_PREPARED_FILES = 100;
    public const int REPORT_PREPARED_FILES_EVERY_N_MSEC = 500;
    
    private const int READY_SOURCES_COUNT_OVERFLOW = 10;
    
    // the outcomes of the v2 pipeline that wait for the main loop, and the time it takes for them at a time
    private const int V2_MAX_PENDING = 256;
    private const int V2_TICK_BUDGET_MSEC = 10;
    
    private const int DISPLAY_QUEUE_TIMER_MSEC = 125;
    private const int DISPLAY_QUEUE_TICK_BUDGET_MSEC = 10;
    
    private static Workers feeder_workers = new Workers(1, false);
    private static Workers import_workers = new Workers(Workers.thread_per_cpu_minus_one(), false);
    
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
#if !NO_DUPE_DETECTION
    // by XXH3: every file of the import has one, even when the library has none yet
    private Gee.HashMap<string, File> imported_full_hash_table = new Gee.HashMap<string, File>();
#endif
    private uint throbber_id = 0;
    // The bytes of the files that have been hashed and have not been handed to a worker yet. The
    // feeder hashes faster than the workers copy, and a file that waits too long is gone from the
    // page cache when its copy reads it again. SHOTWELL_HASH_AHEAD_MB changes it.
    private ByteBudget hash_ahead_budget = new ByteBudget(get_hash_ahead_bytes());
    private uint max_outstanding_import_jobs = Workers.thread_per_cpu_minus_one();
    private bool untrash_duplicates = true;
    private bool mark_duplicates_online = true;
    
    // These queues are staging queues, holding batches of work that must happen in the import
    // process, working on them all at once to minimize overhead.
    private Gee.List<PreparedFile> ready_files = new Gee.LinkedList<PreparedFile>();
    private Gee.List<CompletedImportObject> ready_thumbnails =
        new Gee.LinkedList<CompletedImportObject>();
    private Gee.List<CompletedImportObject> display_imported_queue =
        new Gee.LinkedList<CompletedImportObject>();
    private Gee.List<CompletedImportObject> ready_sources = new Gee.LinkedList<CompletedImportObject>();
    
    // The state of the v2 pipeline (SHOTWELL_IMPORT_PIPELINE=v2), see "The v2 pipeline" below
    private ImportPipeline<V2Analysis>? v2_pipeline = null;
    private Cancellable v2_cancellable = new Cancellable();
    private Gee.LinkedList<ImportOutcome<V2Analysis>> v2_pending = new Gee.LinkedList<ImportOutcome<V2Analysis>>();
    private Mutex v2_mutex = Mutex();
    private Cond v2_cond = Cond();
    private bool v2_drain_scheduled = false;
    private ImportResult v2_abort = ImportResult.SUCCESS;
    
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
    
    public bool get_untrash_duplicates() {
        return untrash_duplicates;
    }
    
    public void set_untrash_duplicates(bool untrash_duplicates) {
        this.untrash_duplicates = untrash_duplicates;
    }
    
    public bool get_mark_duplicates_online() {
        return mark_duplicates_online;
    }
    
    public void set_mark_duplicates_online(bool mark_duplicates_online) {
        this.mark_duplicates_online = mark_duplicates_online;
    }
    
    private void log_status(string where) {
#if TRACE_IMPORT
        debug("%s: to_perform=%d completed=%d ready_files=%d ready_thumbnails=%d display_queue=%d ready_sources=%d",
            where, file_imports_to_perform, file_imports_completed, ready_files.size,
            ready_thumbnails.size, display_imported_queue.size, ready_sources.size);
        debug("%s workers: feeder=%d import=%d", where, feeder_workers.get_pending_job_count(),
            import_workers.get_pending_job_count());
#endif
    }
    
    private bool report_failure(BatchImportResult import_result) {
        bool proceed = true;
        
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
        
        // fire this signal only once, and only on non-user aborts
        if (import_result.result.is_nonuser_abort() && proceed) {
            fatal_error(import_result.result, import_result.errmsg);
            proceed = false;
        }
        
        return proceed;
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
    
    private bool report_failures(BackgroundImportJob background_job) {
        bool proceed = true;
        
        foreach (BatchImportResult import_result in background_job.failed) {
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
        
        log_status("Import completed: %s".printf(where));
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
        
        // fire off a background job to generate all FileToPrepare work
        feeder_workers.enqueue(new WorkSniffer(this, jobs, on_work_sniffed_out, cancellable,
            on_sniffer_cancelled, skipset));
        throbber_id = Timeout.add(WORK_SNIFFER_THROBBER_MSEC, on_sniffer_working);
    }
    
    //
    // WorkSniffer stage
    //
    
    private bool on_sniffer_working() {
        report_progress(0);
        
        return true;
    }
    
    private void on_work_sniffed_out(BackgroundJob j) {
        assert(!completed);
        
        WorkSniffer sniffer = (WorkSniffer) j;
        
        log_status("on_work_sniffed_out");
        
        if (!report_failures(sniffer) || sniffer.files_to_prepare.size == 0) {
            report_completed("work sniffed out: nothing to do");
            
            return;
        }
        
        total_bytes = sniffer.total_bytes;
        
        if (v2_requested()) {
            start_v2(sniffer.files_to_prepare);
            
            if (throbber_id > 0) {
                Source.remove(throbber_id);
                throbber_id = 0;
            }
            
            return;
        }
        
        // submit single background job to go out and prepare all the files, reporting back when/if
        // they're ready for import; this is important because gPhoto can't handle multiple accesses
        // to a camera without fat locking, and it's just not worth it.  Serializing the imports
        // also means the user sees the photos coming in in (roughly) the order they selected them
        // on the screen
        PrepareFilesJob prepare_files_job = new PrepareFilesJob(this, sniffer.files_to_prepare, 
            on_file_prepared, on_files_prepared, cancellable, on_file_prepare_cancelled,
            hash_ahead_budget);
        
        feeder_workers.enqueue(prepare_files_job);
        
        if (throbber_id > 0) {
            Source.remove(throbber_id);
            throbber_id = 0;
        }
    }
    
    private void on_sniffer_cancelled(BackgroundJob j) {
        assert(!completed);
        
        WorkSniffer sniffer = (WorkSniffer) j;
        
        log_status("on_sniffer_cancelled");
        
        report_failures(sniffer);
        report_completed("work sniffer cancelled");
        
        if (throbber_id > 0) {
            Source.remove(throbber_id);
            throbber_id = 0;
        }
    }
    
    //
    // PrepareFiles stage
    //
    
    private void flush_import_jobs() {
        // flush ready thumbnails before ready files because PreparedFileImportJob is more intense
        // than ThumbnailWriterJob; reversing this order causes work to back up in ready_thumbnails
        // and takes longer for the user to see progress (which is only reported after the thumbnail
        // has been written)
        while (ready_thumbnails.size > 0 && import_workers.get_pending_job_count() < max_outstanding_import_jobs) {
            import_workers.enqueue(new ThumbnailWriterJob(this, ready_thumbnails.remove_at(0),
                on_thumbnail_writer_completed, cancellable, on_thumbnail_writer_cancelled));
        }
        
        while(ready_files.size > 0 && import_workers.get_pending_job_count() < max_outstanding_import_jobs) {
            PreparedFile prepared_file = ready_files.remove_at(0);
            // its copy reads the file now: the feeder may hash more. (A prepared file that is
            // dropped as a duplicate or a failure gives its bytes back when it is freed.)
            prepared_file.release_budget();
            import_workers.enqueue(new PreparedFileImportJob(this, prepared_file,
                import_roll.import_id, Config.Facade.get_instance().get_default_raw_developer(),
                on_import_files_completed, cancellable, on_import_files_cancelled));
        }
    }
    
    // This checks for duplicates in the current import batch, which may not already be in the
    // library and therefore not detected there.
    private File? get_in_current_import(PreparedFile prepared_file) {
#if !NO_DUPE_DETECTION
        string? full_xxh3 = prepared_file.full.xxh3;
        if (full_xxh3 != null && imported_full_hash_table.has_key(full_xxh3))
            return imported_full_hash_table.get(full_xxh3);
        
        // add for next one
        if (full_xxh3 != null)
            imported_full_hash_table.set(full_xxh3, prepared_file.file);
#endif
        return null;
    }
    
    // Called when a cluster of files are located and deemed proper for import by PrepareFiledJob
    private void on_file_prepared(BackgroundJob j, NotificationObject? user) {
        assert(!completed);
        
        PreparedFileCluster cluster = (PreparedFileCluster) user;
        
        log_status("on_file_prepared (%d files)".printf(cluster.list.size));
        
        process_prepared_files.begin(cluster.list);
    }
    
    // TODO: This logic can be cleaned up.  Attempt to remove all calls to
    // the database, as it's a blocking call (use in-memory lookups whenever possible)
    private async void process_prepared_files(Gee.List<PreparedFile> list) {
        foreach (PreparedFile prepared_file in list) {
            Idle.add(process_prepared_files.callback);
            yield;
#if BENCHMARK
            var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_PROCESS_PREPARED_FILE); bench_scope.start();
#endif
            
            if (!check_prepared_file(prepared_file))
                continue;
            
            report_progress(0);
            ready_files.add(prepared_file);
        }
        
        flush_import_jobs();
    }
    
    // Decides what the library has to say about a prepared file, in the order of the import: whether it is
    // registered already, a duplicate (of the library or of an earlier file of this import), in the trash or
    // offline. A file that is any of those is reported (or revived, and then counted as imported) and the
    // result is false. True if the file is to be imported.
    private bool check_prepared_file(PreparedFile prepared_file) {
        BatchImportResult import_result = null;
        
        // first check if file is already registered as a media object
        
        LibraryPhotoSourceCollection.State photo_state;
        LibraryPhoto? photo = LibraryPhoto.global.get_state_by_file(prepared_file.file,
            out photo_state);
        if (photo != null) {
            switch (photo_state) {
                case LibraryPhotoSourceCollection.State.ONLINE:
                case LibraryPhotoSourceCollection.State.OFFLINE:
                case LibraryPhotoSourceCollection.State.EDITABLE:
                case LibraryPhotoSourceCollection.State.DEVELOPER:
                    import_result = new BatchImportResult(prepared_file.job, prepared_file.file,
                        prepared_file.file.get_path(), prepared_file.file.get_path(),
                        DuplicatedFile.create_from_file(photo.get_master_file()),
                        ImportResult.PHOTO_EXISTS);
                    
                    if (photo_state == LibraryPhotoSourceCollection.State.OFFLINE)
                        photo.mark_online();
                break;
                
                case LibraryPhotoSourceCollection.State.TRASH:
                    // let the code below deal with it
                break;
                
                default:
                    error("Unknown LibraryPhotoSourceCollection state: %s", photo_state.to_string());
            }
        }
        
        if (import_result != null) {
            report_failure(import_result);
            file_import_complete();
            
            return false;
        }
        
        VideoSourceCollection.State video_state;
        Video? video = Video.global.get_state_by_file(prepared_file.file, out video_state);
        if (video != null) {
            switch (video_state) {
                case VideoSourceCollection.State.ONLINE:
                case VideoSourceCollection.State.OFFLINE:
                    import_result = new BatchImportResult(prepared_file.job, prepared_file.file,
                        prepared_file.file.get_path(), prepared_file.file.get_path(),
                        DuplicatedFile.create_from_file(video.get_master_file()),
                        ImportResult.PHOTO_EXISTS);
                    
                    if (video_state == VideoSourceCollection.State.OFFLINE)
                        video.mark_online();
                break;
                
                case VideoSourceCollection.State.TRASH:
                    // let the code below deal with it
                break;
                
                default:
                    error("Unknown VideoSourceCollection state: %s", video_state.to_string());
            }
        }
        
        if (import_result != null) {
            report_failure(import_result);
            file_import_complete();
            
            return false;
        }
        
        // now check if the file is a duplicate
        
        if (prepared_file.is_video && Video.is_duplicate(prepared_file.file, prepared_file.full)) {
            VideoID[] duplicate_ids =
                VideoTable.get_instance().get_duplicate_ids(prepared_file.file,
                prepared_file.full);
            assert(duplicate_ids.length > 0);
            
            DuplicatedFile? duplicated_file =
                DuplicatedFile.create_from_video_id(duplicate_ids[0]);
            
            ImportResult result_code = ImportResult.PHOTO_EXISTS;
            if (mark_duplicates_online) {
                Video? dupe_video =
                    (Video) Video.global.get_offline_bin().fetch_by_master_file(prepared_file.file);
                if (dupe_video == null)
                    dupe_video = (Video) Video.global.get_offline_bin().fetch_by_hashes(prepared_file.full);
                
                if(dupe_video != null) {
                    debug("duplicate video found offline, marking as online: %s",
                        prepared_file.file.get_path());
                    
                    dupe_video.set_master_file(prepared_file.file);
                    dupe_video.mark_online();
                    
                    duplicated_file = null;
                    
                    manifest.imported.add(dupe_video);
                    report_progress(dupe_video.get_filesize());
                    file_import_complete();
                    
                    result_code = ImportResult.SUCCESS;
                }
            }
            
            import_result = new BatchImportResult(prepared_file.job, prepared_file.file, 
                prepared_file.file.get_path(), prepared_file.file.get_path(), duplicated_file,
                result_code);
            
            if (result_code == ImportResult.SUCCESS) {
                manifest.add_result(import_result);
                
                return false;
            }
        }
        
        if (get_in_current_import(prepared_file) != null) {
            // this looks for duplicates within the import set, since Photo.is_duplicate
            // only looks within already-imported photos for dupes
            import_result = new BatchImportResult(prepared_file.job, prepared_file.file,
                prepared_file.file.get_path(), prepared_file.file.get_path(),
                DuplicatedFile.create_from_file(get_in_current_import(prepared_file)),
                ImportResult.PHOTO_EXISTS);
        } else if (Photo.is_duplicate(prepared_file.file, null, prepared_file.full,
            prepared_file.file_format)) {
            if (untrash_duplicates) {
                // If a file is being linked and has a dupe in the trash, we take it out of the trash
                // and revert its edits.
                photo = LibraryPhoto.global.get_trashed_by_file(prepared_file.file);
                
                if (photo == null && !prepared_file.full.is_empty())
                    photo = LibraryPhoto.global.get_trashed_by_hashes(prepared_file.full);
                
                if (photo != null) {
                    debug("duplicate linked photo found in trash, untrashing and removing transforms for %s",
                        prepared_file.file.get_path());
                    
                    photo.set_master_file(prepared_file.file);
                    photo.untrash();
                    photo.remove_all_transformations();
                }
            }
            
            if (photo == null && mark_duplicates_online) {
                // if a duplicate is found marked offline, make it online
                photo = LibraryPhoto.global.get_offline_by_file(prepared_file.file);
                
                if (photo == null && !prepared_file.full.is_empty())
                    photo = LibraryPhoto.global.get_offline_by_hashes(prepared_file.full);
                
                if (photo != null) {
                    debug("duplicate photo found marked offline, marking online: %s",
                        prepared_file.file.get_path());
                    
                    photo.set_master_file(prepared_file.file);
                    photo.mark_online();
                }
            }
            
            if (photo != null) {
                import_result = new BatchImportResult(prepared_file.job, prepared_file.file,
                    prepared_file.file.get_path(), prepared_file.file.get_path(), null,
                    ImportResult.SUCCESS);
                
                manifest.imported.add(photo);
                manifest.add_result(import_result);
                
                report_progress(photo.get_filesize());
                file_import_complete();
                
                return false;
            }
            
            debug("duplicate photo detected, not importing %s", prepared_file.file.get_path());
            
            PhotoID[] photo_ids =
                PhotoTable.get_instance().get_duplicate_ids(prepared_file.file, null,
                prepared_file.full, prepared_file.file_format);
            assert(photo_ids.length > 0);
            
            DuplicatedFile duplicated_file = DuplicatedFile.create_from_photo_id(photo_ids[0]);
            
            import_result = new BatchImportResult(prepared_file.job, prepared_file.file, 
                prepared_file.file.get_path(), prepared_file.file.get_path(), duplicated_file,
                ImportResult.PHOTO_EXISTS); 
        }
        
        if (import_result != null) {
            report_failure(import_result);
            file_import_complete();
            
            return false;
        }
        
        
        return true;
    }
    
    private void done_preparing_files(BackgroundJob j, string caller) {
        assert(!completed);
        
        PrepareFilesJob prepare_files_job = (PrepareFilesJob) j;
        
        report_failures(prepare_files_job);
        
        // mark this job as completed and record how many file imports must finish to be complete
        file_imports_to_perform = prepare_files_job.prepared_files;
        assert(file_imports_to_perform >= file_imports_completed);
        
        log_status(caller);
        
        // this call can result in report_completed() being called, so don't call twice
        flush_import_jobs();
        
        // if none prepared, then none outstanding (or will become outstanding, depending on how
        // the notifications are queued)
        if (file_imports_to_perform == 0 && !completed)
            report_completed("no files prepared for import");
        else if (file_imports_completed == file_imports_to_perform && !completed)
            report_completed("completed preparing files, all outstanding imports completed");
    }
    
    private void on_files_prepared(BackgroundJob j) {
        done_preparing_files(j, "on_files_prepared");
    }
    
    private void on_file_prepare_cancelled(BackgroundJob j) {
        done_preparing_files(j, "on_file_prepare_cancelled");
    }
    
    //
    // Files ready for import stage
    //
    
    private void on_import_files_completed(BackgroundJob j) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_IMPORT_FILES_COMPLETED); bench_scope.start();
#endif
        assert(!completed);
        
        PreparedFileImportJob job = (PreparedFileImportJob) j;
        
        log_status("on_import_files_completed");
        
        // should be ready in some form
        assert(job.not_ready == null);
        
        // mark failed photo
        if (job.failed != null) {
            assert(job.failed.result != ImportResult.SUCCESS);
            
            report_failure(job.failed);
            file_import_complete();
        }
        
        // resurrect ready photos before adding to database and rest of system ... this is more
        // efficient than doing them one at a time
        if (job.ready != null)
            import_ready(job.ready);
        
        flush_import_jobs();
    }
    
    // Puts a file that has been copied and prepared into the library: its row, its tombstone, the RAW developer
    // and the association of its RAW+JPEG pair. What is left to do for it is its thumbnails.
    private void import_ready(ReadyForImport ready) {
        assert(ready.batch_result.result == ImportResult.SUCCESS);
        
        Tombstone? tombstone = Tombstone.global.locate(ready.final_file);
        if (tombstone != null)
            Tombstone.global.resurrect(tombstone);
    
        // import ready photos into database
        MediaSource? source = null;
        bool regenerate_thumbnails = false;
        if (ready.is_video) {
            ready.batch_result.result = Video.import_create(ready.video_import_params,
                out source);
        } else {
            ready.batch_result.result = LibraryPhoto.import_create(ready.photo_import_params,
                out source);
            Photo photo = source as Photo;
            
            if (ready.photo_import_params.final_associated_file != null) {
                // Associate RAW+JPEG in database.
                BackingPhotoRow bpr = new BackingPhotoRow();
                bpr.file_format = PhotoFileFormat.JFIF;
                bpr.filepath = ready.photo_import_params.final_associated_file.get_path();
                debug("Associating %s with sibling %s", ((Photo) source).get_file().get_path(),
                    bpr.filepath);
                try {
                    // no notification, which would regenerate the thumbnails; see below
                    ((Photo) source).add_backing_photo_for_development(RawDeveloper.CAMERA, bpr,
                        false);
                } catch (Error e) {
                    warning("Unable to associate JPEG with RAW. File: %s Error: %s", 
                        bpr.filepath, e.message);
                }
            }
            
            // Set the default developer for raw photos
            if (photo.get_master_file_format() == PhotoFileFormat.RAW) {
                RawDeveloper d = Config.Facade.get_instance().get_default_raw_developer();
                if (d == RawDeveloper.CAMERA && !photo.is_raw_developer_available(d))
                    d = RawDeveloper.EMBEDDED;
                
                photo.set_default_raw_developer(d);
                photo.set_raw_developer(d, false, false,
                    ready.photo_import_params.raw_development);
            }
            
            // set_raw_developer() made a different development than the import worker
            if (ready.photo_import_params.raw_development != null)
                ready.photo_import_params.raw_development.delete_if_unused();
            
            // The import worker made the thumbnails of a RAW+JPEG pair from the image it
            // expected the photo to show. If the photo shows anything else, they are
            // regenerated from what it shows once they have been written, as attaching the
            // camera JPEG with a notification did before
            if (ready.photo_import_params.final_associated_file != null) {
                BackingPhotoRow? thumbnails_backing = ready.photo_import_params.thumbnails_backing;
                regenerate_thumbnails = thumbnails_backing == null || !photo.is_untransformed_development(
                    ready.photo_import_params.thumbnails_developer, thumbnails_backing);
            }
        }
        
        if (ready.batch_result.result != ImportResult.SUCCESS) {
            debug("on_import_file_completed: %s", ready.batch_result.result.to_string());
            
            report_failure(ready.batch_result);
            file_import_complete();
        } else {
            CompletedImportObject completed = new CompletedImportObject(source,
                ready.get_thumbnails(), ready.prepared_file.job, ready.batch_result, ready.preview);
            completed.encoded = ready.encoded;
            completed.regenerate_thumbnails = regenerate_thumbnails;
            ready_thumbnails.add(completed);
        }
    }
    
    private void on_import_files_cancelled(BackgroundJob j) {
        assert(!completed);
        
        PreparedFileImportJob job = (PreparedFileImportJob) j;
        
        log_status("on_import_files_cancelled");
        
        if (job.not_ready != null) {
            report_failure(new BatchImportResult(job.not_ready.job, job.not_ready.file,
                job.not_ready.file.get_path(), job.not_ready.file.get_path(), null, 
                ImportResult.USER_ABORT));
            file_import_complete();
        }
        
        if (job.failed != null) {
            report_failure(job.failed);
            file_import_complete();
        }
        
        if (job.ready != null) {
            report_failure(job.ready.abort());
            file_import_complete();
        }
        
        flush_import_jobs();
    }
    
    //
    // The v2 pipeline
    //
    // ImportPipeline reads, hashes, analyzes and writes the files, in parallel and in memory, and gives the
    // outcomes in the order of the files. What is left here is what only the library can decide, on the main
    // thread and in that order: what a duplicate, a file in the trash or an offline photo is, the row, the
    // tombstone, the RAW developer, and the reports. It uses the same checks (check_prepared_file()) and the
    // same registration (import_ready()) as the stages above, which it replaces for what it handles: the
    // import of files and folders (every job is a FileImportJob).
    //
    
    private bool v2_requested() {
        if (Environment.get_variable("SHOTWELL_IMPORT_PIPELINE") != "v2")
            return false;
        
        foreach (BatchImportJob job in jobs) {
            if (!(job is FileImportJob))
                return false;
        }
        
        return true;
    }
    
    private static int get_v2_thread_count(string variable, int default_count) {
        string? value = Environment.get_variable(variable);
        int count = (value == null || value == "") ? 0 : int.parse(value);
        
        return (count >= 1 && count <= 64) ? count : default_count;
    }
    
    private void start_v2(Gee.List<FileToPrepare> files) {
        Gee.ArrayList<ImportItem> items = new Gee.ArrayList<ImportItem>();
        foreach (FileToPrepare file_to_prepare in files) {
            BatchImportJob job = file_to_prepare.job;
            File? file = file_to_prepare.file;
            File? associated = (file_to_prepare.associated != null) ? file_to_prepare.associated.file : null;
            bool copy_to_library = file_to_prepare.copy_to_library;
            
            // a file that is not found yet is offered by its job (for these jobs, the file they were made with)
            try {
                if (file == null && !job.prepare(out file, out copy_to_library, cancellable))
                    throw new FileError.FAILED("The job gave no file");
                
                if (associated == null && file_to_prepare.associated != null) {
                    bool ignored;
                    file_to_prepare.associated.job.prepare(out associated, out ignored, cancellable);
                }
            } catch (Error err) {
                report_failure(new BatchImportResult.from_error(job, null, job.get_source_identifier(),
                    job.get_dest_identifier(), err, ImportResult.FILE_ERROR));
                
                continue;
            }
            
            items.add(new ImportItem(file.get_path(), new V2Request(job, file, associated, copy_to_library,
                VideoReader.is_supported_video_file(file))));
        }
        
        if (items.size == 0) {
            report_completed("no files prepared for import");
            
            return;
        }
        
        file_imports_to_perform = items.size;
        
        // a failure that stops the import (a full disk) is reported for each of the files that are left,
        // as the stages above do; it is not the user's cancel
        cancellable.cancelled.connect(() => { v2_cancellable.cancel(); });
        
        V2Stages stages = new V2Stages(import_roll.import_id,
            Config.Facade.get_instance().get_default_raw_developer(),
            new ImportIndex(get_known_hashes()));
        v2_pipeline = new ImportPipeline<V2Analysis>(stages, get_v2_thread_count("SHOTWELL_HASH_THREADS", 4),
            get_v2_thread_count("SHOTWELL_IMPORT_WORKERS", (int) Workers.thread_per_cpu_minus_one()),
            get_hash_ahead_bytes(), LegacyHashes.may_match_any());
        v2_pipeline.start(items, v2_cancellable);
        
        new Thread<bool>("import-collect", v2_collect);
    }
    
    // The contents the library has, of photos and videos in any state
    private static Gee.HashSet<string> get_known_hashes() {
        Gee.HashSet<string> known = PhotoTable.get_instance().get_all_xxh3();
        known.add_all(VideoTable.get_instance().get_all_xxh3());
        
        return known;
    }
    
    // The thread that takes the outcomes of the pipeline in order and gives them to the main loop, no more than
    // a few hundred ahead of what it has done with
    private bool v2_collect() {
        for (;;) {
            ImportOutcome<V2Analysis>? outcome;
            try {
                outcome = v2_pipeline.take_outcome();
            } catch (Error err) {
                warning("Unable to collect the outcomes of the import: %s", err.message);
                
                break;
            }
            
            if (outcome == null)
                break;
            
            v2_mutex.lock();
            while (v2_pending.size >= V2_MAX_PENDING)
                v2_cond.wait(v2_mutex);
            
            v2_pending.add(outcome);
            if (!v2_drain_scheduled) {
                v2_drain_scheduled = true;
                Idle.add(v2_drain);
            }
            v2_mutex.unlock();
        }
        
        v2_pipeline.join();
        
        return true;
    }
    
    // Called by the main loop: registers the outcomes that have come, until the time of a tick is used up
    private bool v2_drain() {
        int64 deadline = get_monotonic_time() + V2_TICK_BUDGET_MSEC * 1000;
        for (;;) {
            ImportOutcome<V2Analysis> outcome;
            v2_mutex.lock();
            if (v2_pending.size == 0) {
                v2_drain_scheduled = false;
                v2_mutex.unlock();
                
                break;
            }
            outcome = v2_pending.remove_at(0);
            v2_cond.signal();
            v2_mutex.unlock();
            
            v2_process(outcome);
            
            if (get_monotonic_time() > deadline) {
                flush_import_jobs();
                
                v2_mutex.lock();
                bool more = v2_pending.size > 0;
                if (!more)
                    v2_drain_scheduled = false;
                v2_mutex.unlock();
                
                return more;
            }
        }
        
        flush_import_jobs();
        
        return false;
    }
    
    private void v2_report(V2Request request, BatchImportResult result) {
        report_failure(result);
        file_import_complete();
        
        if (result.result.is_nonuser_abort() && v2_abort == ImportResult.SUCCESS) {
            v2_abort = result.result;
            v2_cancellable.cancel();
        }
    }
    
    // What was written for a file that is not imported after all
    private void v2_discard(V2Request request, V2Analysis analysis) {
        if (analysis.ready != null) {
            analysis.ready.abort();
        } else if (analysis.final_file != null && !analysis.final_file.equal(request.file)) {
            try {
                analysis.final_file.delete(null);
            } catch (Error err) {
                warning("Unable to delete copy of file that is not imported %s: %s",
                    analysis.final_file.get_path(), err.message);
            }
        }
    }
    
    private void v2_process(ImportOutcome<V2Analysis> outcome) {
        V2Request request = (V2Request) outcome.item.source_data;
        V2Analysis analysis = outcome.analysis;
        BatchImportJob job = request.job;
        File file = request.file;
        
        if (v2_abort != ImportResult.SUCCESS && outcome.error == null) {
            // the import has been stopped by a failure: the files that are left are failures of it
            v2_discard(request, analysis);
            v2_report(request, new BatchImportResult(job, file, job.get_source_identifier(), file.get_path(),
                null, v2_abort));
            
            return;
        }
        
        if (outcome.error != null) {
            // not read (the failure of the reader), or the analysis or the copy failed
            BatchImportResult failure;
            if (outcome.facts == null) {
                ImportResult result = outcome.error.matches(IOError.quark(), IOError.CANCELLED)
                    ? ImportResult.USER_ABORT : ImportResult.FILE_ERROR;
                if (result != ImportResult.USER_ABORT)
                    warning("Unable to read file %s: %s", file.get_path(), outcome.error.message);
                
                failure = new BatchImportResult(job, file, job.get_source_identifier(), file.get_path(),
                    null, result);
            } else {
                warning("Import error %s: %s", file.get_path(), outcome.error.message);
                
                failure = new BatchImportResult.from_error(job, file, job.get_source_identifier(),
                    file.get_path(), outcome.error, ImportResult.FILE_ERROR);
            }
            
            v2_report(request, failure);
            
            return;
        }
        
        if (analysis.result != ImportResult.SUCCESS) {
            v2_report(request, new BatchImportResult(job, file, job.get_source_identifier(), file.get_path(),
                null, analysis.result));
            
            return;
        }
        
        PreparedFile prepared_file = request.make_prepared_file(outcome.facts);
        if (!check_prepared_file(prepared_file)) {
            v2_discard(request, analysis);
            
            return;
        }
        
        if (analysis.skipped) {
            // the contents were known when the file was looked at, and are not any more (the photo has been
            // removed since): nothing was made for the file
            warning("Not importing %s: its contents were in the library when it was read, and are not now",
                file.get_path());
            v2_report(request, new BatchImportResult(job, file, job.get_source_identifier(), file.get_path(),
                null, ImportResult.FILE_ERROR));
            
            return;
        }
        
        if (analysis.failed != null) {
            v2_report(request, analysis.failed);
            
            return;
        }
        
        ReadyForImport ready = analysis.ready;
        if (ready == null) {
            PhotoImportParams params = new PhotoImportParams(analysis.final_file, null, import_roll.import_id,
                PhotoFileSniffer.Options.GET_ALL, null, null, null);
            params.row = analysis.photo.row;
            params.keywords = analysis.photo.keywords;
            params.hierarchical_keywords = analysis.photo.hierarchical_keywords;
            
            ready = new ReadyForImport(analysis.final_file, prepared_file, params, null,
                new BatchImportResult(job, analysis.final_file, analysis.final_file.get_path(),
                analysis.final_file.get_path(), null, ImportResult.SUCCESS));
            ready.encoded = analysis.photo.thumbnails;
            ready.preview = analysis.photo.get_preview();
        }
        
        report_progress(0);
        import_ready(ready);
    }
    
    //
    // ThumbnailWriter stage
    //
    // Because the LibraryPhoto has been created at this stage, any cancelled work must also
    // destroy the LibraryPhoto.
    //
    
    private void on_thumbnail_writer_completed(BackgroundJob j) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_THUMBNAIL_WRITER_COMPLETED); bench_scope.start();
#endif
        assert(!completed);
        
        ThumbnailWriterJob job = (ThumbnailWriterJob) j;
        CompletedImportObject completed = job.completed_import_source;
        
        log_status("on_thumbnail_writer_completed");
        
        if (completed.batch_result.result != ImportResult.SUCCESS) {
            warning("Failed to import %s: unable to write thumbnails (%s)",
                completed.source.to_string(), completed.batch_result.result.to_string());
            
            if (completed.source is LibraryPhoto)
                LibraryPhoto.import_failed(completed.source as LibraryPhoto);
            else if (completed.source is Video)
                Video.import_failed(completed.source as Video);

            report_failure(completed.batch_result);
            file_import_complete();
        } else {
            manifest.imported.add(completed.source);
            manifest.add_result(completed.batch_result);
            
            // see on_import_files_completed()
            if (completed.regenerate_thumbnails) {
                debug("Regenerating the thumbnails of %s", completed.source.to_string());
                ((LibraryPhoto) completed.source).notify_altered(new Alteration("image", "developer"));
            }
            
            display_imported_queue.add(completed);
        }
        
        flush_import_jobs();
    }
    
    private void on_thumbnail_writer_cancelled(BackgroundJob j) {
        assert(!completed);
        
        ThumbnailWriterJob job = (ThumbnailWriterJob) j;
        CompletedImportObject completed = job.completed_import_source;
        
        log_status("on_thumbnail_writer_cancelled");
        
        if (completed.source is LibraryPhoto)
            LibraryPhoto.import_failed(completed.source as LibraryPhoto);
        else if (completed.source is Video)
            Video.import_failed(completed.source as Video);

        report_failure(completed.batch_result);
        file_import_complete();
        
        flush_import_jobs();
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
        
        log_status("flush_ready_sources (%d)".printf(ready_sources.size));
        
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
        
        LibraryPhoto.global.import_many(photos);
        Video.global.import_many(videos);
        
        // allow the BatchImportJob to perform final work on the MediaSource
        foreach (MediaSource media in completion_list.keys) {
            try {
                completion_list.get(media).complete(media, import_roll);
            } catch (Error err) {
                warning("Completion error when finalizing import of %s: %s", media.to_string(),
                    err.message);
            }
        }
        
        // generate events for MediaSources not yet assigned
        Event.generate_many_events(all, import_roll.generated_events);
        
        Tag.global.thaw_notifications();
        Event.global.thaw_notifications();
        MediaCollectionRegistry.get_instance().commit_transaction_on_all();
        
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
        
        log_status("display_imported_timer");
        
        // hand over every source that is ready, in the order they finished, until the time budget
        // of this tick is used up; the rest wait for the next tick, so the GTK event queue still
        // gets a chance to operate
        int64 deadline = get_monotonic_time() + DISPLAY_QUEUE_TICK_BUDGET_MSEC * 1000;
        bool more = true;
        while (more) {
            CompletedImportObject completed_object = display_imported_queue.remove_at(0);
            
            // stash preview for reporting progress
            Gdk.Pixbuf user_preview = completed_object.user_preview;
            
            // expensive pixbufs no longer needed
            completed_object.user_preview = null;
            completed_object.thumbnails = null;
            
            // Stage the number of ready media objects to incorporate into the system rather than
            // doing them one at a time, to keep the UI thread responsive.
            // NOTE: completed_object must be added prior to file_import_complete()
            ready_sources.add(completed_object);
            
            // decide now whether another source follows in this burst, as "imported" reports it
            more = display_imported_queue.size > 0 && get_monotonic_time() < deadline;
            imported(completed_object.source, user_preview, more ? display_imported_queue.size : 0);
            // If we have a photo, use master size. For RAW import, we might end up with reporting
            // the size of the (much smaller) JPEG which will look like no progress at all
            if (completed_object.source is PhotoSource) {
                var photo_source = completed_object.source as PhotoSource;
                report_progress(photo_source.get_master_filesize());
            } else {
                report_progress(completed_object.source.get_filesize());
            }
            file_import_complete();
        }
        
        if (ready_sources.size >= READY_SOURCES_COUNT_OVERFLOW || cancellable.is_cancelled())
            flush_ready_sources();
        
        return true;
    }
} /* class BatchImport */

public class DuplicatedFile : Object {
    private VideoID? video_id;
    private PhotoID? photo_id;
    private File? file;
    
    private DuplicatedFile() {
        this.video_id = null;
        this.photo_id = null;
        this.file = null;
    }
    
    public static DuplicatedFile create_from_photo_id(PhotoID photo_id) {
        assert(photo_id.is_valid());
        
        DuplicatedFile result = new DuplicatedFile();
        result.photo_id = photo_id;
        return result;
    }
    
    public static DuplicatedFile create_from_video_id(VideoID video_id) {
        assert(video_id.is_valid());
        
        DuplicatedFile result = new DuplicatedFile();
        result.video_id = video_id;
        return result;
    }
    
    public static DuplicatedFile create_from_file(File file) {
        DuplicatedFile result = new DuplicatedFile();
        
        result.file = file;
        
        return result;
    }
    
    public File get_file() {
        if (file != null) {
            return file;
        } else if (photo_id != null) {
            Photo photo_object = (Photo) LibraryPhoto.global.fetch(photo_id);
            file = photo_object.get_master_file();
            return file;
        } else if (video_id != null) {
            Video video_object = (Video) Video.global.fetch(video_id);
            file = video_object.get_master_file();
            return file;
        } else {
            assert_not_reached();
        }
    }
}

//
// The order of the background jobs is important, both for how feedback is presented to the user
// and to protect certain subsystems which don't work well in a multithreaded situation (i.e.
// gPhoto).
//
// 1. WorkSniffer builds a list of all the work to do.  If the BatchImportJob is a file, there's
// not much more to do.  If it represents a directory, the directory is traversed, with more work
// generated for each file.  Very little processing is done here on each file, however, and the
// BatchImportJob.prepare is only called when a directory.
//
// 2. PrepareFilesJob walks the list WorkSniffer generated, preparing each file and examining it
// for any obvious problems.  This in turn generates a list of prepared files (i.e. downloaded from
// camera).
//
// 3. Each file ready for importing is a separate background job.  It is responsible for copying
// the file (if required), examining it, and generating a pixbuf for preview and thumbnails.
//

private abstract class BackgroundImportJob : BackgroundJob {
    public ImportResult abort_flag = ImportResult.SUCCESS;
    public Gee.List<BatchImportResult> failed = new Gee.ArrayList<BatchImportResult>();
    
    protected BackgroundImportJob(BatchImport owner, CompletionCallback callback,
        Cancellable cancellable, CancellationCallback? cancellation) {
        base (owner, callback, cancellable, cancellation);
    }
    
    // Subclasses should call this every iteration, and if the result is not SUCCESS, consider the
    // operation (and therefore all after) aborted
    protected ImportResult abort_check() {
        if (abort_flag == ImportResult.SUCCESS && is_cancelled())
            abort_flag = ImportResult.USER_ABORT;
        
        return abort_flag;
    }
    
    protected void abort(ImportResult result) {
        // only update the abort flag if not already set
        if (abort_flag == ImportResult.SUCCESS)
            abort_flag = result;
    }
    
    protected void report_failure(BatchImportJob job, File? file, string src_identifier, 
        string dest_identifier, ImportResult result) {
        assert(result != ImportResult.SUCCESS);
        
        // if fatal but the flag is not set, set it now
        if (result.is_abort())
            abort(result);
        else
            warning("Import failure %s: %s", src_identifier, result.to_string());
        
        lock (failed) {
            failed.add(new BatchImportResult(job, file, src_identifier, dest_identifier, null,
                result));
        }
    }
    
    protected void report_error(BatchImportJob job, File? file, string src_identifier, 
        string dest_identifier, Error err, ImportResult default_result) {
        ImportResult result = ImportResult.convert_error(err, default_result);
        
        warning("Import error %s: %s (%s)", src_identifier, err.message, result.to_string());
        
        if (result.is_abort())
            abort(result);
        
        lock (failed) {
            failed.add(new BatchImportResult.from_error(job, file, src_identifier, dest_identifier,
                err, default_result));
        }
    }
}

private class FileToPrepare {
    public BatchImportJob job;
    public File? file;
    public bool copy_to_library;
    public FileToPrepare? associated = null;
    
    public FileToPrepare(BatchImportJob job, File? file = null, bool copy_to_library = true) {
        this.job = job;
        this.file = file;
        this.copy_to_library = copy_to_library;
    }

    public static int compare(FileToPrepare file_a, FileToPrepare file_b) {
        string sa = file_a.get_path();
        if (!sa.validate()) {
            sa = Uri.escape_string(sa, Uri.RESERVED_CHARS_ALLOWED_IN_PATH, true);
        }            
        string sb = file_b.get_path();
        if (!sb.validate()) {
            sb = Uri.escape_string(sa, Uri.RESERVED_CHARS_ALLOWED_IN_PATH, true);
        }
        return utf8_cs_compare(sa, sb);
    }
    
    public void set_associated(FileToPrepare? a) {
        associated = a;
    }
    
    public string get_parent_path() {
        return file != null ? file.get_parent().get_path() : job.get_path();
    }
    
    public string get_path() {
        return file != null ? file.get_path() : (File.new_for_path(job.get_path()).get_child(
            job.get_basename())).get_path();
    }
    
    public string get_basename() {
        return file != null ? file.get_basename() : job.get_basename();
    }
    
    public bool is_directory() {
        return file != null ? (file.query_file_type(FileQueryInfoFlags.NONE) == FileType.DIRECTORY) :
            job.is_directory();
    }
}

private class WorkSniffer : BackgroundImportJob {
    public Gee.List<FileToPrepare> files_to_prepare = new Gee.ArrayList<FileToPrepare>();
    public uint64 total_bytes = 0;
    
    private Gee.Iterable<BatchImportJob> jobs;
    private Gee.HashSet<File>? skipset;
    
    public WorkSniffer(BatchImport owner, Gee.Iterable<BatchImportJob> jobs, CompletionCallback callback, 
        Cancellable cancellable, CancellationCallback cancellation, Gee.HashSet<File>? skipset = null) {
        base (owner, callback, cancellable, cancellation);
        
        this.jobs = jobs;
        this.skipset = skipset;
    }
    
    public override void execute() {
        // walk the list of jobs accumulating work for the background jobs; if submitted job
        // is a directory, recurse into the directory picking up files to import (also creating
        // work for the background jobs)
        foreach (BatchImportJob job in jobs) {
            ImportResult result = abort_check();
            if (result != ImportResult.SUCCESS) {
                report_failure(job, null, job.get_source_identifier(), job.get_dest_identifier(),
                    result);
                
                continue;
            }
            
            try {
                sniff_job(job);
            } catch (Error err) {
                report_error(job, null, job.get_source_identifier(), job.get_dest_identifier(), err, 
                    ImportResult.FILE_ERROR);
            }
            
            if (is_cancelled())
                break;
        }
        
        // Time to handle RAW+JPEG pairs!
        // Now we build a new list of all the files (but not folders) we're 
        // importing and sort it by filename.
        Gee.List<FileToPrepare> sorted = new Gee.ArrayList<FileToPrepare>();
        foreach (FileToPrepare ftp in files_to_prepare) {
            if (!ftp.is_directory())
                sorted.add(ftp);
        }
        sorted.sort(FileToPrepare.compare);
        
        // For each file, check if the current file is RAW.  If so, check the previous
        // and next files to see if they're a "plus jpeg."
        for (int i = 0; i < sorted.size; ++i) {
            string name, ext;
            FileToPrepare ftp = sorted.get(i);
            disassemble_filename(ftp.get_basename(), out name, out ext);
            
            if (is_string_empty(ext))
                continue;
            
            if (RawFileFormatProperties.get_instance().is_recognized_extension(ext)) {
                // Got a raw file.  See if it has a pair.  If a pair is found, remove it
                // from the list and link it to the RAW file.
                if (i > 0 && is_paired(ftp, sorted.get(i - 1))) {
                    FileToPrepare associated_file = sorted.get(i - 1);
                    files_to_prepare.remove(associated_file);
                    ftp.set_associated(associated_file);
                } else if (i < sorted.size - 1 && is_paired(ftp, sorted.get(i + 1))) {
                    FileToPrepare associated_file = sorted.get(i + 1);
                    files_to_prepare.remove(associated_file);
                    ftp.set_associated(associated_file);
                }
            }
        }
    }
    
    // Check if a file is paired.  The raw file must be a raw photo.  A file
    // is "paired" if it has the same basename as the raw file, is in the same
    // directory, and is a JPEG.
    private bool is_paired(FileToPrepare raw, FileToPrepare maybe_paired) {
        if (raw.get_parent_path() != maybe_paired.get_parent_path())
            return false;
            
        string name, ext, test_name, test_ext;
        disassemble_filename(maybe_paired.get_basename(), out test_name, out test_ext);
        
        if (!JfifFileFormatProperties.get_instance().is_recognized_extension(test_ext))
            return false;
        
        disassemble_filename(raw.get_basename(), out name, out ext);
        
        return name == test_name;
    }
    
    private void sniff_job(BatchImportJob job) throws Error {
        uint64 size;
        File file_or_dir;
        bool determined_size = job.determine_file_size(out size, out file_or_dir);
        if (determined_size)
            total_bytes += size;
        
        if (job.is_directory()) {
            // safe to call job.prepare without it invoking extra I/O; this is merely a directory
            // to search
            File dir;
            bool copy_to_library;
            if (!job.prepare(out dir, out copy_to_library)) {
                report_failure(job, null, job.get_source_identifier(), job.get_dest_identifier(),
                     ImportResult.FILE_ERROR);
                
                return;
            }
            assert(query_is_directory(dir));
            
            try {
                search_dir(job, dir, copy_to_library, job.recurse());
            } catch (Error err) {
                report_error(job, dir, job.get_source_identifier(), dir.get_path(), err,    
                    ImportResult.FILE_ERROR);
            }
        } else {
            // if did not get the file size, do so now
            if (!determined_size)
                total_bytes += query_total_file_size(file_or_dir, get_cancellable());
            
            // job is a direct file, so no need to search, prepare it directly
            if ((file_or_dir != null) && skipset != null && skipset.contains(file_or_dir))
                return;  /* do a short-circuit return and don't enqueue if this file is to be
                            skipped */
            
            files_to_prepare.add(new FileToPrepare(job));
        }
    }
    
    public void search_dir(BatchImportJob job, File dir, bool copy_to_library, bool recurse) throws Error {
        if (Util.is_dir_nomedia_ignored(dir)) {
            debug("Folder %s contains \".nomedia\" file, ignoring.", dir.get_path());
            return;
        }

        FileEnumerator enumerator = dir.enumerate_children("standard::*",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        
        FileInfo info = null;
        while ((info = enumerator.next_file(get_cancellable())) != null) {
            // next_file() doesn't always respect the cancellable
            if (is_cancelled())
                break;
            
            File child = dir.get_child(info.get_name());
            FileType file_type = info.get_file_type();
            
            if (file_type == FileType.DIRECTORY) {
                if (!recurse)
                    continue;

                if (info.get_name().has_prefix("."))
                    continue;

                try {
                    search_dir(job, child, copy_to_library, recurse);
                } catch (Error err) {
                    report_error(job, child, child.get_path(), child.get_path(), err, 
                        ImportResult.FILE_ERROR);
                }
            } else if (file_type == FileType.REGULAR) {
                if ((skipset != null) && skipset.contains(child))
                    continue; /* don't enqueue if this file is to be skipped */

                if ((Photo.is_file_image(child) && PhotoFileFormat.is_file_supported(child)) ||
                    VideoReader.is_supported_video_file(child)) {
                    total_bytes += info.get_size();
                    files_to_prepare.add(new FileToPrepare(job, child, copy_to_library));
                    
                    continue;
                }
            } else {
                warning("Ignoring import of %s file type %d", child.get_path(), (int) file_type);
            }
        }
    }
}

private class PreparedFile {
    public BatchImportJob job;
    public ImportResult result;
    public File file;
    public File? associated_file = null;
    public string source_id;
    public string dest_id;
    public bool copy_to_library;
    public string? exif_md5;
    public ContentHashes thumbnail;
    // XXH3 always; the MD5 only if a row of the library that has no XXH3 could be this file
    public ContentHashes full;
    public PhotoFileFormat file_format;
    public uint64 filesize;
    public bool is_video;
    // the bytes of the file in BatchImport's hash ahead budget, until its copy starts
    public BudgetHold? budget_hold = null;
    
    public void release_budget() {
        if (budget_hold != null)
            budget_hold.release();
    }
    
    public PreparedFile(BatchImportJob job, File file, File? associated_file, string source_id, string dest_id, 
        bool copy_to_library, string? exif_md5, ContentHashes thumbnail, ContentHashes full, 
        PhotoFileFormat file_format, uint64 filesize, bool is_video = false) {
        this.job = job;
        this.result = ImportResult.SUCCESS;
        this.file = file;
        this.associated_file = associated_file;
        this.source_id = source_id;
        this.dest_id = dest_id;
        this.copy_to_library = copy_to_library;
        this.exif_md5 = exif_md5;
        this.thumbnail = thumbnail;
        this.full = full;
        this.file_format = file_format;
        this.filesize = filesize;
        this.is_video = is_video;
    }
}

private class PreparedFileCluster : InterlockedNotificationObject {
    public Gee.ArrayList<PreparedFile> list;
    
    public PreparedFileCluster(Gee.ArrayList<PreparedFile> list) {
        this.list = list;
    }
}

// A file that the feeder has looked at and that waits to be hashed and have its metadata read.
private class PrepareWork {
    public int64 sequence;
    public BatchImportJob job;
    public File file;
    public File? associated_file;
    public bool copy_to_library;
    public bool is_video;
    public uint64 filesize;
    public BudgetHold hold;

    public PrepareWork(int64 sequence, BatchImportJob job, File file, File? associated_file,
        bool copy_to_library, bool is_video, uint64 filesize, BudgetHold hold) {
        this.sequence = sequence;
        this.job = job;
        this.file = file;
        this.associated_file = associated_file;
        this.copy_to_library = copy_to_library;
        this.is_video = is_video;
        this.filesize = filesize;
        this.hold = hold;
    }
}

// Prepares the files of an import for the import workers: it hashes them and reads their metadata
// (what the duplicate checks of process_prepared_files() need) and hands them over in groups.
//
// Three kinds of threads work on it, so that the files are read at the speed of the disk and not
// of one thread (docs/import-performance-plan.md, section 13.2):
//
// - A dispatcher looks at the files in order: the things that have to be done in order (asking a
//   camera for a file, the test variables) and the checks that are cheap. It waits for room in the
//   hash ahead budget, so that it does not get further ahead of the import workers than the page
//   cache can keep the files for them, and queues the file.
// - A few hash threads take files from the queue, hash them (BlockReader, once, in large blocks)
//   and read their metadata.
// - This thread, the one the job runs on, collects the prepared files in the order of the files
//   (ReorderBuffer), so that the order of the import and the winner among duplicates in a batch
//   do not change, and hands them over in groups.
//
// A file that fails is reported by the thread that finds out, and leaves a gap in the sequence.
private class PrepareFilesJob : BackgroundImportJob {
    private const int DEFAULT_HASH_THREADS = 4;

    // Do not examine until the CompletionCallback has been called.
    public int prepared_files = 0;

    private Gee.List<FileToPrepare> files_to_prepare;
    private unowned NotificationCallback notification;
    private File library_dir;
    private ByteBudget hash_ahead_budget;

    // these are for debugging and testing only
    private int import_file_count = 0;
    private int fail_every = 0;
    private int skip_every = 0;

    public PrepareFilesJob(BatchImport owner, Gee.List<FileToPrepare> files_to_prepare,
        NotificationCallback notification, CompletionCallback callback, Cancellable cancellable,
        CancellationCallback cancellation, ByteBudget hash_ahead_budget) {
        base (owner, callback, cancellable, cancellation);

        this.files_to_prepare = files_to_prepare;
        this.notification = notification;
        this.hash_ahead_budget = hash_ahead_budget;
        library_dir = AppDirs.get_import_dir();
        fail_every = get_test_variable("SHOTWELL_FAIL_EVERY");
        skip_every = get_test_variable("SHOTWELL_SKIP_EVERY");

        set_notification_priority(Priority.LOW);
    }

    private static int get_test_variable(string name) {
        string value = Environment.get_variable(name);

        return (value == null || value.length == 0) ? 0 : int.parse(value);
    }

    // How many files are hashed at the same time. One thread reads a file at about 3.5 GB/s from a
    // cold NVMe disk, four about 6 GB/s, which is what the disk can do. SHOTWELL_HASH_THREADS
    // changes it (1 gives the order of reads of a single thread, for a slow source).
    private static int get_hash_thread_count() {
        int count = get_test_variable("SHOTWELL_HASH_THREADS");

        return (count >= 1 && count <= 64) ? count : DEFAULT_HASH_THREADS;
    }

    public override void execute() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.WORKER_PREPARE_FILES_JOB); bench_scope.start();
#endif
        int hash_thread_count = get_hash_thread_count();
        var work_queue = new BoundedQueue<PrepareWork>(hash_thread_count * 2);
        var results = new ReorderBuffer<PreparedFile>();

        var hash_threads = new Thread<bool>[hash_thread_count];
        for (int i = 0; i < hash_thread_count; i++)
            hash_threads[i] = new Thread<bool>("import-hash", () => { return hash_loop(work_queue, results); });
        var dispatcher = new Thread<bool>("import-dispatch", () => { return dispatch_loop(work_queue, results); });

        Gee.ArrayList<PreparedFile> list = new Gee.ArrayList<PreparedFile>();
        int64 last_hand_over_us = get_monotonic_time();
        bool finished = false;
        for (;;) {
            PreparedFile? prepared_file = null;
            try {
                if (list.size > 0) {
                    // do not hold back what is ready while the next file is slow
                    bool timed_out;
                    prepared_file = results.take_until(
                        last_hand_over_us + BatchImport.REPORT_PREPARED_FILES_EVERY_N_MSEC * 1000,
                        out timed_out);
                    if (timed_out) {
                        hand_over(list);
                        list = new Gee.ArrayList<PreparedFile>();
                        last_hand_over_us = get_monotonic_time();

                        continue;
                    }
                } else {
                    prepared_file = results.take();
                }
            } catch (Error err) {
                warning("Unable to collect the prepared files: %s", err.message);

                break;
            }

            if (prepared_file == null) {
                finished = true;

                break;
            }

            prepared_files++;
            list.add(prepared_file);

            // The import workers are idle until the first cluster arrives, so hand over the
            // first prepared file at once (nothing has been handed over yet while every prepared
            // file is still in the list)
            if (list.size >= BatchImport.REPORT_EVERY_N_PREPARED_FILES
                || (((get_monotonic_time() - last_hand_over_us) / 1000) > BatchImport.REPORT_PREPARED_FILES_EVERY_N_MSEC && list.size > 0)
                || (list.size > 0 && list.size == prepared_files)) {
                hand_over(list);
                list = new Gee.ArrayList<PreparedFile>();
                last_hand_over_us = get_monotonic_time();
            }
        }

        if (!finished) {
            // something went wrong: nobody is to wait for this thread any more
            work_queue.abort(new IOError.FAILED("The feeder has stopped"));
            results.abort(new IOError.FAILED("The feeder has stopped"));
        }

        dispatcher.join();
        foreach (Thread<bool> hash_thread in hash_threads)
            hash_thread.join();

        if (list.size > 0) {
            ImportResult result = abort_check();
            if (result == ImportResult.SUCCESS) {
#if BENCHMARK
                int64 bench_notify_start = BenchCounters.now_us();
#endif
                notify(notification, new PreparedFileCluster(list));
#if BENCHMARK
                BenchCounters.add_since(BenchCounters.Probe.WORKER_FEEDER_NOTIFY_WAIT, bench_notify_start);
#endif
            } else {
                // subtract these, as they are not being submitted
                assert(prepared_files >= list.size);
                prepared_files -= list.size;

                foreach (PreparedFile prepared_file in list) {
                    report_failure(prepared_file.job, prepared_file.file,
                        prepared_file.job.get_source_identifier(), prepared_file.file.get_path(),
                        result);
                }
            }
        }
    }

    private void hand_over(Gee.ArrayList<PreparedFile> list) {
#if TRACE_IMPORT
        debug("Notifying that %d prepared files are ready", list.size);
#endif
        PreparedFileCluster cluster = new PreparedFileCluster(list);
#if BENCHMARK
        int64 bench_notify_start = BenchCounters.now_us();
#endif
        notify(notification, cluster);
#if BENCHMARK
        BenchCounters.add_since(BenchCounters.Probe.WORKER_FEEDER_NOTIFY_WAIT, bench_notify_start);
#endif
    }

    // The dispatcher thread: gives every file a sequence number, in order, and queues what has to be
    // hashed. A file that is not queued leaves a gap.
    private bool dispatch_loop(BoundedQueue<PrepareWork> work_queue, ReorderBuffer<PreparedFile> results) {
        int64 sequence = 0;
        try {
            foreach (FileToPrepare file_to_prepare in files_to_prepare) {
                int64 current = sequence++;

                PrepareWork? work = start_file(file_to_prepare, current);
                if (work != null)
                    work_queue.put(work);
                else
                    results.skip(current);
            }

            work_queue.close();
            results.close(sequence);
        } catch (Error err) {
            // the queue or the results were aborted: the collecting thread has stopped
            return false;
        }

        return true;
    }

    // What a file needs before it is hashed. Returns null if there is nothing to hash: the failure
    // has been reported.
    private PrepareWork? start_file(FileToPrepare file_to_prepare, int64 sequence) {
        ImportResult result = abort_check();
        if (result != ImportResult.SUCCESS) {
            report_failure(file_to_prepare.job, null, file_to_prepare.job.get_dest_identifier(),
                file_to_prepare.job.get_source_identifier(), result);

            return null;
        }

        BatchImportJob job = file_to_prepare.job;
        File? file = file_to_prepare.file;
        File? associated = file_to_prepare.associated != null ? file_to_prepare.associated.file : null;
        bool copy_to_library = file_to_prepare.copy_to_library;

        // if no file seen, then it needs to be offered/generated by the BatchImportJob
        if (file == null) {
            if (!create_file(job, out file, out copy_to_library))
                return null;
        }

        if (associated == null && file_to_prepare.associated != null) {
            create_file(file_to_prepare.associated.job, out associated, out copy_to_library);
        }

        bool is_video;
        uint64 filesize;
        result = check_file(file, out is_video, out filesize);
        if (result != ImportResult.SUCCESS) {
            report_failure(job, file, job.get_source_identifier(), file.get_path(), result);

            return null;
        }

        // Wait until the files that were hashed before have been handed to the import workers, if
        // there are too many bytes in between. The collecting thread never waits for this one.
        BudgetHold hold = new BudgetHold(hash_ahead_budget, (int64) filesize);
        if (!hold.acquire(get_cancellable())) {
            result = abort_check();
            report_failure(job, null, job.get_dest_identifier(), job.get_source_identifier(), result);

            return null;
        }

        return new PrepareWork(sequence, job, file, associated, copy_to_library, is_video, filesize,
            hold);
    }

    // A hash thread: hashes the queued files and reads their metadata, and gives the result to the
    // collecting thread under the sequence number of the file.
    private bool hash_loop(BoundedQueue<PrepareWork> work_queue, ReorderBuffer<PreparedFile> results) {
        try {
            for (;;) {
                PrepareWork? work = work_queue.take();
                if (work == null)
                    break;

                PreparedFile? prepared_file = null;
                ImportResult result = abort_check();
                if (result == ImportResult.SUCCESS) {
                    result = prepare_file(work, out prepared_file);
                    if (result == ImportResult.SUCCESS) {
                        prepared_file.budget_hold = work.hold;
                        results.put(work.sequence, prepared_file);

                        continue;
                    }

                    report_failure(work.job, work.file, work.job.get_source_identifier(),
                        work.file.get_path(), result);
                } else {
                    report_failure(work.job, null, work.job.get_dest_identifier(),
                        work.job.get_source_identifier(), result);
                }

                work.hold.release();
                results.skip(work.sequence);
            }
        } catch (Error err) {
            // the queue or the results were aborted: the collecting thread has stopped
            return false;
        }

        return true;
    }

    // If there's no file, call this function to get it from the batch import job.
    private bool create_file(BatchImportJob job, out File file, out bool copy_to_library) {
        try {
            if (!job.prepare(out file, out copy_to_library, get_cancellable())) {
                report_failure(job, null, job.get_source_identifier(),
                     job.get_dest_identifier(), ImportResult.FILE_ERROR);

                return false;
            }
        } catch (Error err) {
            report_error(job, null, job.get_source_identifier(), job.get_dest_identifier(),
                err, ImportResult.FILE_ERROR);

            return false;
        }
        return true;
    }

    // The part of preparing a file that is done in order, on the dispatcher thread
    private ImportResult check_file(File file, out bool is_video, out uint64 filesize) {
        filesize = 0;
        is_video = VideoReader.is_supported_video_file(file);

        if ((!is_video) && (!Photo.is_file_image(file)))
            return ImportResult.NOT_AN_IMAGE;

        if ((!is_video) && (!PhotoFileFormat.is_file_supported(file)))
            return ImportResult.UNSUPPORTED_FORMAT;

        import_file_count++;

        // test case (can be set with SHOTWELL_FAIL_EVERY environment variable)
        if (fail_every > 0) {
            if (import_file_count % fail_every == 0)
                return ImportResult.FILE_ERROR;
        }

        // test case (can be set with SHOTWELL_SKIP_EVERY environment variable)
        if (skip_every > 0) {
            if (import_file_count % skip_every == 0)
                return ImportResult.NOT_A_FILE;
        }

        try {
            filesize = query_total_file_size(file, get_cancellable());
        } catch (Error err) {
            warning("Unable to query file size of %s: %s", file.get_path(), err.message);

            return ImportResult.convert_error(err, ImportResult.FILE_ERROR);
        }

        return ImportResult.SUCCESS;
    }

    // The XXH3 of a file, and its MD5 if with_md5, from one read of the file.
    private ContentHashes hash_file(File file, bool with_md5) throws Error {
        string? path = file.get_path();
        if (path == null)
            return content_hashes_file(file, with_md5);

#if BENCHMARK
        var bench_scope = new BenchCounters.Scope.md5(file); bench_scope.start();
#endif
        ContentHashesBuilder builder = new ContentHashesBuilder(with_md5);
        BlockReader.read_file(path, (buffer, length) => {
            builder.update(buffer, length);
        }, get_cancellable());

        return builder.get_hashes();
    }

    // The part of preparing a file that takes the time, on a hash thread
    private ImportResult prepare_file(PrepareWork work, out PreparedFile prepared_file) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.WORKER_PREPARE_FILE); bench_scope.start();
#endif
        prepared_file = null;
        File file = work.file;

        string exif_only_md5 = null;
        ContentHashes thumbnail = new ContentHashes(null, null);
        ContentHashes full = new ContentHashes(null, null);

        try {
            // The file is read once. The MD5 is only made along with the XXH3 when a row that
            // has no XXH3 could be this file (the same size), which is never the case in a
            // library that has been converted.
            full = hash_file(file, LegacyHashes.may_match((int64) work.filesize));
#if TRACE_MD5
            debug("import hashes for file %s = %s", file.get_path(), full.to_string());
#endif
        } catch (Error err) {
            if (err.matches(IOError.quark(), IOError.CANCELLED))
                return ImportResult.USER_ABORT;

            warning("Unable to hash file %s: %s", file.get_path(), err.message);

            return ImportResult.FILE_ERROR;
        }

        // we only care about file extensions and metadata if we're importing a photo --
        // we don't care about these things for video
        PhotoFileFormat file_format = PhotoFileFormat.get_by_file_extension(file);
        if (!work.is_video) {
            if (file_format == PhotoFileFormat.UNKNOWN) {
                warning("Skipping %s: unrecognized file extension", file.get_path());

                return ImportResult.UNSUPPORTED_FORMAT;
            }
            // The thumbnail hash is stored with the photo and is only used to look up a row that has
            // no full hash at all. If there is none, the file is not opened for it here: the import
            // worker makes it from the metadata it reads (Photo.prepare_for_import()).
            if (LegacyHashes.has_photos_without_full_hash()) {
                PhotoFileReader reader = file_format.create_reader(file.get_path());
                PhotoMetadata? metadata = null;
                try {
                    metadata = reader.read_metadata();
                } catch (Error err) {
                    warning("Unable to read metadata for %s (%s): continuing to attempt import",
                        file.get_path(), err.message);
                }
                
                if (metadata != null)
                    thumbnail = metadata.thumbnail_hashes(false);
            }
        }

        // never copy file if already in library directory
        bool is_in_library_dir = file.has_prefix(library_dir);

        // notify the BatchImport this is ready to go
        prepared_file = new PreparedFile(work.job, file, work.associated_file,
            work.job.get_source_identifier(), work.job.get_dest_identifier(),
            work.copy_to_library && !is_in_library_dir, exif_only_md5, thumbnail, full, file_format,
            work.filesize, work.is_video);

        return ImportResult.SUCCESS;
    }
}

private class ReadyForImport {
    public File final_file;
    public PreparedFile prepared_file;
    public PhotoImportParams? photo_import_params;
    public VideoImportParams? video_import_params;
    public BatchImportResult batch_result;
    public bool is_video;
    // The thumbnails as JPEG files and the picture to report for the photo, when the import worker made them
    // from the bytes of the file (see PhotoAnalyzer) and not as pixbufs
    public EncodedThumbnail[]? encoded = null;
    public Gdk.Pixbuf? preview = null;
    
    public ReadyForImport(File final_file, PreparedFile prepared_file,
        PhotoImportParams? photo_import_params, VideoImportParams? video_import_params,
        BatchImportResult batch_result) {
        if (prepared_file.is_video)
            assert((video_import_params != null) && (photo_import_params == null));
        else
            assert((video_import_params == null) && (photo_import_params != null));

        this.final_file = final_file;
        this.prepared_file = prepared_file;
        this.batch_result = batch_result;
        this.video_import_params = video_import_params;
        this.photo_import_params = photo_import_params;
        this.is_video = prepared_file.is_video;
    }
    
    public BatchImportResult abort() {
        // if file copied, delete it
        if (final_file != null && final_file != prepared_file.file) {
            debug("Deleting aborted import copy %s", final_file.get_path());
            try {
                final_file.delete(null);
            } catch (Error err) {
                warning("Unable to delete copy of imported file (aborted import) %s: %s",
                    final_file.get_path(), err.message);
            }
        }
        
        // if the RAW file was developed by the import worker, delete the development
        if (photo_import_params != null && photo_import_params.raw_development != null)
            photo_import_params.raw_development.delete_if_unused();
        
        batch_result = new BatchImportResult(prepared_file.job, prepared_file.file,         
            prepared_file.job.get_source_identifier(), prepared_file.job.get_dest_identifier(), 
            null, ImportResult.USER_ABORT);
        
        return batch_result;
    }
    
    public Thumbnails? get_thumbnails() {
        return (photo_import_params != null) ? photo_import_params.thumbnails :
            video_import_params.thumbnails;
    }
}

private class PreparedFileImportJob : BackgroundJob {
    public PreparedFile? not_ready;
    public ReadyForImport? ready = null;
    public BatchImportResult? failed = null;
    
    private ImportID import_id;
    private RawDeveloper default_raw_developer;
    
    public PreparedFileImportJob(BatchImport owner, PreparedFile prepared_file, ImportID import_id,
        RawDeveloper default_raw_developer, CompletionCallback callback, Cancellable cancellable,
        CancellationCallback cancellation) {
        base (owner, callback, cancellable, cancellation);
        
        this.import_id = import_id;
        this.default_raw_developer = default_raw_developer;
        not_ready = prepared_file;
        
        set_completion_priority(Priority.LOW);
    }
    
    public override void execute() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.WORKER_PREPARED_FILE_IMPORT); bench_scope.start();
#endif
        PreparedFile prepared_file = not_ready;
        not_ready = null;
        
        ready = import_file(prepared_file, import_id, default_raw_developer, out failed);
    }
    
    // Copies a prepared file into the library, if it is to be, and makes it ready for import. Null if that
    // fails, and then `failed` is the failure.
    //
    // NOTE: This method is thread-safe.
    public static ReadyForImport? import_file(PreparedFile prepared_file, ImportID import_id,
        RawDeveloper default_raw_developer, out BatchImportResult? failed, Bytes? contents = null) {
        failed = null;
        File final_file = prepared_file.file;
        File? final_associated_file = prepared_file.associated_file;
        
        if (prepared_file.copy_to_library) {
            try {
                // Copy file: from the bytes that were read, if the file is one that the metadata can be read
                // from them of (the folder in the library is chosen by the time of its metadata)
                if (contents != null && prepared_file.file_format == PhotoFileFormat.RAW) {
                    PhotoMetadata? metadata = new PhotoMetadata();
                    try {
                        metadata.read_from_buffer(contents.get_data());
                    } catch (Error err) {
                        metadata = null;
                    }
                    final_file = LibraryFiles.write_bytes(prepared_file.file, metadata, contents, true);
                } else {
                    final_file = LibraryFiles.duplicate(prepared_file.file, null, true);
                }
                if (final_file == null) {
                    failed = new BatchImportResult(prepared_file.job, prepared_file.file,
                        prepared_file.file.get_path(), prepared_file.file.get_path(), null,
                        ImportResult.FILE_ERROR);
                    
                    return null;
                }
                
                // Copy associated file.
                if (final_associated_file != null) {
                    final_associated_file = LibraryFiles.duplicate(prepared_file.associated_file, null, true);
                }
            } catch (Error err) {
                string filename = final_file != null ? final_file.get_path() : prepared_file.source_id;
                failed = new BatchImportResult.from_error(prepared_file.job, prepared_file.file,
                    filename, filename, err, ImportResult.FILE_ERROR);
                
                return null;
            }
        }

        // See if the prepared job has a file associated already, then use that
        // Usually works for import from Cameras
        if (final_associated_file == null) {
            final_associated_file = prepared_file.job.get_associated_file();
        }
        
        return prepare_ready(prepared_file, final_file, final_associated_file, import_id,
            default_raw_developer, out failed, contents);
    }
    
    // What the import does to a file that is where it is to be imported: the row of the photo or video, its
    // thumbnails as pixbufs, and the development of a RAW file, all read from the file on disk. If that fails
    // the copy that was made for it is deleted and the failure is returned.
    //
    // NOTE: This method is thread-safe.
    public static ReadyForImport? prepare_ready(PreparedFile prepared_file, File final_file,
        File? final_associated_file, ImportID import_id, RawDeveloper default_raw_developer,
        out BatchImportResult? failed, Bytes? contents = null) {
        failed = null;
        debug("Importing %s", final_file.get_path());
        
        ImportResult result = ImportResult.SUCCESS;
        VideoImportParams? video_import_params = null;
        PhotoImportParams? photo_import_params = null;
        if (prepared_file.is_video) {
            video_import_params = new VideoImportParams(final_file, import_id,
                prepared_file.full.xxh3, new Thumbnails(),
                prepared_file.job.get_exposure_time_override());
            
            result = VideoReader.prepare_for_import(video_import_params);
        } else {
            // The thumbnails of a RAW+JPEG pair are made below, from the image of its developer
            photo_import_params = new PhotoImportParams(final_file, final_associated_file, import_id,
                PhotoFileSniffer.Options.GET_ALL, prepared_file.exif_md5,
                prepared_file.thumbnail.xxh3, prepared_file.full.xxh3,
                (final_associated_file == null) ? new Thumbnails() : null);
            photo_import_params.contents = contents;
            
            result = Photo.prepare_for_import(photo_import_params);
            
            // Develop RAW files here, not on the main thread in on_import_files_completed()
            if (result == ImportResult.SUCCESS
                && photo_import_params.row.master.file_format == PhotoFileFormat.RAW) {
                photo_import_params.raw_development = Photo.prepare_raw_development_for_import(
                    final_file, final_associated_file != null, default_raw_developer,
                    photo_import_params.metadata, contents);
                
                // not needed any more
                photo_import_params.metadata = null;
            }
            
            if (result == ImportResult.SUCCESS && photo_import_params.thumbnails == null) {
                result = Photo.prepare_pair_thumbnails_for_import(photo_import_params);
                
                // the photo is not imported, so its development is not either
                if (result != ImportResult.SUCCESS && photo_import_params.raw_development != null)
                    photo_import_params.raw_development.delete_if_unused();
            }
        }
        
        if (result != ImportResult.SUCCESS && final_file != prepared_file.file) {
            debug("Deleting failed imported copy %s", final_file.get_path());
            try {
                final_file.delete(null);
            } catch (Error err) {
                // don't let this file error cause a failure
                warning("Unable to delete copy of imported file %s: %s", final_file.get_path(),
                    err.message);
            }
        }
        
        BatchImportResult batch_result = new BatchImportResult(prepared_file.job, final_file,
           final_file.get_path(), final_file.get_path(), null, result);
        if (batch_result.result != ImportResult.SUCCESS) {
            failed = batch_result;
            
            return null;
        }
        
        return new ReadyForImport(final_file, prepared_file, photo_import_params,
            video_import_params, batch_result);
    }
}

private class CompletedImportObject {
    public Thumbnails? thumbnails;
    public BatchImportResult batch_result;
    public MediaSource source;
    public BatchImportJob original_job;
    public Gdk.Pixbuf user_preview;
    
    // The thumbnails are not made from the image the photo shows; regenerate them once written
    public bool regenerate_thumbnails = false;
    
    // The thumbnails as JPEG files, to be written as they are; then `thumbnails` is null
    public EncodedThumbnail[]? encoded = null;
    
    public CompletedImportObject(MediaSource source, Thumbnails? thumbnails,
        BatchImportJob original_job, BatchImportResult import_result, Gdk.Pixbuf? preview = null) {
        this.thumbnails = thumbnails;
        this.batch_result = import_result;
        this.source = source;
        this.original_job = original_job;
        user_preview = (preview != null) ? preview : thumbnails.get(ThumbnailCache.Size.LARGEST);
    }
}

private class ThumbnailWriterJob : BackgroundImportJob {
    public CompletedImportObject completed_import_source;
    
    public ThumbnailWriterJob(BatchImport owner, CompletedImportObject completed_import_source,
        CompletionCallback callback, Cancellable cancellable, CancellationCallback cancel_callback) {
        base (owner, callback, cancellable, cancel_callback);
        
        assert(completed_import_source.thumbnails != null || completed_import_source.encoded != null);
        this.completed_import_source = completed_import_source;
        
        set_completion_priority(Priority.LOW);
    }
    
    public override void execute() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.WORKER_THUMBNAIL_WRITER); bench_scope.start();
#endif
        try {
            if (completed_import_source.encoded != null)
                ThumbnailCache.import_encoded(completed_import_source.source,
                    completed_import_source.encoded, true);
            else
                ThumbnailCache.import_thumbnails(completed_import_source.source,
                    completed_import_source.thumbnails, true);
            completed_import_source.batch_result.result = ImportResult.SUCCESS;
        } catch (Error err) {
            completed_import_source.batch_result.result = ImportResult.convert_error(err,
                ImportResult.FILE_ERROR);
        }
        
        // destroy the thumbnails (but not the user preview) to free up memory
        completed_import_source.thumbnails = null;
        completed_import_source.encoded = null;
    }
}

// A file of a v2 import, with what the source of the import knows about it
private class V2Request : Object {
    public BatchImportJob job;
    public File file;
    public File? associated;
    public bool copy_to_library;
    public bool is_video;
    
    public V2Request(BatchImportJob job, File file, File? associated, bool copy_to_library, bool is_video) {
        this.job = job;
        this.file = file;
        this.associated = associated;
        this.copy_to_library = copy_to_library;
        this.is_video = is_video;
    }
    
    // never copy a file that is in the library directory already
    public bool is_copied() {
        return copy_to_library && !file.has_prefix(AppDirs.get_import_dir());
    }
    
    public PreparedFile make_prepared_file(FileFacts facts) {
        return new PreparedFile(job, file, associated, job.get_source_identifier(), job.get_dest_identifier(),
            is_copied(), null, new ContentHashes(null, null), facts.hashes,
            PhotoFileFormat.get_by_file_extension(file), (uint64) facts.size, is_video);
    }
}

// What the workers of a v2 import made of a file
private class V2Analysis {
    // not SUCCESS: the file is not imported, for this reason
    public ImportResult result = ImportResult.SUCCESS;
    // the contents are a duplicate as far as the workers know: nothing was made
    public bool skipped = false;
    // made from the bytes of the file (a JPEG), and written to final_file
    public PhotoAnalysis? photo = null;
    public File? final_file = null;
    // made from the file on disk, the way the stages above do it (every other kind of file for now)
    public ReadyForImport? ready = null;
    public BatchImportResult? failed = null;
}

// The part of a v2 import that is done by the pipeline's workers (ImportStages): the analysis of a file from
// its bytes and its copy into the library.
private class V2Stages : ImportStages<V2Analysis> {
    private ImportID import_id;
    private RawDeveloper default_raw_developer;
    private ImportIndex index;
    // these are for debugging and testing only
    private int fail_every = 0;
    private int skip_every = 0;
    
    public V2Stages(ImportID import_id, RawDeveloper default_raw_developer, ImportIndex index) {
        this.import_id = import_id;
        this.default_raw_developer = default_raw_developer;
        this.index = index;
        fail_every = get_test_variable("SHOTWELL_FAIL_EVERY");
        skip_every = get_test_variable("SHOTWELL_SKIP_EVERY");
    }
    
    private static int get_test_variable(string name) {
        string value = Environment.get_variable(name);
        
        return (value == null || value.length == 0) ? 0 : int.parse(value);
    }
    
    public override V2Analysis analyze(FileFacts facts) throws Error {
        V2Request request = (V2Request) facts.source_data;
        V2Analysis analysis = new V2Analysis();
        File file = request.file;
        
        PhotoFileFormat format = PhotoFileFormat.get_by_file_extension(file);
        if (!request.is_video) {
            if (!Photo.is_file_image(file)) {
                analysis.result = ImportResult.NOT_AN_IMAGE;
                
                return analysis;
            }
            if (!PhotoFileFormat.is_file_supported(file) || format == PhotoFileFormat.UNKNOWN) {
                warning("Skipping %s: unrecognized file extension", file.get_path());
                analysis.result = ImportResult.UNSUPPORTED_FORMAT;
                
                return analysis;
            }
        }
        
        // the test variables count the files, in the order of the files
        int64 count = facts.sequence + 1;
        if (fail_every > 0 && count % fail_every == 0) {
            analysis.result = ImportResult.FILE_ERROR;
            
            return analysis;
        }
        if (skip_every > 0 && count % skip_every == 0) {
            analysis.result = ImportResult.NOT_A_FILE;
            
            return analysis;
        }
        
        if (index.is_duplicate(facts.hashes.xxh3, facts.sequence)) {
            analysis.skipped = true;
            
            return analysis;
        }
        
        if (!request.is_video && request.associated == null && format == PhotoFileFormat.JFIF) {
            PhotoAnalysis photo = PhotoAnalyzer.analyze(facts, import_id);
            if (photo.result != ImportResult.SUCCESS) {
                analysis.result = photo.result;
                
                return analysis;
            }
            
            if (photo.reads_bytes)
                analysis.photo = photo;
        }
        
        return analysis;
    }
    
    public override void write(FileFacts facts, V2Analysis analysis) throws Error {
        if (analysis.skipped || analysis.result != ImportResult.SUCCESS)
            return;
        
        V2Request request = (V2Request) facts.source_data;
        if (analysis.photo != null) {
            // the copy is made from the bytes that were read, not by reading the file again
            File final_file = request.file;
            if (request.is_copied())
                final_file = LibraryFiles.write_bytes(request.file, analysis.photo.metadata, facts.contents, true);
            
            analysis.final_file = final_file;
            analysis.photo.row.master.filepath = final_file.get_path();
            // the row has the modification time of the file in the library, whatever the copy gave it
            analysis.photo.row.master.timestamp = query_file_modified(final_file);
            
            return;
        }
        
        analysis.ready = PreparedFileImportJob.import_file(request.make_prepared_file(facts), import_id,
            default_raw_developer, out analysis.failed, facts.contents);
        if (analysis.ready != null)
            analysis.final_file = analysis.ready.final_file;
    }
}
