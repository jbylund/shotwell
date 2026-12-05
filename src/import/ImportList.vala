/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The files of an import: what its jobs give, in order, a folder walked with the rules of FolderWalk, and the
// RAW+JPEG pairs found (RawJpegPairing), for every source. A file that a job downloads when its turn comes (a camera)
// is a request for the path the job has it under; ImportRequest.prepare() downloads it. What goes wrong while listing
// is in `failures`, with the result the import reports for it.
public class ImportList {
    public Gee.List<ImportRequest> requests = new Gee.ArrayList<ImportRequest>();
    public uint64 total_bytes = 0;
    public Gee.List<BatchImportResult> failures = new Gee.ArrayList<BatchImportResult>();
    
    private Cancellable? cancellable;
    private Gee.Set<File>? skip;
    private ImportResult abort_result = ImportResult.SUCCESS;
    
    // the listings of all the imports, one at a time (made by the first start())
    private static Workers? workers = null;
    
    // Lists the files of `jobs` on a worker thread (ImportListJob), leaving out the ones in `skip`, and gives the
    // list to `listed` on the main loop, once: also when `cancellable` is cancelled first, with what was listed
    // until then. While it lists, `working` is called every 125 ms on the main loop. `owner` is held until then.
    // Call it on the main loop.
    public static void start(Object owner, Gee.Iterable<BatchImportJob> jobs, Gee.Set<File>? skip,
        Cancellable cancellable, owned ImportListedFunc listed, owned SourceFunc working) {
        if (workers == null)
            workers = new Workers(1, false);
        workers.enqueue(new ImportListJob(owner, jobs, skip, cancellable, (owned) listed, (owned) working));
    }
    
    // Lists the files of `jobs`, leaving out the ones in `skip`. Call from a thread that can wait for the folders.
    public ImportList(Gee.Iterable<BatchImportJob> jobs, Gee.Set<File>? skip, Cancellable? cancellable) {
        this.skip = skip;
        this.cancellable = cancellable;
        
        foreach (BatchImportJob job in jobs) {
            if (abort_result == ImportResult.SUCCESS && cancellable != null && cancellable.is_cancelled())
                abort_result = ImportResult.USER_ABORT;
            
            if (abort_result != ImportResult.SUCCESS) {
                fail(new BatchImportResult(job, null, job.get_source_identifier(), job.get_dest_identifier(), null,
                    abort_result));
                
                continue;
            }
            
            try {
                list(job);
            } catch (Error err) {
                fail_with(job, null, job.get_source_identifier(), job.get_dest_identifier(), err);
            }
            
            if (cancellable != null && cancellable.is_cancelled())
                break;
        }
        
        pair_files();
    }
    
    private void fail(BatchImportResult result) {
        if (result.result.is_abort() && abort_result == ImportResult.SUCCESS)
            abort_result = result.result;
        else
            warning("Import failure %s: %s", result.src_identifier, result.result.to_string());
        
        failures.add(result);
    }
    
    private void fail_with(BatchImportJob job, File? file, string src_identifier, string dest_identifier, Error err) {
        ImportResult result = ImportResult.convert_error(err, ImportResult.FILE_ERROR);
        warning("Import error %s: %s (%s)", src_identifier, err.message, result.to_string());
        if (result.is_abort() && abort_result == ImportResult.SUCCESS)
            abort_result = result;
        
        failures.add(new BatchImportResult.from_error(job, file, src_identifier, dest_identifier, err,
            ImportResult.FILE_ERROR));
    }
    
    private void list(BatchImportJob job) throws Error {
        uint64 size;
        File file_or_dir;
        bool determined_size = job.determine_file_size(out size, out file_or_dir);
        if (determined_size)
            total_bytes += size;
        
        if (job.is_directory()) {
            // safe to call job.prepare without it invoking extra I/O; this is merely a directory to search
            File dir;
            bool copy_to_library;
            if (!job.prepare(out dir, out copy_to_library)) {
                fail(new BatchImportResult(job, null, job.get_source_identifier(), job.get_dest_identifier(), null,
                    ImportResult.FILE_ERROR));
                
                return;
            }
            
            try {
                // a file of the folder is listed by its kind, which its request has
                FolderWalk.walk(dir, job.recurse(),
                    (file) => { return true; },
                    (file, file_size) => {
                        ImportRequest request = new ImportRequest(job, file, copy_to_library);
                        if (!request.kind.is_imported())
                            return;
                        
                        total_bytes += file_size;
                        requests.add(request);
                    },
                    (folder, err) => {
                        fail_with(job, folder, folder.get_path(), folder.get_path(), err);
                    },
                    skip, cancellable);
            } catch (Error err) {
                fail_with(job, dir, job.get_source_identifier(), dir.get_path(), err);
            }
        } else {
            // if did not get the file size, do so now
            if (!determined_size)
                total_bytes += query_total_file_size(file_or_dir, cancellable);
            
            // a file that is to be skipped is not given
            if (file_or_dir != null && skip != null && skip.contains(file_or_dir))
                return;
            
            // a file that is there is given as it is; a download, under the path the job has it under
            File? file = null;
            bool copy_to_library = false;
            if (job.downloads())
                file = File.new_for_path(job.get_path()).get_child(job.get_basename());
            else if (!job.prepare(out file, out copy_to_library)) {
                fail(new BatchImportResult(job, null, job.get_source_identifier(), job.get_dest_identifier(), null,
                    ImportResult.FILE_ERROR));
                
                return;
            }
            requests.add(new ImportRequest(job, file, copy_to_library));
        }
    }
    
    // The pairs of RAW files and JPEGs among `paths` (RawJpegPairing), with the extensions of the formats that
    // Shotwell knows: what the import pairs, and what the camera's page shows as pairs. The names that are
    // ambiguous are logged.
    public static Gee.Map<int, int> find_pairs(Gee.List<string> paths) {
        Gee.ArrayList<string> ambiguous = new Gee.ArrayList<string>();
        Gee.Map<int, int> pairs = RawJpegPairing.find_pairs(paths,
            (extension) => { return RawFileFormatProperties.get_instance().is_recognized_extension(extension); },
            (extension) => { return JfifFileFormatProperties.get_instance().is_recognized_extension(extension); },
            ambiguous);
        foreach (string name in ambiguous)
            message("Not pairing the RAW and JPEG files named %s: more than one of either, and not clear which "
                + "belong together", name);
        
        return pairs;
    }
    
    // A RAW file and the JPEG of its camera are one request: the JPEG is the association of the RAW file
    private void pair_files() {
        Gee.List<string> paths = new Gee.ArrayList<string>();
        foreach (ImportRequest request in requests)
            paths.add(request.get_path());
        
        Gee.Map<int, int> pairs = find_pairs(paths);
        
        if (pairs.size == 0)
            return;
        
        bool[] is_paired_jpeg = new bool[requests.size];
        foreach (Gee.Map.Entry<int, int> pair in pairs.entries) {
            ImportRequest jpeg = requests.get(pair.value);
            ImportRequest raw = requests.get(pair.key);
            requests.set(pair.key, new ImportRequest.paired(raw, jpeg));
            is_paired_jpeg[pair.value] = true;
        }
        
        // the others keep their order
        Gee.List<ImportRequest> kept = new Gee.ArrayList<ImportRequest>();
        for (int i = 0; i < requests.size; i++) {
            if (!is_paired_jpeg[i])
                kept.add(requests.get(i));
        }
        requests = kept;
    }

}

// What ImportList.start() gives on the main loop: the list, once, also when the listing was cancelled
public delegate void ImportListedFunc(ImportList list, bool cancelled);

// Lists the files of an import on a worker thread, and gives the list to the main loop (ImportList.start())
public class ImportListJob : BackgroundJob {
    // the time between two calls of `working` while it lists
    private const int WORKING_MSEC = 125;
    
    private ImportList? list = null;
    private Gee.Iterable<BatchImportJob> jobs;
    private Gee.Set<File>? skip;
    private ImportListedFunc listed;
    private uint working_id = 0;
    
    // on the main loop, which calls `working` from now on
    public ImportListJob(Object owner, Gee.Iterable<BatchImportJob> jobs, Gee.Set<File>? skip,
        Cancellable cancellable, owned ImportListedFunc listed, owned SourceFunc working) {
        base (owner, on_listed, cancellable, on_listed);
        
        this.jobs = jobs;
        this.skip = skip;
        this.listed = (owned) listed;
        working_id = Timeout.add(WORKING_MSEC, (owned) working);
    }
    
    public override void execute() {
        list = new ImportList(jobs, skip, get_cancellable());
    }
    
    // on the main loop, when the job is done or cancelled. A job cancelled before it ran has no list: its list is
    // made here, which fails every job of the import as cancelled and reads nothing.
    private static void on_listed(BackgroundJob background_job) {
        ImportListJob job = (ImportListJob) background_job;
        Source.remove(job.working_id);
        if (job.list == null)
            job.list = new ImportList(job.jobs, job.skip, job.get_cancellable());
        job.listed(job.list, job.is_cancelled());
    }
}
