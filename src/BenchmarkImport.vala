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
// the fatal_error signals of the measured import
private int fatal_errors = 0;
// the peak resident memory of the process (VmHWM, kB) when the measured import starts
private int64 peak_rss_before_kb = 0;
private BenchCounters.Snapshot? at_completion = null;
private ImportManifest? result_manifest = null;
private string? proc_io_start = null;
private string? proc_io_end = null;
private double cpu_user_start = 0;
private double cpu_sys_start = 0;
private double cpu_user_end = 0;
private int64 rss_peak_kb = 0;
private double cpu_sys_end = 0;
// The main thread's time: waiting in poll() (BenchCounters.time_main_loop_polls()) at the start, at
// import_complete and at the end of the settle time; and its CPU time at the start and at import_complete
private int64 poll_start_us = 0;
private int64 poll_end_us = 0;
private double main_cpu_start = 0;
private double main_cpu_end = 0;
private string? outside_probes_json = null;
// the photos that SHOTWELL_BENCHMARK_EDIT_AFTER_MS edits, and what was done to each
private Gee.ArrayList<LibraryPhoto>? edited = null;
private const string[] EDITS = { "deleted", "appended", "touched" };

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

// User and system CPU time of the main thread, in seconds (as get_cpu_times(), from the stat of the thread
// whose id is the process's)
private double get_main_thread_cpu_time() {
    try {
        string contents;
        FileUtils.get_contents("/proc/self/task/%d/stat".printf((int) Posix.getpid()), out contents);
        string[] fields = contents.substring(contents.last_index_of(")") + 2).split(" ");
        if (fields.length > 12)
            return (int64.parse(fields[11]) + int64.parse(fields[12])) / 100.0;
    } catch (Error err) {
        // not on Linux
    }

    return 0;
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

// A file that is downloaded when the import asks for it, by reading a file into memory, one at a time and in order,
// the way the import from a camera downloads its files (SHOTWELL_BENCHMARK_LAZY_JOBS=1 imports the files of the
// source folder as these jobs; it is how the import of jobs that are not files is tested without a camera). Each
// file is a job of its own, as each file of a camera is, and the job of a RAW file has the job of its JPEG, as a
// camera's page gives them.
internal class LazyCopyJob : BatchImportJob {
    private File source;
    private DateTime modified;
    private uint64 filesize;
    public LazyCopyJob? paired = null;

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

    public override BatchImportJob? get_paired_job() {
        return paired;
    }

    public override string get_basename() {
        return source.get_basename();
    }

    public override string get_path() {
        return source.get_parent().get_path();
    }

    public override bool is_directory() {
        return false;
    }

    public override bool determine_file_size(out uint64 filesize, out File file) {
        file = null;
        filesize = this.filesize;

        return true;
    }

    public override bool downloads() {
        return true;
    }

    public override uint64 get_download_size() {
        return filesize;
    }

    // named in the library as a camera's file would be, by its name and time, with the attributes of the source
    public override DateTime? get_download_time() {
        return modified;
    }

    public override File? get_download_attributes() {
        return source;
    }

    public override Bytes download(Cancellable? cancellable = null) throws Error {
        return read_contents(source, cancellable);
    }

    public override void download_to(File dest, Cancellable? cancellable = null) throws Error {
        BufferedFileReader.stream(source.get_path(), dest, false, cancellable);
    }

    private static Bytes read_contents(File file, Cancellable? cancellable) throws Error {
        uint8[] data;
        file.load_contents(cancellable, out data, null);

        return new Bytes.take((owned) data);
    }
}

// The jobs of the files under `dir`, paired once, as a camera's page pairs its files (ImportList.find_pairs()): the
// job of a RAW file has the job of its JPEG, which is not in `jobs`
private void add_lazy_jobs(Gee.List<BatchImportJob> jobs, File dir) {
    Gee.List<LazyCopyJob> found = new Gee.ArrayList<LazyCopyJob>();
    find_lazy_jobs(found, dir);
    Gee.List<LazyCopyJob> kept = ImportList.pair_items<LazyCopyJob>(found,
        (job) => { return File.new_for_path(job.get_path()).get_child(job.get_basename()).get_path(); },
        (raw, jpeg) => {
            raw.paired = jpeg;
            return raw;
        });
    foreach (LazyCopyJob job in kept)
        jobs.add(job);
}

private void find_lazy_jobs(Gee.List<LazyCopyJob> jobs, File dir) {
    try {
        FileEnumerator enumerator = dir.enumerate_children("standard::name,standard::type",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        FileInfo info;
        while ((info = enumerator.next_file()) != null) {
            File child = dir.get_child(info.get_name());
            if (info.get_file_type() == FileType.DIRECTORY)
                find_lazy_jobs(jobs, child);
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
private string? tag_test_json = null;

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

// The tags: for each tag its path, its number of photos and a hash of their source ids (a sum, so
// independent of the order), summed over the tags; and, for each photo or video that has tags, the
// tags the user sees on it (Tag.make_user_visible_tag_list: the terminal tags, one for each visible
// name, in the order they are shown), summed over the media. The first says what each tag holds,
// the second what each photo shows.

// The tags that an export writes into a file: for the first photos that have tags, the file is exported and the three
// fields that carry the tags are read back (Xmp.dc.subject, Iptc.Application2.Keywords, Xmp.lr.hierarchicalSubject, each
// as the list of the file, in its order). One hash over all, and the number of photos and of values.
private string? exported_tags_hash = null;
private int exported_tags_photos = 0;
private int exported_tags_values = 0;

private void fingerprint_exported_tags() {
    string hash_format = "%016" + uint64.FORMAT_MODIFIER + "x";
    string[] fields = { "Xmp.dc.subject", "Iptc.Application2.Keywords", "Xmp.lr.hierarchicalSubject" };
    uint64 sum = (uint64) 0xcbf29ce484222325;
    string dir;
    try {
        dir = DirUtils.make_tmp("shotwell-export-XXXXXX");
    } catch (FileError err) {
        printerr("benchmark: exported tags: %s\n", err.message);
        return;
    }
    Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
    foreach (DataObject object in LibraryPhoto.global.get_all())
        photos.add((LibraryPhoto) object);
    photos.sort((a, b) => (int) (a.get_instance_id() - b.get_instance_id()));
    foreach (LibraryPhoto photo in photos) {
        if (exported_tags_photos >= 150)
            break;
        if (Tag.global.fetch_for_source(photo) == null || photo.get_file_format() != PhotoFileFormat.JFIF)
            continue;
        string path = Path.build_filename(dir, "%s.jpg".printf(photo.get_source_id()));
        try {
            photo.export(File.new_for_path(path), Scaling.for_original(), Jpeg.Quality.HIGH, PhotoFileFormat.JFIF);
            PhotoMetadata? metadata = PhotoFileFormat.JFIF.create_reader(path).read_metadata();
            StringBuilder line = new StringBuilder(photo.get_source_id());
            foreach (string field in fields) {
                line.append("#" + field);
                Gee.List<string>? values = (metadata != null) ? metadata.get_string_multiple(field) : null;
                if (values != null) {
                    foreach (string value in values) {
                        line.append("|" + value);
                        exported_tags_values++;
                    }
                }
            }
            sum = fnv1a(sum, line.str);
            exported_tags_photos++;
        } catch (Error err) {
            printerr("benchmark: exported tags of %s: %s\n", photo.get_source_id(), err.message);
        }
        FileUtils.unlink(path);
    }
    DirUtils.remove(dir);
    exported_tags_hash = sum.to_string(hash_format);
}

private uint64 keywords_sum = 0;
private uint64 keywords_sorted_sum = 0;

private void fingerprint_tags(out uint64 tag_sum, out int tag_memberships, out uint64 visible_sum,
    out int tagged_media, out int visible_memberships) {
    keywords_sum = 0;
    keywords_sorted_sum = 0;
    string hash_format = "%016" + uint64.FORMAT_MODIFIER + "x";
    tag_sum = 0;
    tag_memberships = 0;
    foreach (DataObject object in Tag.global.get_all()) {
        Tag tag = (Tag) object;
        uint64 members = 0;
        int count = 0;
        foreach (MediaSource media in tag.get_sources()) {
            members += fnv1a((uint64) 0xcbf29ce484222325, media.get_source_id());
            count++;
        }
        tag_memberships += count;
        tag_sum += fnv1a((uint64) 0xcbf29ce484222325, ("%s|%d|" + hash_format).printf(tag.get_path(),
            count, members));
    }

    visible_sum = 0;
    tagged_media = 0;
    visible_memberships = 0;
    Gee.ArrayList<MediaSource> media_list = new Gee.ArrayList<MediaSource>();
    foreach (DataObject object in LibraryPhoto.global.get_all())
        media_list.add((MediaSource) object);
    foreach (DataObject object in Video.global.get_all())
        media_list.add((MediaSource) object);
    foreach (MediaSource media in media_list) {
        // the tags in the order of their names, as a thumbnail has them
        // the keywords that are written into the file: the names of the photo's tags in the order that it has them
        Gee.List<Tag>? written = Tag.global.fetch_for_source(media);
        if (written != null && written.size > 0) {
            StringBuilder keywords = new StringBuilder(media.get_source_id());
            Gee.ArrayList<string> names = new Gee.ArrayList<string>();
            foreach (Tag tag in written) {
                keywords.append("|");
                keywords.append(tag.get_name());
                names.add(tag.get_name());
            }
            keywords_sum += fnv1a((uint64) 0xcbf29ce484222325, keywords.str);
            names.sort((x, y) => strcmp(x, y));
            keywords_sorted_sum += fnv1a((uint64) 0xcbf29ce484222325,
                media.get_source_id() + "|" + string.joinv("|", names.to_array()));
        }

        Gee.SortedSet<Tag>? tags = Tag.global.fetch_sorted_for_source(media);
        if (tags == null || tags.size == 0)
            continue;

        StringBuilder line = new StringBuilder(media.get_source_id());
        foreach (Tag tag in Tag.make_user_visible_tag_list(tags)) {
            line.append("|");
            line.append(tag.get_path());
            visible_memberships++;
        }
        visible_sum += fnv1a((uint64) 0xcbf29ce484222325, line.str);
        tagged_media++;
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
    uint64 tag_sum, visible_sum;
    int tag_memberships, tagged_media, visible_memberships;
    fingerprint_exported_tags();
    fingerprint_tags(out tag_sum, out tag_memberships, out visible_sum, out tagged_media,
        out visible_memberships);
    StringBuilder json = new StringBuilder("{ ");
    json.append_printf("\"photos\": %d, \"videos\": %d, \"events\": %d, \"tags\": %d, ",
        LibraryPhoto.global.get_count(), Video.global.get_count(), Event.global.get_count(),
        Tag.global.get_count());
    int64 tag_rows = 0, tag_strays = -1;
    try {
        tag_rows = TagTable.get_instance().get_membership_total();
        tag_strays = TagTable.get_instance().count_memberships_with_a_descendant();
    } catch (DatabaseError err) {
        printerr("benchmark: tag rows: %s\n", err.message);
    }
    json.append_printf("\"tag_rows\": %s, \"tag_strays\": %s, ", tag_rows.to_string(), tag_strays.to_string());
    json.append_printf("\"tag_memberships\": %d, \"tag_hash\": \"%s\", \"tagged_media\": %d, "
        + "\"visible_memberships\": %d, \"visible_hash\": \"%s\", ", tag_memberships,
        tag_sum.to_string(hash_format), tagged_media, visible_memberships,
        visible_sum.to_string(hash_format));
    json.append_printf("\"exported_tags_hash\": \"%s\", \"exported_tags_photos\": %d, \"exported_tags_values\": %d, ",
        exported_tags_hash, exported_tags_photos, exported_tags_values);
    json.append_printf("\"keywords_hash\": \"%s\", \"keywords_sorted_hash\": \"%s\", ",
        keywords_sum.to_string(hash_format), keywords_sorted_sum.to_string(hash_format));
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
    watch_discovery();
    walk(source_dir);

    if (AppDirs.is_in_import_dir(source_dir))
        warning("benchmark: %s is inside the library directory %s, files will not be copied",
            source_dir.get_path(), library_dir.get_path());

    // SHOTWELL_BENCHMARK_REIMPORT=1: the files are imported once, some of their photos are put in the trash or
    // made offline (arrange_library()), and the import that is measured imports the same files again
    if (Environment.get_variable("SHOTWELL_BENCHMARK_REIMPORT") == "1") {
        prepare_library();

        return;
    }

    // SHOTWELL_BENCHMARK_REIMPORT=renamed: the files are imported once, and the import that is measured imports
    // copies of them whose names say another format (renamed_copies())
    if (Environment.get_variable("SHOTWELL_BENCHMARK_REIMPORT") == "renamed") {
        prepare_library(false);

        return;
    }

    start_import();
}

// Copies of the files of the corpus, in a folder of their own, each named as a PNG: a.jpg is a.jpg.png. The
// import that is measured imports this folder instead of the corpus.
private void renamed_copies() {
    File copies = File.new_for_path(Environment.get_tmp_dir()).get_child("shotwell-bench-renamed");
    try {
        copies.make_directory_with_parents(null);
        copy_renamed(source_dir, copies);
    } catch (Error err) {
        error("benchmark: copying %s to %s: %s", source_dir.get_path(), copies.get_path(), err.message);
    }
    source_dir = copies;
}

private void copy_renamed(File dir, File into) throws Error {
    FileEnumerator enumerator = dir.enumerate_children("standard::name,standard::type",
        FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
    FileInfo? info = null;
    while ((info = enumerator.next_file(null)) != null) {
        File child = dir.get_child(info.get_name());
        if (info.get_file_type() == FileType.DIRECTORY) {
            File sub = into.get_child(info.get_name());
            sub.make_directory(null);
            copy_renamed(child, sub);
        } else if (info.get_file_type() == FileType.REGULAR) {
            child.copy(into.get_child(info.get_name() + ".png"), FileCopyFlags.NONE, null, null);
        }
    }
}

private Gee.ArrayList<BatchImportJob> make_jobs() {
    Gee.ArrayList<BatchImportJob> jobs = new Gee.ArrayList<BatchImportJob>();
    if (Environment.get_variable("SHOTWELL_BENCHMARK_LAZY_JOBS") == "1") {
        add_lazy_jobs(jobs, source_dir);
    } else
        jobs.add(new FileImportJob(source_dir, !AppDirs.is_in_import_dir(source_dir), true));

    return jobs;
}

private BatchImport? prepare_import = null;
private int library_files_before = -1;
private int files_deleted = 0;

// `arrange`: the library is arranged (arrange_library()); else the import that is measured imports renamed copies
private void prepare_library(bool arrange = true) {
    prepare_import = new BatchImport(make_jobs(), "benchmark_prepare", null);
    prepare_import.import_complete.connect((manifest) => {
        // after the rest of the import's work on the main loop, as for the import that is measured
        Timeout.add(DEFAULT_SETTLE_MSEC, () => {
            if (arrange)
                arrange_library(manifest);
            else
                renamed_copies();
            start_import();

            return false;
        });
    });
    ((LibraryWindow) AppWindow.get_instance()).enqueue_batch_import(prepare_import, true);
}

// The photos of the first import, in the order of their files: the first of every four is put in the trash, the
// second is put in the trash and its file deleted, the third has its file deleted and is made offline, and the
// fourth is left as it is
private void arrange_library(ImportManifest manifest) {
    Gee.ArrayList<LibraryPhoto> photos = new Gee.ArrayList<LibraryPhoto>();
    foreach (MediaSource source in manifest.imported) {
        if (source is LibraryPhoto)
            photos.add((LibraryPhoto) source);
    }
    photos.sort((a, b) => strcmp(a.get_master_file().get_path(), b.get_master_file().get_path()));

    library_files_before = count_files(AppDirs.get_import_dir());
    int trashed = 0, trashed_gone = 0, offline = 0;
    for (int i = 0; i < photos.size; i++) {
        LibraryPhoto photo = photos.get(i);
        if (i % 4 == 1 || i % 4 == 2) {
            try {
                photo.get_master_file().delete(null);
                files_deleted++;
            } catch (Error err) {
                printerr("benchmark: deleting %s: %s\n", photo.get_master_file().get_path(), err.message);
            }
        }
        switch (i % 4) {
            case 0:
                photo.trash();
                trashed++;
                break;
            case 1:
                photo.trash();
                trashed_gone++;
                break;
            case 2:
                photo.mark_offline();
                offline++;
                break;
            default:
                break;
        }
    }
    printerr("benchmark: before the import again: %d photos in the trash, %d in the trash without their file, "
        + "%d offline, %d as they were\n", trashed, trashed_gone, offline,
        photos.size - trashed - trashed_gone - offline);
}

private void start_import() {
    Gee.ArrayList<BatchImportJob> jobs = make_jobs();
    peak_rss_before_kb = peak_rss_kb();
    batch_import = new BatchImport(jobs, "benchmark_import", null);
    batch_import.imported.connect(on_imported);
    batch_import.import_complete.connect(on_import_complete);
    batch_import.fatal_error.connect(() => { fatal_errors++; });
    string? observers_path = Environment.get_variable("SHOTWELL_BENCHMARK_OBSERVERS");
    if (observers_path != null && observers_path != "")
        watch_observers(observers_path);

    proc_io_start = read_proc_io();
    DatabaseTable.bench_start_sql_counts();
    get_cpu_times(out cpu_user_start, out cpu_sys_start);
    main_cpu_start = get_main_thread_cpu_time();
    BenchCounters.time_main_loop_polls();
    poll_start_us = BenchCounters.main_loop_poll_us();
    start_us = BenchCounters.now_us();

    if (Environment.get_variable("SHOTWELL_BENCHMARK_FINGERPRINT") == "1")
        startup_fingerprint_json = compute_startup_fingerprint((LibraryWindow) AppWindow.get_instance());
    if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGTEST") == "1")
        tag_test_json = run_tag_test();
    if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGTEST") == "2")
        tag_test_json = run_tag_timing();

    lag_import = new LagStats();
    lag_settle = new LagStats();
    lag_current = lag_import;
    Timeout.add(LAG_TICK_MSEC, on_lag_tick, Priority.HIGH);

    // SHOTWELL_BENCHMARK_CANCEL_AFTER_MS: the user cancels the import that long after it started
    string? cancel_after = Environment.get_variable("SHOTWELL_BENCHMARK_CANCEL_AFTER_MS");
    if (cancel_after != null && cancel_after != "") {
        Timeout.add((uint) int.parse(cancel_after), () => {
            observe("cancel");
            batch_import.user_halt();

            return false;
        });
    }

    // SHOTWELL_BENCHMARK_DEADLINE_MS: the import that has not completed that long after it started is reported,
    // and the process exits with status 3 (an import that never completes is a failure of the test, not a hang)
    string? deadline = Environment.get_variable("SHOTWELL_BENCHMARK_DEADLINE_MS");
    if (deadline != null && deadline != "") {
        Timeout.add((uint) int.parse(deadline), () => {
            if (end_us == 0) {
                printerr("benchmark: the import did not complete in %s ms\n", deadline);
                Posix._exit(3);
            }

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

    // SHOTWELL_BENCHMARK_CANCEL_BEFORE_LISTING=1: the user cancels the import before its listing has run
    if (Environment.get_variable("SHOTWELL_BENCHMARK_CANCEL_BEFORE_LISTING") == "1") {
        observe("cancel");
        batch_import.user_halt();
    }

    LibraryWindow library_window = (LibraryWindow) AppWindow.get_instance();
    time_frames(library_window);
    library_window.enqueue_batch_import(batch_import, true);
    library_window.switch_to_import_queue_page();
}

// SHOTWELL_BENCHMARK_OBSERVERS=FILE: what the observers of the import see, written to FILE for
// build-aux/bench/observers.py. One line for each signal of the import and each addition to the collections of
// photos and videos, in the order they came, each with the main loop's iteration it came in
// (BenchCounters.main_loop_polls()).
private FileStream? observers = null;

private void observe(string text) {
    if (observers != null)
        observers.printf("%s\t%s\n", BenchCounters.main_loop_polls().to_string(), text);
}

private string source_path(MediaSource source) {
    return relative_path(source.get_file().get_path()) ?? "(none)";
}

private void observe_added(string collection, Gee.Iterable<DataObject> added) {
    if (observers == null)
        return;

    Gee.ArrayList<string> paths = new Gee.ArrayList<string>();
    foreach (DataObject object in added)
        paths.add(source_path((MediaSource) object));
    observe("added\t%s\t%d".printf(collection, paths.size));
    foreach (string path in paths)
        observe("item\t%s".printf(path));
}

private void watch_observers(string path) {
    observers = FileStream.open(path, "w");
    if (observers == null) {
        warning("benchmark: unable to write %s", path);

        return;
    }

    batch_import.starting.connect(() => { observe("starting"); });
    batch_import.progress.connect((completed, total) => {
        observe("progress\t%s\t%s".printf(completed.to_string(), total.to_string()));
    });
    batch_import.import_job_failed.connect((result) => {
        observe("failed\t%s\t%s\t%s".printf(relative_path(result.src_identifier) ?? "(none)",
            relative_path(result.file != null ? result.file.get_path() : null) ?? "(none)",
            result.result.to_string()));
    });
    batch_import.fatal_error.connect((result, message) => {
        observe("fatal\t%s".printf(result.to_string()));
    });
    LibraryPhoto.global.items_added.connect((added) => { observe_added("photos", added); });
    Video.global.items_added.connect((added) => { observe_added("videos", added); });
}

// At import_complete: how many sources it reports imported, and how many of them are in their collection
private void observe_complete(ImportManifest manifest) {
    if (observers == null)
        return;

    int in_collection = 0;
    foreach (MediaSource source in manifest.imported) {
        bool is_photo = source is LibraryPhoto;
        if ((is_photo && LibraryPhoto.global.contains(source)) || (!is_photo && Video.global.contains(source)))
            in_collection++;
    }
    observe("complete\t%d\t%d".printf(manifest.imported.size, in_collection));
    observers.flush();
}

// The frames of the library window, from before-paint to after-paint (the phases of Gdk.FrameClock: the
// update, the layout and the paint), as MAIN_GTK_FRAME
private BenchCounters.Scope? frame_scope = null;

private void time_frames(Gtk.Widget window) {
    Gdk.FrameClock? clock = window.get_frame_clock();
    if (clock == null) {
        warning("benchmark: the library window has no frame clock");

        return;
    }

    clock.before_paint.connect(() => {
        frame_scope = null;
        frame_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_GTK_FRAME); frame_scope.start();
    });
    clock.after_paint.connect(() => { frame_scope = null; });
}

private void on_imported(MediaSource source, Gdk.Pixbuf pixbuf, int to_follow) {
    if (first_imported_us < 0)
        first_imported_us = BenchCounters.now_us();
    imported_signals++;
    observe("imported\t%s\t%d".printf(source_path(source), to_follow));
}

private void on_import_complete(ImportManifest manifest, BatchImportRoll import_roll) {
    end_us = BenchCounters.now_us();
    poll_end_us = BenchCounters.main_loop_poll_us();
    outside_probes_json = BenchCounters.main_loop_outside_probes_json();
    main_cpu_end = get_main_thread_cpu_time();
    lag_current = lag_settle;
    at_completion = new BenchCounters.Snapshot();
    DatabaseTable.bench_stop_sql_counts();
    proc_io_end = read_proc_io();
    get_cpu_times(out cpu_user_end, out cpu_sys_end);
    rss_peak_kb = peak_rss_kb();
    result_manifest = manifest;
    observe_complete(manifest);

    // SHOTWELL_BENCHMARK_SET_DEVELOPER=DEVELOPER: once the import is complete, the developer of each RAW photo is
    // changed to DEVELOPER, as the user's command does; the settle time is for the thumbnails that this makes again
    string? set_developer = Environment.get_variable("SHOTWELL_BENCHMARK_SET_DEVELOPER");
    if (set_developer != null && set_developer != "")
        set_developer_of_imported(manifest, RawDeveloper.from_string(set_developer));

    // SHOTWELL_BENCHMARK_EDIT_AFTER_MS=MS: MS after the import is complete, as another program would, the master
    // file of the last imported photo is deleted, the one's before it has bytes appended, and the one's before that
    // has its time changed (the last photos are written while the library monitor runs); the result's external_edits
    // says what the library knows of each at the end
    string? edit_after = Environment.get_variable("SHOTWELL_BENCHMARK_EDIT_AFTER_MS");
    if (edit_after != null && edit_after != "") {
        edited = new Gee.ArrayList<LibraryPhoto>();
        for (int i = manifest.imported.size - 1; i >= 0 && edited.size < EDITS.length; i--) {
            LibraryPhoto? photo = manifest.imported[i] as LibraryPhoto;
            if (photo != null)
                edited.add(photo);
        }
        Timeout.add((uint) int.parse(edit_after), () => {
            edit_as_another_program();

            return false;
        });
    }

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

private void edit_as_another_program() {
    for (int i = 0; i < edited.size; i++) {
        File master = edited[i].get_master_file();
        try {
            if (EDITS[i] == "deleted") {
                master.delete(null);
            } else if (EDITS[i] == "appended") {
                FileOutputStream stream = master.append_to(FileCreateFlags.NONE, null);
                stream.write(new uint8[1000]);
                stream.close(null);
            } else {
                master.set_attribute_uint64(FileAttribute.TIME_MODIFIED, 1600000000, FileQueryInfoFlags.NONE, null);
            }
        } catch (Error err) {
            printerr("benchmark: could not edit %s: %s\n", master.get_path(), err.message);
        }
    }
    printerr("benchmark: edited %d imported files as another program\n", edited.size);
}

// What the library knows of each photo that edit_as_another_program() edited, against its file on the disk
private string external_edits_json() {
    if (edited == null)
        return "[]";
    
    StringBuilder json = new StringBuilder("[");
    for (int i = 0; i < edited.size; i++) {
        LibraryPhoto photo = edited[i];
        File master = photo.get_master_file();
        int64 disk_size = -1, disk_time = -1;
        try {
            FileInfo info = master.query_info("standard::size,time::modified", FileQueryInfoFlags.NONE, null);
            disk_size = info.get_size();
            disk_time = info.get_modification_date_time().to_unix();
        } catch (Error err) {
            // a deleted file has no size and no time: -1
        }
        DateTime? library_time = photo.get_timestamp();
        json.append_printf("%s{ \"edit\": \"%s\", \"offline\": %s, \"library_size\": %s, \"disk_size\": %s, "
            + "\"library_time\": %s, \"disk_time\": %s }", i > 0 ? ", " : "", EDITS[i],
            photo.is_offline() ? "true" : "false", photo.get_master_filesize().to_string(), disk_size.to_string(),
            (library_time != null ? library_time.to_unix() : -1).to_string(), disk_time.to_string());
    }
    json.append("]");

    return json.str;
}

// SetRawDeveloperCommand, on each RAW photo that was imported
private void set_developer_of_imported(ImportManifest manifest, RawDeveloper developer) {
    Gee.ArrayList<DataView> views = new Gee.ArrayList<DataView>();
    foreach (MediaSource source in manifest.imported) {
        Photo? photo = source as Photo;
        if (photo != null && photo.get_master_file_format() == PhotoFileFormat.RAW)
            views.add(new DataView(photo));
    }

    SetRawDeveloperCommand command = new SetRawDeveloperCommand(views, developer);
    foreach (DataView view in views)
        command.execute_on_source(view.get_source());
    printerr("benchmark: set the developer of %d RAW photos to %s\n", views.size, developer.to_string());
}

// The photos of the library after the import: how many are in the trash or offline, how many of the others have
// their master file, and in the library's directory, and the files in that directory
private string library_state_json() {
    File library_dir = AppDirs.get_import_dir();
    int photos = 0, exists = 0, in_library = 0;
    Gee.ArrayList<string> missing = new Gee.ArrayList<string>();
    foreach (DataObject object in LibraryPhoto.global.get_all()) {
        LibraryPhoto photo = (LibraryPhoto) object;
        photos++;
        File master = photo.get_master_file();
        if (master.query_exists(null))
            exists++;
        else if (missing.size < 5)
            missing.add(master.get_path());
        if (master.has_prefix(library_dir))
            in_library++;
    }

    StringBuilder names = new StringBuilder();
    foreach (string path in missing)
        names.append_printf("%s%s", names.len > 0 ? ", " : "", escape(path));

    return ("{ \"photos\": %d, \"master_exists\": %d, \"master_in_library\": %d, \"trashed\": %d, "
        + "\"offline\": %d, \"library_files\": %d, \"library_files_before\": %d, \"files_deleted\": %d, "
        + "\"missing\": [%s] }").printf(photos, exists, in_library, LibraryPhoto.global.get_trashcan_count(),
        LibraryPhoto.global.get_offline_bin_contents().size, count_files(library_dir), library_files_before,
        files_deleted, names.str);
}

private int count_files(File dir) {
    int n = 0;
    try {
        FileEnumerator children = dir.enumerate_children("standard::name,standard::type",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        FileInfo? info;
        while ((info = children.next_file(null)) != null) {
            File child = dir.get_child(info.get_name());
            if (info.get_file_type() == FileType.DIRECTORY)
                n += count_files(child);
            else
                n++;
        }
    } catch (Error err) {
        printerr("benchmark: listing %s: %s\n", dir.get_path(), err.message);
    }

    return n;
}

private bool finish() {
    BenchCounters.Snapshot after_settle = new BenchCounters.Snapshot();
    int64 settle_end_us = BenchCounters.now_us();
    int64 settle_poll_us = BenchCounters.main_loop_poll_us() - poll_end_us;
    lag_current = null;
    // what was added to the collections after import_complete is in the record too
    observers = null;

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
    // the self times, which do not overlap
    int64 main_thread_us = 0;
    for (int i = 0; i < BenchCounters.Probe.COUNT; i++) {
        BenchCounters.Probe probe = (BenchCounters.Probe) i;
        if (probe.is_main_thread())
            main_thread_us += at_completion.self_us(probe);
    }
    // the main loop's time not waiting in poll(), from the start of the import to import_complete and
    // in the settle time: all its work, in the probes or not
    int64 busy_us = (end_us - start_us) - (poll_end_us - poll_start_us);
    int64 settle_busy_us = (settle_end_us - end_us) - settle_poll_us;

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
    json.append_printf("  \"tag_test\": %s,\n", tag_test_json ?? "null");
    json.append_printf("  \"first_imported_s\": %.6f,\n",
        first_imported_us >= 0 ? (first_imported_us - start_us) / 1e6 : -1.0);
    json.append_printf("  \"corpus_files\": %s,\n", corpus_files.to_string());
    json.append_printf("  \"corpus_bytes\": %s,\n", corpus_bytes.to_string());
    json.append_printf("  \"imported_files\": %s,\n", imported_files.to_string());
    json.append_printf("  \"associated_files\": %s,\n", associated_files.to_string());
    json.append_printf("  \"imported_bytes\": %s,\n", imported_bytes.to_string());
    json.append_printf("  \"imported_signals\": %s,\n", imported_signals.to_string());
    json.append_printf("  \"ordered_prepare_items\": %d,\n", batch_import.ordered_prepare_count);
    json.append_printf("  \"fatal_errors\": %d,\n", fatal_errors);
    json.append_printf("  \"large_files_streamed\": %d,\n", AtomicInt.get(ref LibraryImportStages.streamed_files));
    json.append_printf("  \"large_units_moved\": %d,\n", AtomicInt.get(ref LibraryImportStages.moved_units));
    json.append_printf("  \"stage_most\": { \"reading\": %d, \"working\": %d, \"unread_downloads\": %d, "
        + "\"bytes_mb\": %.1f, \"handed_over\": %d, \"not_reported\": %d, \"preview_mb\": %.1f },\n",
        AtomicInt.get(ref ImportStageCounts.most_reading), AtomicInt.get(ref ImportStageCounts.most_working),
        AtomicInt.get(ref ImportStageCounts.most_unread), AtomicInt.get(ref ImportStageCounts.most_kb) / 1024.0,
        ImportStageCounts.most_handed, ImportStageCounts.most_unreported, ImportStageCounts.most_preview_kb / 1024.0);
    json.append_printf("  \"events\": { \"made\": %d, \"day_tests\": %s, \"attached_singly\": %d, "
        + "\"attached_in_groups\": %d, \"no_event_entered\": %d, \"checked\": %d, \"edits\": %d },\n",
        EventCounts.made, EventCounts.day_tests.to_string(), EventCounts.attached_singly,
        EventCounts.attached_in_groups, EventCounts.no_event_entered, EventCounts.checked, EventCounts.edits);
    json.append_printf("  \"monitor_events\": %s,\n", MonitorCounts.to_json());
    json.append_printf("  \"sql\": %s,\n", SqlCounts.to_json(10));
    json.append_printf("  \"sql_pragmas\": \"%s\",\n", DatabaseTable.bench_pragmas ?? "");
    json.append_printf("  \"time_zone\": \"%s\",\n", Application.timezone.get_identifier());
    json.append_printf("  \"peak_rss_mb_before_import\": %.1f,\n", peak_rss_before_kb / 1024.0);
    json.append_printf("  \"progress_bytes\": { \"done\": %s, \"total\": %s },\n",
        batch_import.bench_completed_bytes.to_string(), batch_import.bench_total_bytes.to_string());
    json.append_printf("  \"results\": { \"success\": %d, \"failed\": %d, \"camera_failed\": %d, "
        + "\"write_failed\": %d, \"skipped_photos\": %d, \"skipped_files\": %d, \"aborted\": %d, "
        + "\"already_imported\": %d, \"corrupt_files\": %d },\n", manifest.success.size,
        manifest.failed.size, manifest.camera_failed.size, manifest.write_failed.size,
        manifest.skipped_photos.size, manifest.skipped_files.size, manifest.aborted.size,
        manifest.already_imported.size, manifest.corrupt_files.size);
    json.append_printf("  \"failures\": %d,\n", failures);
    json.append_printf("  \"per_file\": %s,\n", per_file_json(manifest));
    if (Environment.get_variable("SHOTWELL_BENCHMARK_REIMPORT") == "1")
        json.append_printf("  \"library_state\": %s,\n", library_state_json());
        json.append_printf("  \"external_edits\": %s,\n", external_edits_json());
    json.append_printf("  \"ok\": %s,\n", exit_status == 0 ? "true" : "false");
    json.append_printf("  \"throughput_mb_s\": %.3f,\n", wall > 0 ? corpus_bytes / wall / 1e6 : 0.0);
    json.append_printf("  \"main_thread_callbacks_s\": %.6f,\n", main_thread_us / 1e6);
    json.append_printf("  \"main_thread_busy_fraction\": %.4f,\n",
        wall > 0 ? main_thread_us / 1e6 / wall : 0.0);
    json.append_printf("  \"main_loop_busy_s\": %.6f,\n", busy_us / 1e6);
    json.append_printf("  \"main_loop_busy_after_completion_s\": %.6f,\n", settle_busy_us / 1e6);
    json.append_printf("  \"main_loop_outside_probes\": %s,\n", outside_probes_json);
    // the main thread's time from the start of the import to the main loop's first poll: what start() does
    int64 first_poll_us = BenchCounters.main_loop_first_poll_us();
    json.append_printf("  \"main_loop_before_first_poll_s\": %.6f,\n",
        first_poll_us >= 0 ? (first_poll_us - start_us) / 1e6 : -1.0);
    json.append_printf("  \"main_thread_cpu_s\": %.3f,\n", main_cpu_end - main_cpu_start);
    json.append_printf("  \"main_loop_lag\": %s,\n", lag_import.to_json());
    json.append_printf("  \"main_loop_lag_after_completion\": %s,\n", lag_settle.to_json());
    json.append_printf("  \"process_cpu_s\": { \"user\": %.3f, \"system\": %.3f },\n",
        cpu_user_end - cpu_user_start, cpu_sys_end - cpu_sys_start);
    json.append_printf("  \"peak_rss_mb\": %.1f,\n", rss_peak_kb / 1024.0);
    json.append_printf("  \"index\": { \"entries\": %d, \"read_s\": %.6f, \"rss_growth_mb\": %.1f },\n",
        BenchCounters.index_entries, BenchCounters.index_read_us / 1e6, BenchCounters.index_rss_growth_kb / 1024.0);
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
