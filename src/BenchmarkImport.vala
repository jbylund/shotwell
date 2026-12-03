/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Driver for "shotwell --benchmark-import DIR" (only built with -Dbenchmark=true).
//
// It queues one BatchImport of DIR with copy-to-library, waits until the import is complete and
// the main loop has settled, prints one JSON object to stdout and closes the library window.
// The process exit status (see get_exit_status()) is 0 only if every file was imported.
namespace BenchmarkImport {

// After import_complete, keep the main loop running for this long so that work which the import
// schedules for later (for example thumbnail regeneration after notify_altered) is counted too.
// It is reported separately and is not part of the wall time. Override with
// SHOTWELL_BENCHMARK_SETTLE_MS.
private const uint DEFAULT_SETTLE_MSEC = 2000;

private int exit_status = 2;
private File? source_dir = null;
private int64 start_us = 0;
private int64 end_us = 0;
private int64 first_imported_us = -1;
private int64 imported_signals = 0;
private int64 corpus_files = 0;
private int64 corpus_bytes = 0;
private BatchImport? batch_import = null;
private BenchCounters.Snapshot? at_completion = null;
private ImportManifest? result_manifest = null;
private string? proc_io_start = null;
private string? proc_io_end = null;
private double cpu_user_start = 0;
private double cpu_sys_start = 0;
private double cpu_user_end = 0;
private int64 rss_peak_kb = 0;
private double cpu_sys_end = 0;

// Main-loop lag: a timer at Priority.HIGH fires every LAG_TICK_MSEC. Whenever the main thread is
// busy in one callback, the next tick is late by about as long as that callback ran. This counts
// all main-thread work, including work the import schedules for later (for example
// LibraryPhoto.generate_thumbnails()), not only the BatchImport callbacks.
private const uint LAG_TICK_MSEC = 5;
private const int64 LAG_STALL_US = 20000;

private class LagStats {
    public int64 ticks = 0;
    public int64 max_us = 0;
    public int64 max_end_us = 0;
    public int64 stalls = 0;
    public int64 stall_total_us = 0;
    public int64 lag_total_us = 0;

    public void add(int64 lag_us, int64 now_us) {
        ticks++;
        if (lag_us <= 0)
            return;
        lag_total_us += lag_us;
        if (lag_us > max_us) {
            max_us = lag_us;
            max_end_us = now_us;
        }
        if (lag_us > LAG_STALL_US) {
            stalls++;
            stall_total_us += lag_us;
        }
    }

    public string to_json() {
        // max_end_s is when the longest stall ended, in seconds since the import started
        return ("{ \"tick_ms\": %u, \"ticks\": %s, \"max_s\": %.6f, \"max_end_s\": %.6f, "
            + "\"stalls_over_20ms\": %s, \"stall_total_over_20ms_s\": %.6f, \"lag_total_s\": %.6f }").printf(
            LAG_TICK_MSEC, ticks.to_string(), max_us / 1e6, (max_end_us - start_us) / 1e6,
            stalls.to_string(), stall_total_us / 1e6, lag_total_us / 1e6);
    }
}

private LagStats lag_import = null;
private LagStats lag_settle = null;
private LagStats? lag_current = null;
private int64 lag_last_us = -1;

private bool on_lag_tick() {
    if (lag_current == null)
        return false;

    // the first tick only marks the time: before it, the main loop was not running yet
    int64 now = BenchCounters.now_us();
    if (lag_last_us >= 0)
        lag_current.add(now - lag_last_us - LAG_TICK_MSEC * 1000, now);
    lag_last_us = now;

    return true;
}

public int get_exit_status() {
    return exit_status;
}

private void walk(File dir) {
    try {
        FileEnumerator enumerator = dir.enumerate_children("standard::name,standard::type,standard::size",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        FileInfo? info = null;
        while ((info = enumerator.next_file(null)) != null) {
            File child = dir.get_child(info.get_name());
            if (info.get_file_type() == FileType.DIRECTORY) {
                walk(child);
            } else if (info.get_file_type() == FileType.REGULAR) {
                corpus_files++;
                corpus_bytes += info.get_size();
            }
        }
    } catch (Error err) {
        warning("benchmark: unable to scan %s: %s", dir.get_path(), err.message);
    }
}

private string read_proc_io() {
    try {
        string contents;
        FileUtils.get_contents("/proc/self/io", out contents);

        return contents;
    } catch (Error err) {
        return "";
    }
}

// /proc/self/io as a JSON object of deltas since the start of the import.
private string proc_io_json(string start, string end) {
    var start_values = new Gee.HashMap<string, int64?>();
    foreach (string line in start.split("\n")) {
        string[] parts = line.split(":");
        if (parts.length == 2)
            start_values.set(parts[0].strip(), int64.parse(parts[1].strip()));
    }

    StringBuilder builder = new StringBuilder("{");
    bool first = true;
    foreach (string line in end.split("\n")) {
        string[] parts = line.split(":");
        if (parts.length != 2)
            continue;
        string key = parts[0].strip();
        int64 value = int64.parse(parts[1].strip());
        if (start_values.has_key(key))
            value -= start_values.get(key);
        builder.append_printf("%s\"%s\": %s", first ? " " : ", ", key, value.to_string());
        first = false;
    }
    builder.append(" }");

    return builder.str;
}

// User and system CPU time of this process (all threads), in seconds, from /proc/self/stat.
// The values there are in USER_HZ, which is 100 on Linux. Sandboxed glycin loaders run in
// other processes and are not included.
private void get_cpu_times(out double user, out double sys) {
    user = 0;
    sys = 0;
    try {
        string contents;
        FileUtils.get_contents("/proc/self/stat", out contents);
        // the command name in field 2 may contain spaces, so start after its closing parenthesis
        string[] fields = contents.substring(contents.last_index_of(")") + 2).split(" ");
        // fields[0] is field 3 (state), so utime (field 14) is fields[11]
        if (fields.length > 12) {
            user = int64.parse(fields[11]) / 100.0;
            sys = int64.parse(fields[12]) / 100.0;
        }
    } catch (Error err) {
        // not on Linux
    }
}

// Peak resident set size of this process in kB (VmHWM in /proc/self/status).
private int64 peak_rss_kb() {
    try {
        string contents;
        FileUtils.get_contents("/proc/self/status", out contents);
        foreach (string line in contents.split("\n")) {
            if (line.has_prefix("VmHWM:"))
                return int64.parse(line.substring(6).strip().split(" ")[0]);
        }
    } catch (Error err) {
        // not on Linux
    }

    return 0;
}

private string escape(string? str) {
    if (str == null)
        return "null";

    return "\"" + str.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\"";
}

// A path of the run as the same for every run: the source folder is SRC and the library LIB
private string? relative_path(string? path) {
    if (path == null)
        return null;

    string library = AppDirs.get_import_dir().get_path();
    string source = source_dir.get_path();
    if (path.has_prefix(library))
        return "LIB" + path.substring(library.length);
    if (path.has_prefix(source))
        return "SRC" + path.substring(source.length);

    return path;
}

// What the import reported for each file, as a JSON list sorted by its text (the successes are reported in
// the order the thumbnails were written, which is not the order of the files): the identifiers, the file, the
// result, what it duplicates, and the message
private string per_file_json(ImportManifest manifest) {
    Gee.ArrayList<string> lines = new Gee.ArrayList<string>();
    foreach (BatchImportResult result in manifest.all) {
        string? duplicate_of = null;
        if (result.duplicate_of != null)
            duplicate_of = result.duplicate_of.get_file().get_path();
        lines.add("{ \"src\": %s, \"dest\": %s, \"file\": %s, \"result\": %s, \"duplicate_of\": %s, \"message\": %s }".printf(
            escape(relative_path(result.src_identifier)), escape(relative_path(result.dest_identifier)),
            escape(relative_path(result.file != null ? result.file.get_path() : null)),
            escape(result.result.to_string()), escape(relative_path(duplicate_of)),
            escape(result.errmsg)));
    }
    lines.sort();

    StringBuilder out = new StringBuilder("[");
    for (int i = 0; i < lines.size; i++)
        out.append_printf("%s\n    %s", (i == 0) ? "" : ",", lines[i]);
    out.append(lines.size > 0 ? "\n  ]" : "]");

    return out.str;
}

// A file that is made when the import asks for it, by copying a file into the library, one at a time and in
// order, the way the import from a camera downloads its files (SHOTWELL_BENCHMARK_LAZY_JOBS=1 imports the files
// of the source folder as these jobs; it is how the import of jobs that are not files is tested without a
// camera). A RAW file with a JPEG of its name has the JPEG as its associated file, as the camera does it
// (pair_lazy_jobs()): the RAW file's job copies both, and the JPEG has no job of its own.
internal class LazyCopyJob : BatchImportJob {
    private File source;
    private DateTime modified;
    private uint64 filesize;
    private LazyCopyJob? associated = null;
    private BackingPhotoRow? associated_row = null;

    public File get_source() {
        return source;
    }

    public LazyCopyJob(File source) throws Error {
        this.source = source;
        FileInfo info = source.query_info("standard::size,time::modified", FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        filesize = info.get_size();
        modified = info.get_modification_date_time();
    }

    public override string get_dest_identifier() {
        return source.get_basename();
    }

    public override string get_source_identifier() {
        return source.get_basename();
    }

    public override string get_basename() {
        return source.get_basename();
    }

    public override string get_path() {
        return source.get_parent().get_path();
    }

    public override void set_associated(BatchImportJob associated) {
        this.associated = associated as LazyCopyJob;
    }

    public override bool is_directory() {
        return false;
    }

    public override bool determine_file_size(out uint64 filesize, out File file) {
        file = null;
        filesize = this.filesize;

        return true;
    }

    public override bool prepare(out File file_to_import, out bool copy_to_library,
        Cancellable? cancellable = null) throws Error {
        bool collision;
        File? dest = LibraryFiles.generate_unique_file(source.get_basename(), null, modified, out collision);
        if (dest == null)
            throw new FileError.FAILED("Unable to generate a file name");

        LibraryMonitor.blacklist_file(dest, "LazyCopyJob.prepare");
        try {
            source.copy(dest, FileCopyFlags.OVERWRITE | FileCopyFlags.ALL_METADATA, cancellable);

            if (associated != null) {
                associated_row = RawDeveloper.CAMERA.create_backing_row_for_development(dest.get_path(),
                    associated.get_basename());
                associated.source.copy(File.new_for_path(associated_row.filepath),
                    FileCopyFlags.OVERWRITE | FileCopyFlags.ALL_METADATA, cancellable);
            }
        } finally {
            LibraryMonitor.unblacklist_file(dest);
        }

        file_to_import = dest;
        copy_to_library = false;

        return true;
    }

    public override File? get_associated_file() {
        return (associated_row != null) ? File.new_for_path(associated_row.filepath) : null;
    }

    public override uint64 get_download_size() {
        return filesize + ((associated != null) ? associated.filesize : 0);
    }

    // The download of a camera into memory (CameraImportJob.download()): the source is read into memory, the
    // files are claimed in the library, and the import writes them with the attributes of the source, as
    // prepare()'s copy has them
    public override bool download(ImportRequest request, Cancellable? cancellable = null) throws Error {
        bool collision;
        File? dest = LibraryFiles.generate_unique_file(source.get_basename(), null, modified, out collision);
        if (dest == null)
            throw new FileError.FAILED("Unable to generate a file name");

        LibraryMonitor.blacklist_file(dest, "LazyCopyJob.download");
        request.made.add_claimed(dest);
        File? assoc_dest = null;
        try {
            request.contents = read_contents(source, cancellable);
            request.attributes_of = source;
            if (associated != null) {
                associated_row = RawDeveloper.CAMERA.create_backing_row_for_development(dest.get_path(),
                    associated.get_basename());
                assoc_dest = File.new_for_path(associated_row.filepath);
                LibraryMonitor.blacklist_file(assoc_dest, "LazyCopyJob.download");
                request.made.add_claimed(assoc_dest);
                request.associated_contents = read_contents(associated.source, cancellable);
                request.associated_attributes_of = associated.source;
            }
        } catch (Error err) {
            request.contents = null;
            request.associated_contents = null;

            throw err;
        }

        request.file = dest;
        request.associated = assoc_dest;

        return true;
    }

    private static Bytes read_contents(File file, Cancellable? cancellable) throws Error {
        uint8[] data;
        file.load_contents(cancellable, out data, null);

        return new Bytes.take((owned) data);
    }
}

// Pairs the jobs the way the import page pairs the files of a camera: a RAW file and a JPEG of the same name in
// the same folder, when there is exactly one of each, are one job with the JPEG as its associated job.
private void pair_lazy_jobs(Gee.List<BatchImportJob> jobs) {
    var by_name = new Gee.HashMap<string, Gee.ArrayList<LazyCopyJob>>();
    foreach (BatchImportJob job in jobs) {
        File source = ((LazyCopyJob) job).get_source();
        string name, extension;
        disassemble_filename(source.get_basename(), out name, out extension);
        string key = Path.build_filename(source.get_parent().get_path(), name);
        if (!by_name.has_key(key))
            by_name.set(key, new Gee.ArrayList<LazyCopyJob>());
        by_name.get(key).add((LazyCopyJob) job);
    }

    var paired = new Gee.HashSet<BatchImportJob>();
    foreach (Gee.ArrayList<LazyCopyJob> group in by_name.values) {
        LazyCopyJob? raw = null, jpeg = null;
        int raws = 0, jpegs = 0;
        foreach (LazyCopyJob job in group) {
            string name, extension;
            disassemble_filename(job.get_source().get_basename(), out name, out extension);
            if (extension == null)
                continue;
            if (RawFileFormatProperties.get_instance().is_recognized_extension(extension)) {
                raw = job;
                raws++;
            } else if (JfifFileFormatProperties.get_instance().is_recognized_extension(extension)) {
                jpeg = job;
                jpegs++;
            }
        }
        if (raws == 1 && jpegs == 1) {
            raw.set_associated(jpeg);
            paired.add(jpeg);
        }
    }
    jobs.remove_all(paired);
}

private void add_lazy_jobs(Gee.List<BatchImportJob> jobs, File dir) {
    try {
        FileEnumerator enumerator = dir.enumerate_children("standard::name,standard::type",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        FileInfo info;
        while ((info = enumerator.next_file()) != null) {
            File child = dir.get_child(info.get_name());
            if (info.get_file_type() == FileType.DIRECTORY)
                add_lazy_jobs(jobs, child);
            else if (info.get_file_type() == FileType.REGULAR)
                jobs.add(new LazyCopyJob(child));
        }
    } catch (Error err) {
        warning("benchmark: %s: %s", dir.get_path(), err.message);
    }
}

// What the application has built when the library is ready, as a few numbers and hashes, so that a
// change that makes start-up faster can be shown to build the same thing: the counts of the
// collections, the rows of the sidebar (depth and name of each, in the order of the tree), and the
// page that is open (its name, the size of its view and the order of its photos). Printed as the
// "startup_fingerprint" of the result when SHOTWELL_BENCHMARK_FINGERPRINT is 1; it is computed
// after the clock of the import is read, so it is not part of import_start_s.
private string? startup_fingerprint_json = null;

private uint64 fnv1a(uint64 hash, string text) {
    for (int ctr = 0; ctr < text.length; ctr++)
        hash = (hash ^ (uint64) text.data[ctr]) * 1099511628211;

    return (hash ^ 0xff) * 1099511628211;
}

// A hash over every photo's fields and every event's, so that a change that builds the objects
// differently is checked against all of them. Each object is hashed on its own (the text of its
// fields) and the hashes are added up, so the sum does not depend on the order of the collection;
// "order" is a separate hash of the source ids in the order the collection holds them.
private void fingerprint_objects(out uint64 photo_sum, out uint64 photo_order, out uint64 event_sum,
    out uint64 event_order, out int event_media) {
    photo_sum = 0;
    photo_order = (uint64) 0xcbf29ce484222325;
    foreach (DataObject object in LibraryPhoto.global.get_all()) {
        LibraryPhoto photo = (LibraryPhoto) object;
        DateTime? timestamp = photo.get_timestamp();
        DateTime? exposure = photo.get_exposure_time();
        Dimensions dim = photo.get_dimensions();
        GpsCoords gps = photo.get_gps_coords();
        string text = "%" + int64.FORMAT + "|%s|%s|%" + uint64.FORMAT + "|%" + int64.FORMAT + "|%"
            + int64.FORMAT + "|%" + int64.FORMAT + "|%" + int64.FORMAT + "|%d|%" + uint64.FORMAT
            + "|%d|%d|%d|%d|%s|%s|%s|%s|%s|%d|%d|%d|%f|%f|%s|%s";
        string line = text.printf(photo.get_photo_id().id, photo.get_source_id(),
            photo.get_master_file().get_path(), photo.get_master_filesize(),
            (timestamp != null) ? timestamp.to_unix() : int64.MIN,
            (exposure != null) ? exposure.to_unix() : int64.MIN, photo.get_event_id().id,
            photo.get_import_id().id, (int) photo.get_rating(), photo.get_flags(),
            (int) photo.get_orientation(), dim.width, dim.height,
            (int) photo.get_master_file_format(), photo.get_master_hashes().xxh3 ?? "(null)", photo.get_title() ?? "(null)",
            photo.get_comment() ?? "(null)", photo.get_indexable_keywords() ?? "(null)",
            photo.get_basename(), photo.is_trashed() ? 1 : 0, photo.is_offline() ? 1 : 0,
            gps.has_gps, gps.latitude, gps.longitude, photo.get_editable_file() != null ? "e" : "-",
            photo.get_exposure_time() != null ? "x" : "-");
        photo_sum += fnv1a((uint64) 0xcbf29ce484222325, line);
        photo_order = fnv1a(photo_order, photo.get_source_id());
    }

    event_sum = 0;
    event_order = (uint64) 0xcbf29ce484222325;
    event_media = 0;
    foreach (DataObject object in Event.global.get_all()) {
        Event event = (Event) object;
        MediaSource? primary = event.get_primary_source();
        DateTime? start = event.get_start_time();
        DateTime? end = event.get_end_time();
        string line = "%" + int64.FORMAT + "|%s|%s|%s|%s|%d|%" + int64.FORMAT + "|%" + int64.FORMAT + "|%s";
        string text = line.printf(event.get_event_id().id, event.get_source_id(),
            event.get_raw_name() ?? "(null)", event.get_comment() ?? "(null)",
            (primary != null) ? primary.get_source_id() : "(none)", event.get_media_count(),
            (start != null) ? start.to_unix() : int64.MIN, (end != null) ? end.to_unix() : int64.MIN,
            event.get_indexable_keywords() ?? "(null)");
        event_sum += fnv1a(event.get_view_order_hash_for_benchmark(), text);
        event_order = fnv1a(event_order, event.get_source_id());
        event_media += event.get_media_count();
    }
}

private string compute_startup_fingerprint(LibraryWindow window) {
    uint64 sidebar_hash = (uint64) 0xcbf29ce484222325;
    int sidebar_rows = 0;
    Gtk.TreeModel? model = window.get_sidebar_model_for_benchmark();
    if (model != null) {
        model.foreach((m, path, iter) => {
            Value name_value;
            m.get_value(iter, 0, out name_value);
            string? name = (string?) name_value;
            sidebar_hash = fnv1a(sidebar_hash, "%d:%s".printf(path.get_depth(), name ?? ""));
            sidebar_rows++;

            return false;
        });
    }

    uint64 view_hash = (uint64) 0xcbf29ce484222325;
    int view_count = 0;
    string page_name = "";
    Page? page = window.get_current_page();
    if (page != null) {
        page_name = page.get_page_name();
        foreach (DataObject object in page.get_view().get_all()) {
            DataView? view = object as DataView;
            if (view == null)
                continue;

            view_hash = fnv1a(view_hash, view.get_source().get_source_id());
            view_count++;
        }
    }

    string hash_format = "%016" + uint64.FORMAT_MODIFIER + "x";
    uint64 photo_sum, photo_order, event_sum, event_order;
    int event_media;
    fingerprint_objects(out photo_sum, out photo_order, out event_sum, out event_order, out event_media);
    StringBuilder json = new StringBuilder("{ ");
    json.append_printf("\"photos\": %d, \"videos\": %d, \"events\": %d, \"tags\": %d, ",
        LibraryPhoto.global.get_count(), Video.global.get_count(), Event.global.get_count(),
        Tag.global.get_count());
    json.append_printf("\"photo_fields_hash\": \"%s\", \"photo_order_hash\": \"%s\", ",
        photo_sum.to_string(hash_format), photo_order.to_string(hash_format));
    json.append_printf("\"event_fields_hash\": \"%s\", \"event_order_hash\": \"%s\", \"event_media\": %d, ",
        event_sum.to_string(hash_format), event_order.to_string(hash_format), event_media);
    json.append_printf("\"sidebar_rows\": %d, \"sidebar_hash\": \"%s\", ", sidebar_rows,
        sidebar_hash.to_string(hash_format));
    json.append_printf("\"page\": %s, \"view_count\": %d, \"view_hash\": \"%s\" }", escape(page_name),
        view_count, view_hash.to_string(hash_format));

    return json.str;
}

// Called from library_exec() after the library window is presented and before the main loop
// starts.
public void start(string dir) {
    source_dir = File.new_for_commandline_arg(dir);
    File library_dir = AppDirs.get_import_dir();

    BenchCounters.set_directories(source_dir, library_dir);
    walk(source_dir);

    if (AppDirs.is_in_import_dir(source_dir))
        warning("benchmark: %s is inside the library directory %s, files will not be copied",
            source_dir.get_path(), library_dir.get_path());

    Gee.ArrayList<BatchImportJob> jobs = new Gee.ArrayList<BatchImportJob>();
    if (Environment.get_variable("SHOTWELL_BENCHMARK_LAZY_JOBS") == "1") {
        add_lazy_jobs(jobs, source_dir);
        pair_lazy_jobs(jobs);
    } else
        jobs.add(new FileImportJob(source_dir, !AppDirs.is_in_import_dir(source_dir), true));

    batch_import = new BatchImport(jobs, "benchmark_import", null);
    batch_import.imported.connect(on_imported);
    batch_import.import_complete.connect(on_import_complete);

    proc_io_start = read_proc_io();
    get_cpu_times(out cpu_user_start, out cpu_sys_start);
    start_us = BenchCounters.now_us();

    if (Environment.get_variable("SHOTWELL_BENCHMARK_FINGERPRINT") == "1")
        startup_fingerprint_json = compute_startup_fingerprint((LibraryWindow) AppWindow.get_instance());

    lag_import = new LagStats();
    lag_settle = new LagStats();
    lag_current = lag_import;
    Timeout.add(LAG_TICK_MSEC, on_lag_tick, Priority.HIGH);

    // SHOTWELL_BENCHMARK_CANCEL_AFTER_MS: the user cancels the import that long after it started
    string? cancel_after = Environment.get_variable("SHOTWELL_BENCHMARK_CANCEL_AFTER_MS");
    if (cancel_after != null && cancel_after != "") {
        Timeout.add((uint) int.parse(cancel_after), () => {
            batch_import.user_halt();

            return false;
        });
    }

    // SHOTWELL_BENCHMARK_KILL_AFTER_MS: the process is killed that long after the import started, as a crash would
    // stop it (for the start-up after it: build-aux/bench/crash-check.sh)
    string? kill_after = Environment.get_variable("SHOTWELL_BENCHMARK_KILL_AFTER_MS");
    if (kill_after != null && kill_after != "") {
        Timeout.add((uint) int.parse(kill_after), () => {
            Posix.kill(Posix.getpid(), Posix.Signal.KILL);

            return false;
        });
    }

    LibraryWindow library_window = (LibraryWindow) AppWindow.get_instance();
    library_window.enqueue_batch_import(batch_import, true);
    library_window.switch_to_import_queue_page();
}

private void on_imported(MediaSource source, Gdk.Pixbuf pixbuf, int to_follow) {
    if (first_imported_us < 0)
        first_imported_us = BenchCounters.now_us();
    imported_signals++;
}

private void on_import_complete(ImportManifest manifest, BatchImportRoll import_roll) {
    end_us = BenchCounters.now_us();
    lag_current = lag_settle;
    at_completion = new BenchCounters.Snapshot();
    proc_io_end = read_proc_io();
    get_cpu_times(out cpu_user_end, out cpu_sys_end);
    rss_peak_kb = peak_rss_kb();
    result_manifest = manifest;

    uint settle = DEFAULT_SETTLE_MSEC;
    string? env = Environment.get_variable("SHOTWELL_BENCHMARK_SETTLE_MS");
    if (env != null && env != "")
        settle = (uint) int.parse(env);

    // Let the rest of the import roll through the main loop first (flush_ready_sources and
    // friends run right after the signal), then wait for deferred work.
    Timeout.add(settle, () => {
        Idle.add(finish, Priority.LOW);

        return false;
    });
}

private bool finish() {
    BenchCounters.Snapshot after_settle = new BenchCounters.Snapshot();
    lag_current = null;

    ImportManifest manifest = result_manifest;
    int failures = manifest.failed.size + manifest.camera_failed.size + manifest.write_failed.size
        + manifest.skipped_photos.size + manifest.skipped_files.size + manifest.aborted.size
        + manifest.already_imported.size + manifest.corrupt_files.size;

    int64 imported_bytes = 0;
    int64 imported_files = 0;
    foreach (MediaSource source in manifest.imported) {
        imported_files++;
        if (source is PhotoSource)
            imported_bytes += (int64) ((PhotoSource) source).get_master_filesize();
        else
            imported_bytes += (int64) source.get_filesize();
    }

    // RAW+JPEG pairs: the JPEG becomes the CAMERA development of the RAW, so it is not in
    // manifest.imported (and its size is not in imported_bytes), but it was copied.
    int64 associated_files = 0;
    foreach (MediaSource source in manifest.imported) {
        Photo? photo = source as Photo;
        if (photo != null && photo.get_master_file_format() == PhotoFileFormat.RAW
            && photo.is_raw_developer_available(RawDeveloper.CAMERA))
            associated_files++;
    }

    double wall = (end_us - start_us) / 1e6;
    int64 main_thread_us = 0;
    for (int i = 0; i < BenchCounters.Probe.COUNT; i++) {
        BenchCounters.Probe probe = (BenchCounters.Probe) i;
        if (probe.is_main_thread())
            main_thread_us += at_completion.total_us(probe);
    }

    exit_status = (failures == 0 && imported_files > 0
        && imported_files + associated_files == corpus_files) ? 0 : 1;

    StringBuilder json = new StringBuilder("{\n");
    json.append_printf("  \"benchmark\": \"shotwell-import\",\n");
    json.append_printf("  \"version\": %s,\n", escape(Resources.APP_VERSION));
    json.append_printf("  \"git_version\": %s,\n", escape(Resources.GIT_VERSION));
    json.append_printf("  \"source_dir\": %s,\n", escape(source_dir.get_path()));
    json.append_printf("  \"library_dir\": %s,\n", escape(AppDirs.get_import_dir().get_path()));
    json.append_printf("  \"threads\": %d,\n", (int) get_num_processors());
    json.append_printf("  \"import_workers\": %u,\n", Workers.thread_per_cpu_minus_one());
    json.append_printf("  \"default_raw_developer\": %s,\n",
        escape(Config.Facade.get_instance().get_default_raw_developer().to_string()));
    json.append_printf("  \"wall_s\": %.6f,\n", wall);
    // the probes' first_start_s count from the same origin as this
    json.append_printf("  \"import_start_s\": %.6f,\n", start_us / 1e6);
    json.append_printf("  \"startup_fingerprint\": %s,\n", startup_fingerprint_json ?? "null");
    json.append_printf("  \"first_imported_s\": %.6f,\n",
        first_imported_us >= 0 ? (first_imported_us - start_us) / 1e6 : -1.0);
    json.append_printf("  \"corpus_files\": %s,\n", corpus_files.to_string());
    json.append_printf("  \"corpus_bytes\": %s,\n", corpus_bytes.to_string());
    json.append_printf("  \"imported_files\": %s,\n", imported_files.to_string());
    json.append_printf("  \"associated_files\": %s,\n", associated_files.to_string());
    json.append_printf("  \"imported_bytes\": %s,\n", imported_bytes.to_string());
    json.append_printf("  \"imported_signals\": %s,\n", imported_signals.to_string());
    json.append_printf("  \"ordered_prepare_items\": %d,\n", batch_import.ordered_prepare_count);
    json.append_printf("  \"results\": { \"success\": %d, \"failed\": %d, \"camera_failed\": %d, "
        + "\"write_failed\": %d, \"skipped_photos\": %d, \"skipped_files\": %d, \"aborted\": %d, "
        + "\"already_imported\": %d, \"corrupt_files\": %d },\n", manifest.success.size,
        manifest.failed.size, manifest.camera_failed.size, manifest.write_failed.size,
        manifest.skipped_photos.size, manifest.skipped_files.size, manifest.aborted.size,
        manifest.already_imported.size, manifest.corrupt_files.size);
    json.append_printf("  \"failures\": %d,\n", failures);
    json.append_printf("  \"per_file\": %s,\n", per_file_json(manifest));
    json.append_printf("  \"ok\": %s,\n", exit_status == 0 ? "true" : "false");
    json.append_printf("  \"throughput_mb_s\": %.3f,\n", wall > 0 ? corpus_bytes / wall / 1e6 : 0.0);
    json.append_printf("  \"main_thread_callbacks_s\": %.6f,\n", main_thread_us / 1e6);
    json.append_printf("  \"main_thread_busy_fraction\": %.4f,\n",
        wall > 0 ? main_thread_us / 1e6 / wall : 0.0);
    json.append_printf("  \"main_loop_lag\": %s,\n", lag_import.to_json());
    json.append_printf("  \"main_loop_lag_after_completion\": %s,\n", lag_settle.to_json());
    json.append_printf("  \"process_cpu_s\": { \"user\": %.3f, \"system\": %.3f },\n",
        cpu_user_end - cpu_user_start, cpu_sys_end - cpu_sys_start);
    json.append_printf("  \"peak_rss_mb\": %.1f,\n", rss_peak_kb / 1024.0);
    json.append_printf("  \"proc_self_io\": %s,\n", proc_io_json(proc_io_start, proc_io_end));
    json.append_printf("  \"counters\": %s,\n", at_completion.to_json(null, "  "));
    json.append_printf("  \"counters_after_completion\": %s\n", after_settle.to_json(at_completion, "  "));
    json.append("}\n");

    stdout.printf("%s", json.str);
    stdout.flush();

    if (exit_status != 0) {
        foreach (BatchImportResult result in manifest.all) {
            if (result.result != ImportResult.SUCCESS)
                printerr("benchmark: %s: %s %s\n", result.src_identifier, result.result.to_string(),
                    result.errmsg ?? "");
        }
        if (imported_files + associated_files != corpus_files)
            printerr("benchmark: %s files in %s, %s imported and %s attached as RAW+JPEG\n",
                corpus_files.to_string(), source_dir.get_path(), imported_files.to_string(),
                associated_files.to_string());
    }

    AppWindow.get_instance().close();

    return false;
}

}
