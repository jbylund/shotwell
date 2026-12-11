// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// Times what a user does with tags on 10,000 photos (SHOTWELL_BENCHMARK_TAGTEST=2): for each, the milliseconds of the call
// and until the main loop is idle again.
private double process_cpu_ms() {
    Posix.timespec now;
    Posix.clock_gettime(Posix.CLOCK_PROCESS_CPUTIME_ID, out now);
    
    return now.tv_sec * 1000.0 + now.tv_nsec / 1000000.0;
}

private double last_op_until_idle_ms = 0;

private string time_tag_op(string name, Gee.ArrayList<string> lines, VoidFunc fn) {
    double cpu0 = process_cpu_ms();
    int64 t0 = get_monotonic_time();
    fn();
    int64 t1 = get_monotonic_time();
    bool done = false;
    Idle.add_full(Priority.LOW, () => { done = true; return false; });
    while (!done)
        MainContext.default().iteration(true);
    int64 t2 = get_monotonic_time();
    lines.add("\"%s\": [%.1f, %.1f, %.1f]".printf(name, (t1 - t0) / 1000.0, (t2 - t0) / 1000.0, process_cpu_ms() - cpu0));
    last_op_until_idle_ms = (t2 - t0) / 1000.0;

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


// What the data structures cost when detach_many does nothing but the unavoidable: the pairs of tag and photo, the view of
// each pair found and marked, and the marked views removed from a collection that nobody listens to. Changes nothing.
private void time_detach_floor(Gee.ArrayList<string> lines, Gee.ArrayList<MediaSource> sources) {
    Gee.HashMap<Tag, Gee.ArrayList<MediaSource>> plan = new Gee.HashMap<Tag, Gee.ArrayList<MediaSource>>();
    int pairs = 0;
    int64 t0 = get_monotonic_time();
    foreach (MediaSource source in sources) {
        Gee.List<Tag>? tags = Tag.global.fetch_for_source(source);
        if (tags == null)
            continue;
        foreach (Tag tag in tags) {
            Gee.ArrayList<MediaSource>? list = plan.get(tag);
            if (list == null) {
                list = new Gee.ArrayList<MediaSource>();
                plan.set(tag, list);
            }
            list.add(source);
            pairs++;
        }
    }
    int64 t1 = get_monotonic_time();
    
    foreach (Gee.Map.Entry<Tag, Gee.ArrayList<MediaSource>> entry in plan.entries) {
        ViewCollection views = entry.key.benchmark_media_views();
        Marker marker = views.start_marking();
        foreach (MediaSource source in entry.value) {
            DataView? view = views.get_view_for_source(source);
            if (view != null)
                marker.mark(view);
        }
        views.act_on_marked(marker, (object, user) => { return true; });
    }
    int64 t2 = get_monotonic_time();
    
    // the removal alone, on collections built for it (the building is not timed)
    int64 removal = 0;
    foreach (Gee.Map.Entry<Tag, Gee.ArrayList<MediaSource>> entry in plan.entries) {
        ViewCollection scratch = new ViewCollection("floor");
        Gee.ArrayList<DataView> made = new Gee.ArrayList<DataView>();
        foreach (MediaSource source in entry.value)
            made.add(new ThumbnailView(source));
        scratch.add_many(made);
        int64 r0 = get_monotonic_time();
        Marker marker = scratch.start_marking();
        foreach (DataView view in made)
            marker.mark(view);
        scratch.remove_marked(marker);
        removal += get_monotonic_time() - r0;
    }
    lines.add("\"floor: %d pairs, %d tags; plan ms, find+mark ms, bare remove ms\": [%.1f, %.1f, %.1f]".printf(pairs,
        plan.size, (t1 - t0) / 1000.0, (t2 - t1) / 1000.0, removal / 1000.0));
}

private Gee.ArrayList<DataView> screen_views_of(Gee.Collection<MediaSource> sources) {
    Gee.ArrayList<DataView> views = new Gee.ArrayList<DataView>();
    foreach (MediaSource source in sources)
        views.add(new ThumbnailView(source));
    
    return views;
}

// How many photo-tag pairs there are, over all the tags.
private int tag_memberships() {
    int pairs = 0;
    foreach (DataObject object in Tag.global.get_all()) {
        Tag? tag = object as Tag;
        if (tag != null)
            pairs += tag.get_sources_count();
    }
    
    return pairs;
}

// The commands that the first screen does not run, each with its undo, in the order of how little they cost, and the
// run stops after the first that takes longer than SHOTWELL_BENCHMARK_OUTLIER_MS (default 6000), so that it is the one
// to look at. Counts before, with and after the undo are on the "checks" lines.
private bool outlier(Gee.ArrayList<string> lines, string name) {
    string? limit = Environment.get_variable("SHOTWELL_BENCHMARK_OUTLIER_MS");
    double max_ms = (limit != null) ? double.parse(limit) : 6000.0;
    if (last_op_until_idle_ms <= max_ms)
        return false;

    lines.add("\"stopped after\": \"%s\"".printf(name));

    return true;
}

private void run_commands_screen(Gee.ArrayList<string> lines, Gee.ArrayList<MediaSource> sources,
    Gee.ArrayList<DataView> views, Gee.ArrayList<DataView> event_views, Tag? biggest) {
    CommandManager manager = AppWindow.get_command_manager();

    // the event with the most of the photos, another event, a tag of about a thousand photos
    Gee.HashMap<Event, int> in_event = new Gee.HashMap<Event, int>();
    foreach (MediaSource source in sources) {
        Event? event = source.get_event();
        if (event != null)
            in_event.set(event, in_event.has_key(event) ? in_event.get(event) + 1 : 1);
    }
    Event? largest_event = null;
    foreach (Event event in in_event.keys) {
        if (largest_event == null || in_event.get(event) > in_event.get(largest_event))
            largest_event = event;
    }
    Event? other_event = null;
    foreach (Event event in in_event.keys) {
        if (event != largest_event) {
            other_event = event;

            break;
        }
    }
    Tag? mid_tag = null;
    Tag? other_tag = null;
    foreach (DataObject object in Tag.global.get_all()) {
        Tag candidate = (Tag) object;
        if (candidate == biggest || candidate.get_path().has_prefix("/BenchTag") || candidate.get_path().has_prefix("BenchTag"))
            continue;

        if (other_tag == null)
            other_tag = candidate;
        if (mid_tag == null || (candidate.get_sources_count() - 1000).abs() < (mid_tag.get_sources_count() - 1000).abs())
            mid_tag = candidate;
    }
    lines.add("\"commands screen: events of the photos, photos of the tag of about a thousand\": [%d, %d]".printf(
        in_event.size, (mid_tag != null) ? mid_tag.get_sources_count() : 0));

    // move the photos to another event
    if (other_event != null) {
        Event target = other_event;
        int before = target.get_media_count();
        time_tag_op("set event 10k", lines, () => { manager.execute(new SetEventCommand(views, target)); });
        int with_them = target.get_media_count();
        if (outlier(lines, "set event 10k"))
            return;
        time_tag_op("undo set event 10k", lines, () => { manager.undo(); });
        lines.add("\"set event checks: photos of the target event before, with, after undo\": [%d, %d, %d]".printf(
            before, with_them, target.get_media_count()));
        if (outlier(lines, "undo set event 10k"))
            return;
    }

    // title and comment of many photos
    time_tag_op("edit titles 10k", lines, () => { manager.execute(new EditMultipleTitlesCommand(sources, "Screen title")); });
    if (outlier(lines, "edit titles 10k"))
        return;
    time_tag_op("undo edit titles 10k", lines, () => { manager.undo(); });
    if (outlier(lines, "undo edit titles 10k"))
        return;
    time_tag_op("edit comments 10k", lines, () => { manager.execute(new EditMultipleCommentsCommand(sources, "Screen comment")); });
    if (outlier(lines, "edit comments 10k"))
        return;
    time_tag_op("undo edit comments 10k", lines, () => { manager.undo(); });
    if (outlier(lines, "undo edit comments 10k"))
        return;

    // the largest event
    if (largest_event != null) {
        Event victim = largest_event;
        time_tag_op("rename event", lines, () => { manager.execute(new RenameEventCommand(victim, "Screen event")); });
        time_tag_op("undo rename event", lines, () => { manager.undo(); });
        time_tag_op("edit event comment", lines, () => { manager.execute(new EditEventCommentCommand(victim, "Screen")); });
        time_tag_op("undo edit event comment", lines, () => { manager.undo(); });
        if (outlier(lines, "event"))
            return;

        MediaSource? key = null;
        foreach (MediaSource source in sources) {
            if (source.get_event() == victim) {
                key = source;

                break;
            }
        }
        if (key != null) {
            MediaSource new_key = key;
            time_tag_op("set key photo", lines, () => { manager.execute(new SetKeyPhotoCommand(victim, new_key)); });
            time_tag_op("undo set key photo", lines, () => { manager.undo(); });
        }
    }

    // a tag made of the photos, a tag of a thousand photos renamed and deleted, the biggest tag moved
    int pairs_before = tag_memberships();
    time_tag_op("add tags 10k (new tag)", lines, () => {
        manager.execute(new AddTagsCommand(new string[] { "/BenchTagCmd" }, sources));
    });
    int pairs_with = tag_memberships();
    if (outlier(lines, "add tags 10k (new tag)"))
        return;
    time_tag_op("undo add tags 10k", lines, () => { manager.undo(); });
    lines.add("\"add tags checks: photo-tag pairs before, with, after undo\": [%d, %d, %d]".printf(pairs_before, pairs_with,
        tag_memberships()));
    if (outlier(lines, "undo add tags 10k"))
        return;

    if (mid_tag != null) {
        Tag victim = mid_tag;
        time_tag_op("rename mid tag", lines, () => { manager.execute(new RenameTagCommand(victim, "ScreenMid")); });
        time_tag_op("undo rename mid tag", lines, () => { manager.undo(); });
        time_tag_op("delete mid tag", lines, () => { manager.execute(new DeleteTagCommand(victim)); });
        time_tag_op("undo delete mid tag", lines, () => { manager.undo(); });
        if (outlier(lines, "mid tag"))
            return;
    }
    if (biggest != null && other_tag != null) {
        Tag moved = biggest;
        string under = other_tag.get_path();
        int pairs_reparent_before = tag_memberships();
        int tags_before = Tag.global.get_count();
        time_tag_op("reparent biggest tag", lines, () => { manager.execute(new ReparentTagCommand(moved, under)); });
        int pairs_reparented = tag_memberships();
        int tags_reparented = Tag.global.get_count();
        if (outlier(lines, "reparent biggest tag"))
            return;
        time_tag_op("undo reparent biggest tag", lines, () => { manager.undo(); });
        lines.add("\"reparent checks: photo-tag pairs before, moved, after undo; tags before, moved, after undo\": [%d, %d, %d, %d, %d, %d]".printf(
            pairs_reparent_before, pairs_reparented, tag_memberships(), tags_before, tags_reparented, Tag.global.get_count()));
        if (outlier(lines, "undo reparent biggest tag"))
            return;
    }

    // transformations of the photos
    time_tag_op("rotate 10k", lines, () => {
        manager.execute(new RotateMultipleCommand(views, Rotation.CLOCKWISE, "Rotate", "", "Rotating", "Undoing Rotate"));
    });
    if (outlier(lines, "rotate 10k"))
        return;
    time_tag_op("undo rotate 10k", lines, () => { manager.undo(); });
    if (outlier(lines, "undo rotate 10k"))
        return;
    time_tag_op("revert 10k", lines, () => { manager.execute(new RevertMultipleCommand(views)); });
    if (outlier(lines, "revert 10k"))
        return;
    time_tag_op("undo revert 10k", lines, () => { manager.undo(); });
    if (outlier(lines, "undo revert 10k"))
        return;

    Gee.ArrayList<DataView> some = new Gee.ArrayList<DataView>();
    foreach (DataView view in views) {
        some.add(view);
        if (some.size == 1000)
            break;
    }
    time_tag_op("enhance 1k", lines, () => { manager.execute(new EnhanceMultipleCommand(some)); });
    if (outlier(lines, "enhance 1k"))
        return;
    time_tag_op("undo enhance 1k", lines, () => { manager.undo(); });
}

// More of what a user does on a large library (SHOTWELL_BENCHMARK_TAGSCREEN=1), each with its undo, on the photos of the
// tag operations: for finding what costs more as the library grows.
private void run_ops_screen(Gee.ArrayList<string> lines, Gee.ArrayList<MediaSource> sources) {
    CommandManager manager = AppWindow.get_command_manager();
    Gee.ArrayList<DataView> views = screen_views_of(sources);
    
    // the events the photos are in, and the tag that holds the most photos
    Gee.ArrayList<DataView> event_views = new Gee.ArrayList<DataView>();
    Gee.HashSet<Event> seen_events = new Gee.HashSet<Event>();
    foreach (MediaSource source in sources) {
        Event? event = source.get_event();
        if (event != null && seen_events.add(event))
            event_views.add(new EventView(event));
    }
    Tag? biggest = null;
    foreach (DataObject object in Tag.global.get_all()) {
        Tag candidate = (Tag) object;
        if (candidate.get_path().has_prefix("/BenchTag") || candidate.get_path().has_prefix("BenchTag"))
            continue;
        if (biggest == null || candidate.get_sources_count() > biggest.get_sources_count())
            biggest = candidate;
    }
    lines.add("\"screen: photos, events of them, photos in the biggest tag\": [%d, %d, %d]".printf(sources.size,
        event_views.size, (biggest != null) ? biggest.get_sources_count() : 0));
    
    string screen_mode = Environment.get_variable("SHOTWELL_BENCHMARK_TAGSCREEN");
    if (screen_mode != null && screen_mode.has_prefix("merge+")) {
        // one of the other operations, with its undo, before the merge
        string before_it = screen_mode.substring(6);
        if (before_it == "rate") {
            manager.execute(new SetRatingCommand(views, Rating.FIVE));
        } else if (before_it == "flag") {
            manager.execute(new FlagUnflagCommand(sources, true));
        } else if (before_it == "date") {
            manager.execute(new AdjustDateTimePhotosCommand(views, 3600, true, false));
        } else if (before_it == "newevent") {
            manager.execute(new NewEventCommand(views));
        }
        manager.undo();
        screen_mode = "merge";
        
        // the events the photos are in now
        event_views.clear();
        seen_events.clear();
        foreach (MediaSource source in sources) {
            Event? event = source.get_event();
            if (event != null && seen_events.add(event))
                event_views.add(new EventView(event));
        }
    }
    if (screen_mode == "merge") {
        if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGPAGE") == "library") {
            time_tag_op("switch to the library page", lines, () => { LibraryWindow.get_app().switch_to_library_page(); });
        }
        Page? page = LibraryWindow.get_app().get_current_page();
        lines.add("\"page before merge\": \"%s\"".printf((page != null) ? page.get_page_name() : "none"));
        // each photo's event, and the number of photos in each event, before and after
        Gee.HashMap<MediaSource, Event?> events_before = new Gee.HashMap<MediaSource, Event?>();
        foreach (MediaSource source in sources)
            events_before.set(source, source.get_event());
        int events_in_library = 0;
        foreach (DataObject object in Event.global.get_all())
            events_in_library++;
        Event? master = (event_views.size > 0) ? (Event) event_views.get(0).get_source() : null;
        int master_before = (master != null) ? master.get_media_count() : 0;
        time_tag_op("merge events", lines, () => { manager.execute(new MergeEventsCommand(event_views)); });
        int in_master = 0;
        int events_after = 0;
        foreach (DataObject object in Event.global.get_all())
            events_after++;
        foreach (MediaSource source in sources) {
            if (source.get_event() != null && source.get_event().get_media_count() == sources.size)
                in_master++;
        }
        time_tag_op("undo merge events", lines, () => { manager.undo(); });
        int not_restored = 0;
        int events_undone = 0;
        foreach (DataObject object in Event.global.get_all())
            events_undone++;
        foreach (MediaSource source in sources) {
            Event? before = events_before.get(source);
            Event? now = source.get_event();
            if ((before == null) != (now == null) || (before != null && before.get_event_id().id != now.get_event_id().id))
                not_restored++;
        }
        lines.add("\"merge checks: events before, after merge, after undo; photos of the 10k in the one event after merge; photos not in their event after undo; master's photos before\": [%d, %d, %d, %d, %d, %d]".printf(
            events_in_library, events_after, events_undone, in_master, not_restored, master_before));
        
        return;
    }
    
    if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGSCREEN") == "flag") {
        time_tag_op("flag 10k", lines, () => { manager.execute(new FlagUnflagCommand(sources, true)); });
        time_tag_op("undo flag 10k", lines, () => { manager.undo(); });
        time_tag_op("flag 10k again", lines, () => { manager.redo(); });
        time_tag_op("undo flag 10k again", lines, () => { manager.undo(); });
        return;
    }
    
    if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGSCREEN") == "date") {
        // the first 100 photos have no event, so the command makes one for them and the undo takes them out of it
        Gee.ArrayList<LibraryPhoto> without = new Gee.ArrayList<LibraryPhoto>();
        foreach (MediaSource source in sources) {
            if (without.size < 100 && source is LibraryPhoto)
                without.add((LibraryPhoto) source);
        }
        try {
            MediaSource.set_many_to_event(without, null, LibraryPhoto.global.transaction_controller);
        } catch (Error err) {
            AppWindow.error_message("%s".printf(err.message));
        }
        Gee.HashMap<MediaSource, Event?> events_before = new Gee.HashMap<MediaSource, Event?>();
        foreach (MediaSource source in sources)
            events_before.set(source, source.get_event());
        Gee.HashMap<MediaSource, DateTime?> times_before = new Gee.HashMap<MediaSource, DateTime?>();
        foreach (MediaSource source in sources)
            times_before.set(source, source.get_exposure_time());
        time_tag_op("adjust date", lines, () => {
            manager.execute(new AdjustDateTimePhotosCommand(views, 3600, true, false));
        });
        int time_moved = 0;
        int event_changed_by_do = 0;
        foreach (MediaSource source in sources) {
            if (source.get_event() != events_before.get(source))
                event_changed_by_do++;
            DateTime? now = source.get_exposure_time();
            DateTime? was = times_before.get(source);
            if (now != null && was != null && now.to_unix() - was.to_unix() == 3600)
                time_moved++;
        }
        time_tag_op("undo adjust date", lines, () => { manager.undo(); });
        int event_lost = 0;
        int time_restored = 0;
        foreach (MediaSource source in sources) {
            if (source.get_event() != events_before.get(source))
                event_lost++;
            DateTime? now = source.get_exposure_time();
            DateTime? was = times_before.get(source);
            if (now != null && was != null && now.to_unix() == was.to_unix())
                time_restored++;
        }
        lines.add("\"adjust date checks: shifted by an hour, photos with an event changed by do (the 100 without one get one), times restored, events not restored after undo\": [%d, %d, %d, %d]".printf(
            time_moved, event_changed_by_do, time_restored, event_lost));
        
        return;
    }
    
    if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGSCREEN") == "tags") {
        // only what is done to the biggest tag, each with its undo, and the same again
        if (biggest != null) {
            Tag victim = biggest;
            for (int round = 0; round < 2; round++) {
                time_tag_op("rename biggest tag", lines, () => { manager.execute(new RenameTagCommand(victim, "ScreenRenamed")); });
                time_tag_op("undo rename biggest tag", lines, () => { manager.undo(); });
            }
        }
        
        return;
    }
    
    if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGSCREEN") == "cmds") {
        run_commands_screen(lines, sources, views, event_views, biggest);
        
        return;
    }
    
    time_tag_op("rate 10k", lines, () => { manager.execute(new SetRatingCommand(views, Rating.FIVE)); });
    time_tag_op("undo rate 10k", lines, () => { manager.undo(); });
    time_tag_op("flag 10k", lines, () => { manager.execute(new FlagUnflagCommand(sources, true)); });
    time_tag_op("undo flag 10k", lines, () => { manager.undo(); });
    time_tag_op("adjust date 10k", lines, () => {
        manager.execute(new AdjustDateTimePhotosCommand(views, 3600, true, false));
    });
    time_tag_op("undo adjust date 10k", lines, () => { manager.undo(); });
    time_tag_op("new event 10k", lines, () => { manager.execute(new NewEventCommand(views)); });
    time_tag_op("undo new event 10k", lines, () => { manager.undo(); });
    if (event_views.size > 1) {
        time_tag_op("merge events", lines, () => { manager.execute(new MergeEventsCommand(event_views)); });
        time_tag_op("undo merge events", lines, () => { manager.undo(); });
    }
    if (biggest != null) {
        Tag victim = biggest;
        time_tag_op("rename biggest tag", lines, () => { manager.execute(new RenameTagCommand(victim, "ScreenRenamed")); });
        time_tag_op("undo rename biggest tag", lines, () => { manager.undo(); });
        time_tag_op("delete biggest tag", lines, () => { manager.execute(new DeleteTagCommand(victim)); });
        time_tag_op("undo delete biggest tag", lines, () => { manager.undo(); });
    }
    Gee.ArrayList<MediaSource> some = new Gee.ArrayList<MediaSource>();
    foreach (MediaSource source in sources) {
        some.add(source);
        if (some.size == 1000)
            break;
    }
    Gee.ArrayList<DataView> some_views = screen_views_of(some);
    int photos_before = LibraryPhoto.global.get_count();
    int tagged_before = tag_memberships();
    int events_before = Event.global.get_count();
    time_tag_op("duplicate 1k", lines, () => { manager.execute(new DuplicateMultiplePhotosCommand(some_views)); });
    int photos_after = LibraryPhoto.global.get_count();
    int tagged_after = tag_memberships();
    int events_after_dup = Event.global.get_count();
    time_tag_op("undo duplicate 1k", lines, () => { manager.undo(); });
    lines.add("\"duplicate checks: photos before, with the duplicates, after undo; photo-tag pairs before, with, after undo; events before, with, after undo\": [%d, %d, %d, %d, %d, %d, %d, %d, %d]".printf(
        photos_before, photos_after, LibraryPhoto.global.get_count(), tagged_before, tagged_after,
        tag_memberships(), events_before, events_after_dup, Event.global.get_count()));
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
    time_detach_floor(lines, ten_k);
    time_tag_op("trash 10k", lines, () => { manager.execute(new TrashUntrashPhotosCommand(ten_k, true)); });
    time_tag_op("undo trash 10k", lines, () => { manager.undo(); });
    if (Environment.get_variable("SHOTWELL_BENCHMARK_TAGSCREEN") != null && Environment.get_variable("SHOTWELL_BENCHMARK_TAGSCREEN") != "0")
        run_ops_screen(lines, ten_k);

    return "{ " + string.joinv(", ", lines.to_array()) + " }";
}
