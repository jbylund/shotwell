/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Counters and stage timers for the import benchmark.
//
// This file is only compiled when Shotwell is configured with -Dbenchmark=true. All hooks in
// the rest of the code are single-line calls into this namespace, wrapped in #if BENCHMARK, so
// that a normal build is unchanged.
//
// Every entry point is safe to call from any thread.
namespace BenchCounters {

// Each probe has a call count, a byte count, the time spent inside it (summed over all threads),
// the longest single call, and the time span during which it was active. A probe of the main thread
// (is_main_thread()) also has its self time: its time less that of the main-thread probes that ran inside
// it, so that the self times of the main thread do not overlap and add up to its time in the probes.
public enum Probe {
    // libraw (GRaw.Processor)
    LIBRAW_OPEN,
    LIBRAW_UNPACK,              // the first half of every full raw decode
    LIBRAW_PROCESS,             // demosaic, the second half of every full raw decode
    LIBRAW_UNPACK_THUMB,        // embedded thumbnail extraction through libraw
    // RawReader entry points
    RAW_UNSCALED_READ,
    RAW_SCALED_READ,
    // glycin
    GLYCIN_DECODE_LIBRARY,      // GlycinReader.unscaled_read (a full decode) of a library file
    GLYCIN_DECODE_SOURCE,       // ... of a file below the import source directory
    GLYCIN_DECODE_OTHER,        // ... of any other file, mostly cached thumbnails for the UI
    GLYCIN_SNIFF,               // GlycinSniffer.sniff: a full decode on master
    GLYCIN_ENCODE_JPEG,         // JfifWriter's encode by libjpeg (the name is from when glycin encoded JPEG files too)
    GLYCIN_ENCODE_OTHER,        // GlycinWriter.do_write*, any format but JPEG
    // exiv2 (PhotoMetadata)
    EXIV2_READ_FILE,
    EXIV2_READ_BUFFER,
    EXIV2_WRITE_FILE,
    EXIV2_PREVIEW_EXTRACT,      // embedded preview extraction through exiv2
    // whole-file IO
    MD5_SOURCE,                 // md5_file() on a file below the import source directory
    MD5_LIBRARY,                // md5_file() on a file below the library directory
    MD5_OTHER,                  // md5_file() anywhere else
    LIBRARY_COPY,               // the copy in LibraryFiles.duplicate()
    // BatchImport callbacks on the main thread
    MAIN_PROCESS_PREPARED_FILE, // one outcome of the pipeline: ImportCommit.commit()
    MAIN_IMPORT_FILES_COMPLETED,
    MAIN_THUMBNAIL_WRITER_COMPLETED,
    MAIN_FLUSH_READY_SOURCES,   // the photos that are ready go into the collections, in one transaction
    MAIN_DISPLAY_IMPORTED_TIMER, // one tick of the timer that hands the photos over
    MAIN_PIPELINE_DELIVERY,     // one tick of ImportPipeline.deliver() on the main loop
    MAIN_LISTED,                // the listing's end: BatchImport.on_work_sniffed_out(), which starts the pipeline
    MAIN_IMPORTED_SIGNAL,       // one emission of BatchImport.imported, with its handlers
    MAIN_FLUSH_IMPORT_MANY,     // in a flush: import_many() of the photos and the videos
    MAIN_FLUSH_COMPLETE_JOBS,   // in a flush: BatchImportJob.complete() of each source
    MAIN_FLUSH_EVENTS,          // in a flush: Event.generate_many_events()
    MAIN_FLUSH_COMMIT,          // in a flush: the thaw and the commit of the transaction, with the notifications
    MAIN_GTK_FRAME,             // one frame of the library window: its update, layout and paint (BenchmarkImport)
    MAIN_MONITOR_FILE_EVENT,    // DirectoryMonitor: a file monitor's event, or the file's info for it
    MAIN_MONITOR_UPDATES,       // MediaMonitor.on_flush_pending_updates()
    // BatchImport worker stages
    WORKER_PREPARE_FILES_JOB,   // the single feeder job, for the whole batch
    WORKER_PREPARE_FILE,        // one file inside the feeder job
    WORKER_PREPARED_FILE_IMPORT,
    WORKER_THUMBNAIL_WRITER,
    WORKER_FEEDER_NOTIFY_WAIT,  // PrepareFilesJob waiting in notify() until the main thread took a cluster
    // thumbnails made outside the import pipeline
    LIBRARY_PHOTO_GENERATE_THUMBNAILS, // LibraryPhoto.generate_thumbnails(), on the main thread
    THUMBNAIL_IMPORT_FROM_SOURCE,      // ThumbnailCache.import_from_source(), any thread
    // files that the main thread reads to develop a RAW file or to read a development
    MAIN_RAW_DEVELOPMENT_READ, // hit_on_main_thread() in the RAW development code

    COUNT;

    public string to_key() {
        return ((EnumClass) typeof(Probe).class_ref()).get_value(this).value_nick.replace("-", "_");
    }

    public bool is_main_thread() {
        return this >= MAIN_PROCESS_PREPARED_FILE && this <= MAIN_MONITOR_UPDATES;
    }
}

private struct Slot {
    public int64 count;
    public int64 bytes;
    public int64 total_us;
    public int64 self_us;
    public int64 max_us;
    public int64 first_start_us;
    public int64 last_end_us;
}

private Mutex mutex;
private Slot[]? slots = null;
private int64 origin_us = 0;
private File? source_dir = null;
private File? library_dir = null;

// Must be called on the main thread before any worker thread starts.
public void init() {
    if (slots != null)
        return;

    slots = new Slot[Probe.COUNT];
    open_child_us = new int64[64];
    origin_us = get_monotonic_time();
}

// Sets the directories that md5_file() reads are attributed to. Call before the import starts.
public void set_directories(File source, File library) {
    source_dir = source;
    library_dir = library;
}

// The index of the library's contents that the last import read (LibraryImportView): its entries, the time to
// read it, and the growth of the resident memory while it was read
public int index_entries = 0;
public int64 index_read_us = 0;
public int64 index_rss_growth_kb = 0;

// The resident memory now (VmRSS), 0 when it is not known
public int64 rss_kb() {
    try {
        string contents;
        FileUtils.get_contents("/proc/self/status", out contents);
        foreach (string line in contents.split("\n")) {
            if (line.has_prefix("VmRSS:"))
                return int64.parse(line.substring(6).strip().split(" ")[0]);
        }
    } catch (Error err) {
        // not on Linux
    }

    return 0;
}

public int64 now_us() {
    return get_monotonic_time() - origin_us;
}

// The main-thread probes that are open, the innermost last: the time of the probes that ran inside each
private int64[] open_child_us;
private int open_depth = 0;

// The main loop's time waiting in poll(), when time_main_loop_polls() was called
private PollFunc? default_poll = null;
private int64 poll_us = 0;
private int64 poll_count = 0;
private int64 first_poll_us = -1;
// Each iteration of the main loop, from the end of one poll() to the start of the next: its time in the
// outermost main-thread probes, and the time outside them
private int64 last_poll_end_us = -1;
private int64 probes_us = 0;
private int64 probes_at_last_poll_us = 0;
private int64 outside_probes_us = 0;
private int64 bare_iterations = 0;
private int64 bare_iterations_us = 0;
private int64 bare_iteration_max_us = 0;
private int64 bare_iteration_max_end_us = 0;
private int64 bare_iterations_over_5ms = 0;
private int64 bare_iterations_over_5ms_us = 0;

private int timed_poll(PollFD[] fds, int timeout) {
    int64 start = get_monotonic_time();
    if (first_poll_us < 0)
        first_poll_us = start - origin_us;
    if (last_poll_end_us >= 0) {
        int64 busy = start - last_poll_end_us;
        int64 in_probes = probes_us - probes_at_last_poll_us;
        outside_probes_us += int64.max(0, busy - in_probes);
        if (in_probes == 0) {
            bare_iterations++;
            bare_iterations_us += busy;
            if (busy > bare_iteration_max_us) {
                bare_iteration_max_us = busy;
                bare_iteration_max_end_us = start - origin_us;
            }
            if (busy > 5000) {
                bare_iterations_over_5ms++;
                bare_iterations_over_5ms_us += busy;
            }
        }
    }
    int ready = default_poll(fds, timeout);
    last_poll_end_us = get_monotonic_time();
    probes_at_last_poll_us = probes_us;
    poll_us += last_poll_end_us - start;
    poll_count++;

    return ready;
}

// Times every poll() of the default main context from now on. Call it on the main thread.
public void time_main_loop_polls() {
    MainContext context = MainContext.default();
    default_poll = context.get_poll_func();
    context.set_poll_func(timed_poll);
}

// The iterations of the main loop since time_main_loop_polls(), each of which has one poll(); on the main
// thread. What two callbacks do with the same count, they do in one iteration.
public int64 main_loop_polls() {
    return poll_count;
}

// Since time_main_loop_polls(), as JSON: the main loop's iterations, its time outside the main-thread probes, and the iterations
// that ran no probe (their number, their time, the longest and when it ended, and those over 5 ms)
public string main_loop_outside_probes_json() {
    return ("{ \"iterations\": %s, \"outside_probes_s\": %.6f, \"bare_iterations\": %s, \"bare_iterations_s\": %.6f, "
        + "\"bare_iteration_max_s\": %.6f, \"bare_iteration_max_end_s\": %.6f, \"bare_iterations_over_5ms\": %s, "
        + "\"bare_iterations_over_5ms_s\": %.6f }").printf(poll_count.to_string(), outside_probes_us / 1e6, bare_iterations.to_string(),
        bare_iterations_us / 1e6, bare_iteration_max_us / 1e6, bare_iteration_max_end_us / 1e6,
        bare_iterations_over_5ms.to_string(), bare_iterations_over_5ms_us / 1e6);
}

// When the main loop first polled after time_main_loop_polls(), as now_us() gives it, or -1
public int64 main_loop_first_poll_us() {
    return first_poll_us;
}

// The time the main loop has waited in poll() since time_main_loop_polls(); on the main thread
public int64 main_loop_poll_us() {
    return poll_us;
}

private void record(Probe probe, int64 start_us, int64 end_us, int64 bytes, int64 self_us) {
    if (slots == null)
        return;

    int64 elapsed = end_us - start_us;

    mutex.lock();
    if (slots[probe].count == 0 || start_us < slots[probe].first_start_us)
        slots[probe].first_start_us = start_us;
    if (end_us > slots[probe].last_end_us)
        slots[probe].last_end_us = end_us;
    slots[probe].count++;
    slots[probe].bytes += bytes;
    slots[probe].total_us += elapsed;
    slots[probe].self_us += self_us;
    if (elapsed > slots[probe].max_us)
        slots[probe].max_us = elapsed;
    mutex.unlock();
}

// Records a call that started at start_us (from now_us()) and ends now. For blocks that a Scope
// cannot wrap.
public void add_since(Probe probe, int64 start_us) {
    int64 end_us = now_us();
    record(probe, start_us, end_us, 0, end_us - start_us);
}

// Counts one event that has no duration.
public void hit(Probe probe) {
    int64 now = now_us();
    record(probe, now, now, 0, 0);
}

// Counts one event if it happens on the main thread (the thread that runs the main loop)
public void hit_on_main_thread(Probe probe) {
    if (MainContext.default().is_owner())
        hit(probe);
}

private int64 file_size(File file) {
    try {
        return file.query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size();
    } catch (Error err) {
        return 0;
    }
}

private Probe location_probe(File file, Probe library, Probe source, Probe other) {
    if (library_dir != null && file.has_prefix(library_dir))
        return library;
    if (source_dir != null && file.has_prefix(source_dir))
        return source;

    return other;
}

// Times a block. Declare it as a local variable at the start of the block and start it on the
// same line; the time is recorded when the variable goes out of scope:
//
//     var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.WORKER_THUMBNAIL_WRITER); bench_scope.start();
//
// (The start() call also keeps valac from warning that the variable is never used.)
[Compact (opaque = true)]
public class Scope {
    private Probe probe;
    private int64 start_us;
    private int64 bytes;
    // for a probe of the main thread, its place in open_child_us once it started
    private int depth = -1;

    public Scope(Probe probe) {
        this.probe = probe;
        bytes = 0;
        start_us = now_us();
    }

    // Also records the size of the file as bytes read (or copied).
    public Scope.file(Probe probe, File file) {
        this.probe = probe;
        bytes = file_size(file);
        start_us = now_us();
    }

    // An md5_file() call. The probe depends on where the file is.
    public Scope.md5(File file) {
        probe = location_probe(file, Probe.MD5_LIBRARY, Probe.MD5_SOURCE, Probe.MD5_OTHER);
        bytes = file_size(file);
        start_us = now_us();
    }

    // A full glycin decode. The probe depends on where the file is.
    public Scope.glycin_decode(File file) {
        probe = location_probe(file, Probe.GLYCIN_DECODE_LIBRARY, Probe.GLYCIN_DECODE_SOURCE,
            Probe.GLYCIN_DECODE_OTHER);
        bytes = 0;
        start_us = now_us();
    }

    // A glycin encode.
    public Scope.encode(bool is_jpeg) {
        probe = is_jpeg ? Probe.GLYCIN_ENCODE_JPEG : Probe.GLYCIN_ENCODE_OTHER;
        bytes = 0;
        start_us = now_us();
    }

    // Restarts the clock, so that the stat() done by the file constructors is not counted.
    public void start() {
        if (probe.is_main_thread() && depth < 0 && slots != null && open_depth < open_child_us.length) {
            depth = open_depth++;
            open_child_us[depth] = 0;
        }
        start_us = now_us();
    }

    ~Scope() {
        int64 end_us = now_us();
        int64 elapsed = end_us - start_us;
        int64 self_us = elapsed;
        if (depth >= 0) {
            self_us -= open_child_us[depth];
            open_depth = depth;
            if (depth > 0)
                open_child_us[depth - 1] += elapsed;
            else
                probes_us += elapsed;
        }
        record(probe, start_us, end_us, bytes, self_us);
    }
}

// Returns a copy of all slots, for a report.
private Slot[] snapshot() {
    Slot[] copy = new Slot[Probe.COUNT];
    if (slots == null)
        return copy;

    mutex.lock();
    for (int i = 0; i < Probe.COUNT; i++)
        copy[i] = slots[i];
    mutex.unlock();

    return copy;
}

public class Snapshot {
    internal Slot[] slots;

    public Snapshot() {
        slots = snapshot();
    }

    public int64 count(Probe probe) {
        return slots[probe].count;
    }

    public int64 bytes(Probe probe) {
        return slots[probe].bytes;
    }

    public int64 total_us(Probe probe) {
        return slots[probe].total_us;
    }

    public int64 self_us(Probe probe) {
        return slots[probe].self_us;
    }

    // The counts and times in this snapshot minus the ones in an earlier snapshot.
    public string to_json(Snapshot? since, string indent) {
        StringBuilder builder = new StringBuilder("{\n");
        for (int i = 0; i < Probe.COUNT; i++) {
            Slot slot = slots[i];
            if (since != null) {
                slot.count -= since.slots[i].count;
                slot.bytes -= since.slots[i].bytes;
                slot.total_us -= since.slots[i].total_us;
                slot.self_us -= since.slots[i].self_us;
            }

            int64 active_us = slot.count > 0 ? slot.last_end_us - slot.first_start_us : 0;
            builder.append_printf("%s  \"%s\": { \"count\": %s, \"bytes\": %s, \"total_s\": %.6f, "
                + "\"self_s\": %.6f, \"max_s\": %.6f, \"first_start_s\": %.6f, \"active_s\": %.6f }%s\n", indent,
                ((Probe) i).to_key(), slot.count.to_string(), slot.bytes.to_string(),
                slot.total_us / 1e6, slot.self_us / 1e6, slot.max_us / 1e6, slot.first_start_us / 1e6, active_us / 1e6,
                (i < Probe.COUNT - 1) ? "," : "");
        }
        builder.append_printf("%s}", indent);

        return builder.str;
    }
}

}

// The commits on the database connection and the statements it ran, from DatabaseTable.bench_start_sql_counts() to
// bench_stop_sql_counts(): how many statements ran, how many of them were prepared for that run, how many ran on a
// thread that is not the main one, and for each SQL text its runs and prepares. Any thread.
public class SqlCounts {
    public static int commits = 0;
    
    private class Text {
        public int runs = 0;
        public int prepared = 0;
    }
    
    private static Mutex mutex = Mutex();
    private static void* main_thread = null;
    private static int runs = 0;
    private static int prepared = 0;
    private static int off_main_thread = 0;
    private static Gee.HashMap<string, Text>? texts = null;
    
    // On the main thread
    public static void start() {
        mutex.lock();
        main_thread = (void*) Thread.self<void*>();
        commits = 0;
        runs = 0;
        prepared = 0;
        off_main_thread = 0;
        texts = new Gee.HashMap<string, Text>();
        mutex.unlock();
    }
    
    public static void ran(string sql, bool fresh) {
        mutex.lock();
        runs++;
        if (fresh)
            prepared++;
        if ((void*) Thread.self<void*>() != main_thread)
            off_main_thread++;
        Text? text = texts.get(sql);
        if (text == null) {
            text = new Text();
            texts.set(sql, text);
        }
        text.runs++;
        if (fresh)
            text.prepared++;
        mutex.unlock();
    }
    
    // The counts as a JSON object, with the `top` SQL texts that were prepared most
    public static string to_json(int top) {
        mutex.lock();
        Gee.ArrayList<Gee.Map.Entry<string, Text>> entries = new Gee.ArrayList<Gee.Map.Entry<string, Text>>();
        entries.add_all(texts.entries);
        entries.sort((a, b) => (b.value.prepared != a.value.prepared) ? b.value.prepared - a.value.prepared
            : b.value.runs - a.value.runs);
        StringBuilder builder = new StringBuilder();
        builder.append_printf("{ \"commits\": %d, \"runs\": %d, \"prepared\": %d, \"off_main_thread\": %d, \"texts\": %d, "
            + "\"top\": [", AtomicInt.get(ref commits), runs, prepared, off_main_thread, texts.size);
        for (int i = 0; i < entries.size && i < top; i++) {
            string sql = entries[i].key.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ")
                .replace("\t", " ");
            if (sql.length > 160)
                sql = sql.substring(0, 160);
            builder.append_printf("%s{ \"prepared\": %d, \"runs\": %d, \"sql\": \"%s\" }", (i > 0) ? ", " : "",
                entries[i].value.prepared, entries[i].value.runs, sql);
        }
        builder.append("] }");
        mutex.unlock();
        
        return builder.str;
    }
}
