// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// Times what a user does with tags on 10,000 photos (SHOTWELL_BENCHMARK_TAGTEST=2): for each, the milliseconds of the call
// and until the main loop is idle again.
private string time_tag_op(string name, Gee.ArrayList<string> lines, VoidFunc fn) {
    BenchCounters.SignalCounts.take();
    int64 t0 = get_monotonic_time();
    fn();
    int64 t1 = get_monotonic_time();
    bool done = false;
    Idle.add_full(Priority.LOW, () => { done = true; return false; });
    while (!done)
        MainContext.default().iteration(true);
    int64 t2 = get_monotonic_time();
    lines.add("\"%s\": [%.1f, %.1f]".printf(name, (t1 - t0) / 1000.0, (t2 - t0) / 1000.0));
    stderr.printf("SIGCOUNT %s\n%s", name, BenchCounters.SignalCounts.take());

    return name;
}

public delegate void VoidFunc();

private bool library_discovery_done = false;
private int64 library_discovery_done_at = 0;
private int64 library_discovery_watch_at = 0;

private void on_library_discovery_completed() {
    library_discovery_done = true;
    library_discovery_done_at = get_monotonic_time();
}

private void watch_monitor(LibraryMonitor monitor) {
    monitor.discovery_completed.connect(on_library_discovery_completed);
}

// Called before the main loop starts: notes when the library monitor's first sweep of the library is done.
public void watch_discovery() {
    library_discovery_watch_at = get_monotonic_time();
    LibraryMonitorPool pool = LibraryMonitorPool.get_instance();
    LibraryMonitor? monitor = pool.get_monitor();
    if (monitor != null)
        watch_monitor(monitor);
    pool.monitor_installed.connect(watch_monitor);
}


public string run_tag_timing() {
    Gee.ArrayList<string> lines = new Gee.ArrayList<string>();
    if (Environment.get_variable("SHOTWELL_BENCHMARK_WAIT_DISCOVERY") == "1") {
        int64 wait_from = get_monotonic_time();
        while (!library_discovery_done && get_monotonic_time() - wait_from < 300 * 1000000)
            MainContext.default().iteration(true);
        lines.add("\"discovery wait ms\": [%.0f, %.0f]".printf((get_monotonic_time() - wait_from) / 1000.0,
            library_discovery_done ? (library_discovery_done_at - library_discovery_watch_at) / 1000.0 : -1.0));
    }
    CommandManager manager = AppWindow.get_command_manager();
    int limit = int.parse(Environment.get_variable("SHOTWELL_BENCHMARK_TAGN") ?? "10000");
    Gee.ArrayList<MediaSource> ten_k = new Gee.ArrayList<MediaSource>();
    // the photos: the first ones, or every stride-th one (SHOTWELL_BENCHMARK_TAGSTRIDE) over the whole library
    int stride = int.parse(Environment.get_variable("SHOTWELL_BENCHMARK_TAGSTRIDE") ?? "1");
    int seen = 0;
    foreach (DataObject object in LibraryPhoto.global.get_all()) {
        LibraryPhoto photo = (LibraryPhoto) object;
        if (!photo.is_trashed() && (seen++ % stride) == 0)
            ten_k.add(photo);
        if (ten_k.size == limit)
            break;
    }
    time_tag_op("tag 10k", lines, () => { manager.execute(new AddTagsCommand({ "/BenchTag/Level1/Level2" }, ten_k)); });
    Tag big = Tag.for_path("/BenchTag/Level1/Level2");
    time_tag_op("untag 10k", lines, () => { manager.execute(new TagUntagPhotosCommand(big, ten_k, ten_k.size, false)); });
    time_tag_op("undo untag 10k", lines, () => { manager.undo(); });
    time_tag_op("trash 10k", lines, () => { manager.execute(new TrashUntrashPhotosCommand(ten_k, true)); });
    time_tag_op("undo trash 10k", lines, () => { manager.undo(); });

    return "{ " + string.joinv(", ", lines.to_array()) + " }";
}
