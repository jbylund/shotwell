// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// Times what a user does with tags on 10,000 photos (SHOTWELL_BENCHMARK_TAGTEST=2): for each, the milliseconds of the call
// and until the main loop is idle again.
private string time_tag_op(string name, Gee.ArrayList<string> lines, VoidFunc fn) {
    int64 t0 = get_monotonic_time();
    fn();
    int64 t1 = get_monotonic_time();
    bool done = false;
    Idle.add_full(Priority.LOW, () => { done = true; return false; });
    while (!done)
        MainContext.default().iteration(true);
    int64 t2 = get_monotonic_time();
    lines.add("\"%s\": [%.1f, %.1f]".printf(name, (t1 - t0) / 1000.0, (t2 - t0) / 1000.0));

    return name;
}

public delegate void VoidFunc();

public string run_tag_timing() {
    Gee.ArrayList<string> lines = new Gee.ArrayList<string>();
    CommandManager manager = AppWindow.get_command_manager();
    int limit = int.parse(Environment.get_variable("SHOTWELL_BENCHMARK_TAGN") ?? "10000");
    Gee.ArrayList<MediaSource> ten_k = new Gee.ArrayList<MediaSource>();
    foreach (DataObject object in LibraryPhoto.global.get_all()) {
        LibraryPhoto photo = (LibraryPhoto) object;
        if (!photo.is_trashed())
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
