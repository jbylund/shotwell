/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The files of an import: what its jobs give, in order, a folder walked with the rules of FolderWalk, and the
// RAW+JPEG pairs found (RawJpegPairing). A file that a job makes when its turn comes (a camera) is a request without
// a file yet; ImportRequest.prepare() makes it. What goes wrong while listing is in `failures`, with the result the
// import reports for it.
public class ImportList {
    public Gee.List<ImportRequest> requests = new Gee.ArrayList<ImportRequest>();
    public uint64 total_bytes = 0;
    public Gee.List<BatchImportResult> failures = new Gee.ArrayList<BatchImportResult>();
    
    private Cancellable? cancellable;
    private Gee.Set<File>? skip;
    private ImportResult abort_result = ImportResult.SUCCESS;
    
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
                FolderWalk.walk(dir, job.recurse(),
                    (file) => {
                        return (Photo.is_file_image(file) && PhotoFileFormat.is_file_supported(file))
                            || VideoReader.is_supported_video_file(file);
                    },
                    (file, file_size) => {
                        total_bytes += file_size;
                        requests.add(new ImportRequest(job, file, null, null, copy_to_library));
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
            
            // a file that is there is given as it is; any other job makes its file when its turn comes
            File? file = null;
            bool copy_to_library = true;
            if (job is FileImportJob)
                job.prepare(out file, out copy_to_library);
            requests.add(new ImportRequest(job, file, null, null, copy_to_library));
        }
    }
    
    // A RAW file and the JPEG of its camera are one request: the JPEG is the association of the RAW file
    private void pair_files() {
        Gee.List<string> paths = new Gee.ArrayList<string>();
        foreach (ImportRequest request in requests)
            paths.add(request.get_path());
        
        Gee.Map<int, int> pairs = RawJpegPairing.find_pairs(paths,
            (extension) => { return RawFileFormatProperties.get_instance().is_recognized_extension(extension); },
            (extension) => { return JfifFileFormatProperties.get_instance().is_recognized_extension(extension); },
            compare_paths);
        
        Gee.List<ImportRequest> paired = new Gee.ArrayList<ImportRequest>();
        foreach (Gee.Map.Entry<int, int> pair in pairs.entries) {
            ImportRequest jpeg = requests.get(pair.value);
            ImportRequest raw = requests.get(pair.key);
            raw.associated = jpeg.file;
            raw.associated_job = jpeg.job;
            paired.add(jpeg);
        }
        requests.remove_all(paired);
    }
    
    // The order the files of an import are paired in: their paths as the locale sorts them (a path that is not
    // UTF-8 as it is escaped)
    private static int compare_paths(string a, string b) {
        return utf8_cs_compare(get_sort_key(a), get_sort_key(b));
    }
    
    private static string get_sort_key(string path) {
        return path.validate() ? path : Uri.escape_string(path, Uri.RESERVED_CHARS_ALLOWED_IN_PATH, true);
    }
}

// Lists the files of an import on a worker thread, and gives the list to the main loop
public class ImportListJob : BackgroundJob {
    public ImportList? source = null;
    
    private Gee.Iterable<BatchImportJob> jobs;
    private Gee.Set<File>? skip;
    
    public ImportListJob(Object owner, Gee.Iterable<BatchImportJob> jobs, Gee.Set<File>? skip,
        CompletionCallback callback, Cancellable cancellable, CancellationCallback cancellation) {
        base (owner, callback, cancellable, cancellation);
        
        this.jobs = jobs;
        this.skip = skip;
    }
    
    public override void execute() {
        source = new ImportList(jobs, skip, get_cancellable());
    }
}
