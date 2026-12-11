/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The files of an import: what its jobs give, in order, a folder walked with the rules of FolderWalk, and the
// RAW+JPEG pairs (RawJpegPairing). A file that a job downloads (a camera) is a request for the path the job has it
// under, paired as its job is (BatchImportJob.get_paired_job()). What goes wrong while listing is in `failures`.
public class ImportList {
    public Gee.List<ImportRequest> requests = new Gee.ArrayList<ImportRequest>();
    public uint64 total_bytes = 0;
    public Gee.List<BatchImportResult> failures = new Gee.ArrayList<BatchImportResult>();
    
    private Cancellable? cancellable;
    private ImportResult abort_result = ImportResult.SUCCESS;
    
    // one listing at a time
    private static Workers? workers = null;
    
    // Lists the files of `jobs` on a worker thread, and gives the list to `listed` on the main loop, once: also
    // when `cancellable` is cancelled first, with what was listed until then. While it lists, `working` is
    // called on the main loop. `owner` is held until then. Call it on the main loop.
    public static void start(Object owner, Gee.Iterable<BatchImportJob> jobs, Cancellable cancellable,
        owned ImportListedFunc listed, owned SourceFunc working) {
        if (workers == null)
            workers = new Workers(1, false);
        workers.enqueue(new ImportListJob(owner, jobs, cancellable, (owned) listed, (owned) working));
    }
    
    // Lists the files of `jobs`. Call from a thread that can wait for the folders.
    public ImportList(Gee.Iterable<BatchImportJob> jobs, Cancellable? cancellable) {
        this.cancellable = cancellable;
        
        foreach (BatchImportJob job in jobs) {
            if (abort_result == ImportResult.SUCCESS && cancellable != null && cancellable.is_cancelled())
                abort_result = ImportResult.USER_ABORT;
            
            BatchImportJob? paired = job.get_paired_job();
            if (abort_result != ImportResult.SUCCESS) {
                fail(new BatchImportResult.of_job(job, abort_result));
                if (paired != null)
                    fail(new BatchImportResult.of_job(paired, abort_result));
                
                continue;
            }
            
            try {
                int listed = requests.size;
                list(job);
                if (paired != null)
                    list_paired(paired, listed);
            } catch (Error err) {
                fail_with(job, null, job.get_source_identifier(), job.get_dest_identifier(), err);
            }
            
            if (cancellable != null && cancellable.is_cancelled())
                break;
        }
        
        pair_files();
#if BENCHMARK
        refuse_test_requests();
#endif
    }
    
    // The first abort is the result of every job after it.
    private void fail(BatchImportResult result, Error? err = null) {
        bool first_abort = result.result.is_abort() && abort_result == ImportResult.SUCCESS;
        if (err != null)
            warning("Import error %s: %s (%s)", result.src_identifier, err.message, result.result.to_string());
        else if (!first_abort)
            warning("Import failure %s: %s", result.src_identifier, result.result.to_string());
        if (first_abort)
            abort_result = result.result;
        
        failures.add(result);
    }
    
    private void fail_with(BatchImportJob job, File? file, string src_identifier, string dest_identifier, Error err) {
        fail(new BatchImportResult.from_error(job, file, src_identifier, dest_identifier, err, ImportResult.FILE_ERROR),
            err);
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
                fail(new BatchImportResult.of_job(job, ImportResult.FILE_ERROR));
                
                return;
            }
            
            try {
                // a file of the folder is listed by its kind, which its request has
                FolderWalk.walk(dir, job.recurse(),
                    (file, file_size) => {
                        ImportRequest request = new ImportRequest(job, file, copy_to_library, file_size);
                        if (!request.kind.is_imported())
                            return;
                        
                        total_bytes += file_size;
                        requests.add(request);
                    },
                    (folder, err) => {
                        fail_with(job, folder, folder.get_path(), folder.get_path(), err);
                    },
                    cancellable);
            } catch (Error err) {
                fail_with(job, dir, job.get_source_identifier(), dir.get_path(), err);
            }
        } else {
            // if did not get the file size, do so now
            if (!determined_size) {
                size = query_total_file_size(file_or_dir, cancellable);
                total_bytes += size;
            }
            
            // a file that is there is given as it is; a download, under the path the job has it under
            File? file = null;
            bool copy_to_library = false;
            if (job.downloads())
                file = File.new_for_path(job.get_path()).get_child(job.get_basename());
            else if (!job.prepare(out file, out copy_to_library)) {
                fail(new BatchImportResult.of_job(job, ImportResult.FILE_ERROR));
                
                return;
            }
            
            // a file that is not a photo or a video by its name is refused, and not read
            ImportRequest request = new ImportRequest(job, file, copy_to_library, size);
            if (!request.kind.is_imported()) {
                if (request.kind == ImportFileKind.UNSUPPORTED)
                    warning("Skipping %s: unrecognized file extension", file.get_path());
                refuse(request, request.kind.refusal());
                
                return;
            }
            requests.add(request);
        }
    }
    
    // Lists the job paired with the job whose request, if it has one, is at `index`, and makes the two one request
    private void list_paired(BatchImportJob paired, int index) throws Error {
        list(paired);
        if (requests.size == index + 2) {
            ImportRequest jpeg = requests.remove_at(index + 1);
            requests.set(index, new ImportRequest.paired(requests.get(index), jpeg));
        }
    }
    
    // A request that is not imported: a failure of the listing, and its bytes are not in the total of the progress
    private void refuse(ImportRequest request, ImportResult result) {
        total_bytes -= request.listed_size;
        fail(new BatchImportResult(request.job, request.file, request.job.get_source_identifier(),
            request.file.get_path(), null, result));
    }
    
#if BENCHMARK
    // For the equivalence matrix: every n-th request fails (SHOTWELL_FAIL_EVERY) or is skipped as not a file
    // (SHOTWELL_SKIP_EVERY)
    private void refuse_test_requests() {
        int fail_every = (int) LibraryImportStages.tuned("SHOTWELL_FAIL_EVERY");
        int skip_every = (int) LibraryImportStages.tuned("SHOTWELL_SKIP_EVERY");
        if (fail_every <= 0 && skip_every <= 0)
            return;
        
        Gee.List<ImportRequest> kept = new Gee.ArrayList<ImportRequest>();
        for (int i = 0; i < requests.size; i++) {
            int count = i + 1;
            if (fail_every > 0 && count % fail_every == 0)
                refuse(requests.get(i), ImportResult.FILE_ERROR);
            else if (skip_every > 0 && count % skip_every == 0)
                refuse(requests.get(i), ImportResult.NOT_A_FILE);
            else
                kept.add(requests.get(i));
        }
        requests = kept;
    }
#endif
    
    // RawJpegPairing with the extensions of the formats that Shotwell knows. Ambiguous names are logged.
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
    
    public delegate string? PathOf<G>(G item);
    public delegate G PairFunc<G>(G raw, G jpeg);
    
    // A new list of `items` paired by their paths (find_pairs()): for each RAW+JPEG pair, `pair` gives the item that
    // takes the place of the RAW file's, and the JPEG's item is left out. The others stay in their order. An item with
    // no path (`path_of` gives null) is not paired.
    public static Gee.List<G> pair_items<G>(Gee.List<G> items, PathOf<G> path_of, PairFunc<G> pair) {
        Gee.List<string> paths = new Gee.ArrayList<string>();
        Gee.List<int> found = new Gee.ArrayList<int>();
        for (int i = 0; i < items.size; i++) {
            string? path = path_of(items.get(i));
            if (path != null) {
                paths.add(path);
                found.add(i);
            }
        }
        // the JPEG of each RAW file, and -2 for a paired JPEG
        int[] jpeg_of = new int[items.size];
        for (int i = 0; i < items.size; i++)
            jpeg_of[i] = -1;
        if (paths.size >= 2) {
            foreach (Gee.Map.Entry<int, int> entry in find_pairs(paths).entries) {
                jpeg_of[found.get(entry.key)] = found.get(entry.value);
                jpeg_of[found.get(entry.value)] = -2;
            }
        }
        
        Gee.List<G> kept = new Gee.ArrayList<G>();
        for (int i = 0; i < items.size; i++) {
            if (jpeg_of[i] >= 0)
                kept.add(pair(items.get(i), items.get(jpeg_of[i])));
            else if (jpeg_of[i] == -1)
                kept.add(items.get(i));
        }
        
        return kept;
    }
    
    // Pairs the files that the listing found itself; a download is paired as its job is
    private void pair_files() {
        requests = pair_items<ImportRequest>(requests,
            (request) => { return request.downloads ? null : request.get_path(); },
            (raw, jpeg) => { return new ImportRequest.paired(raw, jpeg); });
    }

}

public delegate void ImportListedFunc(ImportList list, bool cancelled);

public class ImportListJob : BackgroundJob {
    private const int WORKING_MSEC = 125;
    
    private ImportList? list = null;
    private Gee.Iterable<BatchImportJob> jobs;
    private ImportListedFunc listed;
    private uint working_id = 0;
    
    // on the main loop, which calls `working` from now on
    public ImportListJob(Object owner, Gee.Iterable<BatchImportJob> jobs, Cancellable cancellable,
        owned ImportListedFunc listed, owned SourceFunc working) {
        base (owner, on_listed, cancellable, on_listed);
        
        this.jobs = jobs;
        this.listed = (owned) listed;
        working_id = Timeout.add(WORKING_MSEC, (owned) working);
    }
    
    public override void execute() {
        list = new ImportList(jobs, get_cancellable());
    }
    
    // A job cancelled before it ran has no list: it is made here, which fails every job as cancelled.
    private static void on_listed(BackgroundJob background_job) {
        ImportListJob job = (ImportListJob) background_job;
        Source.remove(job.working_id);
        if (job.list == null)
            job.list = new ImportList(job.jobs, job.get_cancellable());
        job.listed(job.list, job.is_cancelled());
    }
}
