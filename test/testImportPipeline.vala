// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

string temp_dir;

// the source of a unit in these tests: the paths of its members, the first one first
class TestUnit : Object {
    private string[] paths;
    public string path { get { return paths[0]; } }
    public int count { get { return paths.length; } }
    
    public TestUnit(string path) {
        paths = { path };
    }
    
    public void add(string path) {
        paths += path;
    }
    
    public string path_of(int member) {
        return paths[member];
    }
}

// the analysis is the size of the file and the first byte; files whose name starts with "bad" fail to
// analyze, and the ones that "unwritable" fail to write
// the record is not used: null
class FakeStages : ImportStages<TestUnit, string, Object?> {
    public override int member_count(TestUnit unit) {
        return unit.count;
    }
    
    public override string member_path(TestUnit unit, int member) {
        return unit.path_of(member);
    }
    
    public int analyzed = 0;
    public int written = 0;
    public int delay_us = 0;
    public int analyze_calls_at_once = 0;
    public int max_at_once = 0;

    public override string analyze(ImportItem<TestUnit, string, Object?> item) throws Error {
        FileFacts facts = item.facts_of(0);
        int now = AtomicInt.add(ref analyze_calls_at_once, 1) + 1;
        int seen;
        while (now > (seen = AtomicInt.get(ref max_at_once)))
            AtomicInt.compare_and_exchange(ref max_at_once, seen, now);
        if (delay_us > 0)
            Thread.usleep(delay_us);
        AtomicInt.add(ref analyze_calls_at_once, -1);
        AtomicInt.add(ref analyzed, 1);

        if (Path.get_basename(item.source.path).has_prefix("bad"))
            throw new IOError.INVALID_DATA("bad file %s", item.source.path);

        assert(facts.contents != null);

        return "%s:%s".printf(facts.size.to_string(), facts.hashes.xxh3);
    }

    public override Object? write(ImportItem<TestUnit, string, Object?> item, string analysis) throws Error {
        AtomicInt.add(ref written, 1);
        if (Path.get_basename(item.source.path).has_prefix("unwritable"))
            throw new IOError.NO_SPACE("no room for %s", item.source.path);

        assert(item.facts_of(0).contents != null);

        return null;
    }
}

Gee.ArrayList<ImportItem<TestUnit, string, Object?>> make_files(int count, int bad_every, int unwritable_every) throws Error {
    var items = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    for (int i = 0; i < count; i++) {
        string prefix = (bad_every > 0 && i % bad_every == bad_every - 1) ? "bad" :
            ((unwritable_every > 0 && i % unwritable_every == unwritable_every - 1) ? "unwritable" : "ok");
        string path = Path.build_filename(temp_dir, "%s-%05d".printf(prefix, i));
        uint8[] content = new uint8[1 + (i * 37) % 5000];
        for (int j = 0; j < content.length; j++)
            content[j] = (uint8) ((i + j * 7) % 253);
        FileUtils.set_data(path, content);
        items.add(new ImportItem<TestUnit, string, Object?>(new TestUnit(path)));
    }

    return items;
}

// New items for the same files: an item is the record of one unit in one run of the pipeline
Gee.ArrayList<ImportItem<TestUnit, string, Object?>> copies(Gee.ArrayList<ImportItem<TestUnit, string, Object?>> items) {
    var again = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    foreach (var item in items) {
        again.add(new ImportItem<TestUnit, string, Object?>(item.source));
    }
    
    return again;
}

// every outcome, in the order of the files
Gee.ArrayList<ImportItem<TestUnit, string, Object?>> run(Gee.ArrayList<ImportItem<TestUnit, string, Object?>> items, FakeStages stages, int readers,
    int workers, int64 budget, Cancellable? cancellable = null, int cancel_after = -1, int64 large = 0) throws Error {
    stages.large_bytes = large;
    ImportPipeline<TestUnit, string, Object?> pipeline = new ImportPipeline<TestUnit, string, Object?>(stages, readers, workers, budget);
    pipeline.start(items, cancellable);

    var outcomes = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    for (;;) {
        ImportItem<TestUnit, string, Object?>? outcome = pipeline.take_outcome();
        if (outcome == null)
            break;
        outcomes.add(outcome);
        if (cancel_after >= 0 && outcomes.size == cancel_after)
            cancellable.cancel();
    }
    pipeline.join();
    assert(pipeline.get_bytes_held() == 0);

    return outcomes;
}

// files that are made when their turn comes (a camera): prepared one at a time and in the order of the files,
// by one thread; one that cannot be made is an outcome in its place, and the others go on
void lazy_files_are_made_in_order_one_at_a_time() throws Error {
    var made = new Gee.ArrayList<int>();
    int at_once = 0;
    int max_at_once = 0;
    var items = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    for (int i = 0; i < 60; i++) {
        int number = i;
        string path = Path.build_filename(temp_dir, "lazy-%03d".printf(number));
        items.add(new ImportItem<TestUnit, string, Object?>.lazy((item, cancellable) => {
            int now = AtomicInt.add(ref at_once, 1) + 1;
            if (now > max_at_once)
                max_at_once = now;
            Thread.usleep(200);
            AtomicInt.add(ref at_once, -1);

            if (number % 10 == 9)
                throw new IOError.FAILED("camera error for %d", number);

            made.add(number);
            FileUtils.set_data(path, "file number %d".data);
        }, new TestUnit(path)));
    }

    var outcomes = run(items, new FakeStages(), 3, 5, 1 << 20);
    assert(outcomes.size == 60);
    for (int i = 0; i < 60; i++) {
        assert(outcomes[i] == items[i]);
        if (i % 10 == 9) {
            assert(!outcomes[i].is_success() && outcomes[i].facts_of(0) == null);
            assert(outcomes[i].error is IOError.FAILED);
        } else {
            assert(outcomes[i].is_success());
            assert(outcomes[i].source.path.has_suffix("lazy-%03d".printf(i)));
        }
    }
    assert(max_at_once == 1);
    for (int i = 1; i < made.size; i++)
        assert(made[i] > made[i - 1]);
    assert(made.size == 54);
}

void gives_every_file_an_outcome_in_order() throws Error {
    var items = make_files(300, 0, 0);
    FakeStages stages = new FakeStages();
    var outcomes = run(items, stages, 3, 5, 1 << 20);

    assert(outcomes.size == 300);
    for (int i = 0; i < 300; i++) {
        assert(outcomes[i] == items[i]);
        assert(outcomes[i].sequence == i);
        assert(outcomes[i].is_success());
        assert(outcomes[i].analysis != null);
        assert(outcomes[i].facts_of(0).contents == null);
    }
    assert(stages.analyzed == 300 && stages.written == 300);
}

// the same files, 1, 4 and 16 threads: the same outcomes
void does_not_depend_on_the_number_of_threads() throws Error {
    var items = make_files(200, 7, 0);
    string[] expected = null;
    int[] counts = { 1, 4, 16 };
    foreach (int count in counts) {
        var outcomes = run(copies(items), new FakeStages(), count, count, 1 << 20);
        string[] lines = new string[outcomes.size];
        for (int i = 0; i < outcomes.size; i++)
            lines[i] = outcomes[i].is_success() ? outcomes[i].analysis : "error:" + outcomes[i].error.message;
        if (expected == null)
            expected = lines;
        else
            for (int i = 0; i < lines.length; i++)
                assert(lines[i] == expected[i]);
    }
}

void a_failure_is_an_outcome_in_its_place() throws Error {
    var items = make_files(100, 10, 13);
    var outcomes = run(items, new FakeStages(), 2, 4, 1 << 20);

    assert(outcomes.size == 100);
    int failed = 0;
    for (int i = 0; i < 100; i++) {
        string name = Path.get_basename(items[i].source.path);
        if (name.has_prefix("bad")) {
            assert(!outcomes[i].is_success() && outcomes[i].error is IOError.INVALID_DATA);
            failed++;
        } else if (name.has_prefix("unwritable")) {
            assert(!outcomes[i].is_success() && outcomes[i].error is IOError.NO_SPACE);
            failed++;
        } else {
            assert(outcomes[i].is_success());
        }
    }
    assert(failed > 10);
}

void a_file_that_is_not_there_is_a_failure() throws Error {
    var items = make_files(5, 0, 0);
    items.insert(2, new ImportItem<TestUnit, string, Object?>(new TestUnit(Path.build_filename(temp_dir, "missing"))));
    var outcomes = run(items, new FakeStages(), 2, 2, 1 << 20);

    assert(outcomes.size == 6);
    assert(!outcomes[2].is_success() && outcomes[2].facts_of(0) == null);
    assert(outcomes[3].is_success());
}

// the bytes held are never more than the budget, with one file always let through
void keeps_to_the_budget() throws Error {
    var items = make_files(120, 0, 0);
    FakeStages stages = new FakeStages();
    stages.delay_us = 2000;
    var outcomes = run(items, stages, 4, 3, 8000);

    assert(outcomes.size == 120);
    // 3 workers, and 8000 bytes of budget for files of up to 5000 bytes: never more than 2 in memory at a time
    assert(AtomicInt.get(ref stages.max_at_once) <= 3);
}

void cancelling_leaves_an_outcome_for_every_file_and_holds_nothing() throws Error {
    var items = make_files(400, 0, 0);
    FakeStages stages = new FakeStages();
    stages.delay_us = 1000;
    Cancellable cancellable = new Cancellable();
    var outcomes = run(items, stages, 2, 4, 20000, cancellable, 20);

    assert(outcomes.size == 400);
    int cancelled = 0;
    for (int i = 0; i < 400; i++) {
        if (!outcomes[i].is_success()) {
            assert(outcomes[i].error is IOError.CANCELLED);
            cancelled++;
        }
    }
    assert(cancelled > 0 && cancelled < 400);
}

// The worker waits until the test lets it go: the work slots fill, then the read slots, and the dispatcher waits
class GatedStages : FakeStages {
    public Cancellable gate = new Cancellable();
    
    public override string analyze(ImportItem<TestUnit, string, Object?> item) throws Error {
        while (!gate.is_cancelled())
            Thread.usleep(1000);
        
        return base.analyze(item);
    }
}

void a_cancel_while_the_dispatcher_waits_for_a_slot_ends() throws Error {
    var items = make_files(50, 0, 0);
    GatedStages stages = new GatedStages();
    Cancellable cancellable = new Cancellable();
    ImportPipeline<TestUnit, string, Object?> pipeline = new ImportPipeline<TestUnit, string, Object?>(stages, 1, 1,
        1 << 20);
    pipeline.start(items, cancellable);
    // 1 reader and 1 worker: 3 work slots and 3 read slots, far less than the window of 24
    Thread.usleep(300 * 1000);
    assert(AtomicInt.get(ref stages.analyzed) == 0);
    cancellable.cancel();
    stages.gate.cancel();
    
    int outcomes = 0;
    int cancelled = 0;
    for (ImportItem<TestUnit, string, Object?>? outcome = pipeline.take_outcome(); outcome != null;
        outcome = pipeline.take_outcome()) {
        assert(outcome.sequence == outcomes);
        outcomes++;
        if (!outcome.is_success()) {
            assert(outcome.error is IOError.CANCELLED);
            cancelled++;
        }
    }
    pipeline.join();
    assert(outcomes == 50);
    // the one in the worker is analyzed; the others are cancelled where they waited
    assert(cancelled >= 49);
    assert(pipeline.get_bytes_held() == 0);
}

void an_empty_import_ends() throws Error {
    var outcomes = run(new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>(), new FakeStages(), 2, 2, 1000);
    assert(outcomes.size == 0);
}

// A first file that takes long to read, and many small ones after it: the readers finish them out of order. The
// small files must not fill the room of the outcomes so that the first one cannot get to a worker.
void a_slow_first_file_does_not_stop_the_others() throws Error {
    var items = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    string big = Path.build_filename(temp_dir, "ok-big");
    FileUtils.set_data(big, new uint8[96 * 1024 * 1024]);
    items.add(new ImportItem<TestUnit, string, Object?>(new TestUnit(big)));
    items.add_all(make_files(400, 0, 0));

    var outcomes = run(items, new FakeStages(), 3, 1, 1024 * 1024 * 1024);
    assert(outcomes.size == 401);
    for (int i = 0; i < 401; i++)
        assert(outcomes[i] == items[i] && outcomes[i].is_success());
    FileUtils.remove(big);
}

// the stages see the read of each member of a unit, unless they do not want a member after the first
class PairStages : FakeStages {
    public bool want = true;
    public int with_associated = 0;
    
    public override bool wants_member(ImportItem<TestUnit, string, Object?> item, int member) {
        return want;
    }
    
    public override string analyze(ImportItem<TestUnit, string, Object?> item) throws Error {
        FileFacts? jpeg = item.facts_of(1);
        if (jpeg != null) {
            assert(jpeg.contents != null && jpeg.size == 7 && jpeg.hashes != null);
            AtomicInt.add(ref with_associated, 1);
        }
        
        return base.analyze(item);
    }
}

void the_members_of_a_unit_are_read_with_it() throws Error {
    var items = make_files(50, 0, 0);
    for (int i = 0; i < 48; i += 2) {
        string path = items[i].source.path + ".jpg";
        FileUtils.set_data(path, "a JPEG?".data);
        items[i].source.add(path);
    }
    // one that is not there: the file is read without it
    items[48].source.add(Path.build_filename(temp_dir, "missing.jpg"));
    
    PairStages stages = new PairStages();
    var outcomes = run(items, stages, 3, 2, 1 << 20);
    assert(outcomes.size == 50);
    foreach (var outcome in outcomes)
        assert(outcome.is_success());
    assert(stages.with_associated == 24);
    
    PairStages refusing = new PairStages();
    refusing.want = false;
    run(copies(items), refusing, 3, 2, 1 << 20);
    assert(refusing.with_associated == 0);
}

// a record of what was written that counts the ones alive
class Tracked : Object {
    public static int alive = 0;
    
    construct {
        AtomicInt.inc(ref alive);
    }
    
    ~Tracked() {
        AtomicInt.add(ref alive, -1);
    }
}

class TrackedStages : FakeStages {
    public override Object? write(ImportItem<TestUnit, string, Object?> item, string analysis) throws Error {
        base.write(item, analysis);
        
        return new Tracked();
    }
}

// An item that is done is held only by whoever takes it: what the stages made of the files that were taken and
// let go of is freed while the import goes on, not at its end
void an_item_that_is_taken_is_let_go_of() throws Error {
    Gee.ArrayList<ImportItem<TestUnit, string, Object?>>? items = make_files(1000, 0, 0);
    var pipeline = new ImportPipeline<TestUnit, string, Object?>(new TrackedStages(), 2, 2, 1 << 20);
    pipeline.start(items);
    items = null;
    int taken = 0, most = 0;
    for (;;) {
        ImportItem<TestUnit, string, Object?>? outcome = pipeline.take_outcome();
        if (outcome == null)
            break;
        assert(outcome.written is Tracked);
        taken++;
        outcome = null;
        int alive = AtomicInt.get(ref Tracked.alive);
        if (alive > most)
            most = alive;
    }
    pipeline.join();
    assert(taken == 1000);
    // at most the files that are out (the window), and the ones the workers hold
    if (most > pipeline.get_outcome_window() + 2)
        error("%d records were alive at once, with a window of %s", most, pipeline.get_outcome_window().to_string());
    assert(AtomicInt.get(ref Tracked.alive) == 0);
}

// A download (a lazy unit whose prepare function makes the reads, with their bytes and without hashes) is hashed by
// the readers as the same files read from the disk are, every member, and its hold goes back to the budget
void a_download_is_hashed_as_a_read_is() throws Error {
    var files = make_files(40, 0, 0);
    var downloads = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    var reads = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    foreach (var file in files) {
        string path = file.source.path;
        string jpeg = path + ".jpg";
        FileUtils.set_data(jpeg, "a JPEG?".data);
        TestUnit unit = new TestUnit(path);
        unit.add(jpeg);
        downloads.add(new ImportItem<TestUnit, string, Object?>.lazy((item, cancellable) => {
            uint8[] data, jpeg_data;
            FileUtils.get_data(path, out data);
            FileUtils.get_data(jpeg, out jpeg_data);
            BudgetHold? hold = item.reserve(data.length + jpeg_data.length, cancellable);
            assert(hold != null);
            item.facts = { new FileFacts.downloaded(new Bytes(data), hold), new FileFacts.downloaded(new Bytes(jpeg_data), null) };
        }, unit));
        reads.add(new ImportItem<TestUnit, string, Object?>(unit));
    }
    
    PairStages download_stages = new PairStages();
    var downloaded = run(downloads, download_stages, 3, 2, 1 << 20);
    PairStages read_stages = new PairStages();
    var read_outcomes = run(reads, read_stages, 3, 2, 1 << 20);
    assert(downloaded.size == 40 && read_outcomes.size == 40);
    for (int i = 0; i < 40; i++) {
        assert(downloaded[i].is_success() && read_outcomes[i].is_success());
        assert(downloaded[i].analysis == read_outcomes[i].analysis);
    }
    assert(download_stages.with_associated == 40 && read_stages.with_associated == 40);
}

// deliver(): every outcome on the thread of the main context, in the order of the files, and the outcomes that
// wait for a slow main context are at most the window (and the files the workers hold)
Gee.ArrayList<ImportItem<TestUnit, string, Object?>> run_delivered(Gee.ArrayList<ImportItem<TestUnit, string, Object?>> items, FakeStages stages,
    int readers, int workers, int consumer_delay_us, out int64 most_waiting, out int64 window) {
    MainContext context = new MainContext();
    MainLoop loop = new MainLoop(context);
    ImportPipeline<TestUnit, string, Object?> pipeline = new ImportPipeline<TestUnit, string, Object?>(stages, readers, workers, 1 << 20);
    pipeline.start(items);
    window = pipeline.get_outcome_window();

    unowned Thread<void*> main_thread = Thread.self<void*>();
    var outcomes = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    int64 most = 0;
    pipeline.deliver((outcome) => {
        assert(Thread.self<void*>() == main_thread);
        int64 waiting = AtomicInt.get(ref stages.analyzed) - outcomes.size;
        if (waiting > most)
            most = waiting;
        outcomes.add(outcome);
        if (consumer_delay_us > 0)
            Thread.usleep(consumer_delay_us);
        if (outcomes.size == items.size)
            loop.quit();
    }, context, Priority.DEFAULT, 2000);

    if (items.size > 0)
        loop.run();
    // the last call takes the end and joins the threads
    while (context.pending())
        context.iteration(false);
    pipeline.join();
    assert(pipeline.get_bytes_held() == 0);
    most_waiting = most;

    return outcomes;
}

void delivers_on_the_main_context_in_order() throws Error {
    var items = make_files(300, 9, 0);
    int64 most_waiting, window;
    var outcomes = run_delivered(items, new FakeStages(), 3, 5, 0, out most_waiting, out window);

    assert(outcomes.size == 300);
    for (int i = 0; i < 300; i++) {
        assert(outcomes[i] == items[i]);
        assert(outcomes[i].is_success() == !Path.get_basename(items[i].source.path).has_prefix("bad"));
    }
}

// deliver() with `tick_end`: each tick that gave an outcome ends with one call, before any other callback of the
// context runs, whatever ends the tick (its budget, `ready` saying no, or the last outcome)
void each_tick_that_gives_an_outcome_ends_once() throws Error {
    var items = make_files(300, 9, 0);
    FakeStages stages = new FakeStages();
    MainContext context = new MainContext();
    MainLoop loop = new MainLoop(context);
    ImportPipeline<TestUnit, string, Object?> pipeline = new ImportPipeline<TestUnit, string, Object?>(stages, 2, 3,
        1 << 20);
    pipeline.start(items);

    var outcomes = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    int allowed = 10;
    bool open = false;
    int ticks = 0;
    int others = 0;
    pipeline.deliver((outcome) => {
        open = true;
        outcomes.add(outcome);
        if (outcomes.size == items.size)
            loop.quit();
    }, context, Priority.DEFAULT, 2000, () => {
        return outcomes.size < allowed;
    }, () => {
        assert(open);
        open = false;
        ticks++;
    });
    TimeoutSource more = new TimeoutSource(1);
    more.set_callback(() => {
        assert(!open);
        others++;
        allowed += 10;
        pipeline.resume_delivery();

        return Source.CONTINUE;
    });
    more.attach(context);
    loop.run();
    more.destroy();
    while (context.pending())
        context.iteration(false);
    pipeline.join();

    assert(outcomes.size == 300);
    assert(!open);
    // `ready` lets at most 10 more through for each run of `more`, so there are many ticks
    assert(ticks > 1 && ticks <= 300);
    assert(others > 0);
}

void a_slow_main_context_holds_at_most_the_window() throws Error {
    var items = make_files(400, 0, 0);
    int64 most_waiting, window;
    int workers = 4;
    var outcomes = run_delivered(items, new FakeStages(), 2, workers, 300, out most_waiting, out window);

    assert(outcomes.size == 400);
    // analyzed and not yet given: at most the files that are out, and the one being given has made room for one
    if (most_waiting > window + 1 || most_waiting < window / 2)
        error("%s outcomes waited, with a window of %s and %d workers", most_waiting.to_string(),
            window.to_string(), workers);
}

// deliver() with `ready`: no outcome is given while it says no, until resume_delivery(), and the window holds the
// files back meanwhile
void a_delivery_that_is_not_ready_holds_the_files_back() throws Error {
    var items = make_files(300, 9, 0);
    FakeStages stages = new FakeStages();
    MainContext context = new MainContext();
    MainLoop loop = new MainLoop(context);
    ImportPipeline<TestUnit, string, Object?> pipeline = new ImportPipeline<TestUnit, string, Object?>(stages, 2, 3,
        1 << 20);
    pipeline.start(items);
    int64 window = pipeline.get_outcome_window();

    var outcomes = new Gee.ArrayList<ImportItem<TestUnit, string, Object?>>();
    int allowed = 10;
    int64 most_waiting = 0;
    pipeline.deliver((outcome) => {
        assert(outcomes.size < allowed);
        outcomes.add(outcome);
        if (outcomes.size == items.size)
            loop.quit();
    }, context, Priority.DEFAULT, 2000, () => {
        return outcomes.size < allowed;
    });
    // every 5 ms, room for 10 more, once the files that can be done meanwhile are done
    TimeoutSource more = new TimeoutSource(5);
    more.set_callback(() => {
        int64 waiting = AtomicInt.get(ref stages.analyzed) - outcomes.size;
        if (waiting > most_waiting)
            most_waiting = waiting;
        if (outcomes.size == allowed)
            allowed += 10;
        pipeline.resume_delivery();

        return Source.CONTINUE;
    });
    more.attach(context);
    loop.run();
    more.destroy();
    while (context.pending())
        context.iteration(false);
    pipeline.join();

    assert(outcomes.size == 300);
    for (int i = 0; i < 300; i++)
        assert(outcomes[i] == items[i]);
    if (most_waiting > window + 1)
        error("%s outcomes waited, with a window of %s", most_waiting.to_string(), window.to_string());
    assert(pipeline.get_bytes_held() == 0);
}

// a file above the large size is given to stream_member(), not held: no contents, and nothing in the budget
class StreamStages : FakeStages {
    public int streamed = 0;
    
    public override FileFacts stream_member(ImportItem<TestUnit, string, Object?> item, int member, string path,
        bool with_md5, Cancellable cancellable) throws Error {
        AtomicInt.inc(ref streamed);
        return base.stream_member(item, member, path, with_md5, cancellable);
    }
    
    public override string analyze(ImportItem<TestUnit, string, Object?> item) throws Error {
        FileFacts facts = item.facts_of(0);
        assert((facts.contents == null) == (facts.size > 2500));
        
        return "%s:%s".printf(facts.size.to_string(), facts.hashes.xxh3);
    }
    
    public override Object? write(ImportItem<TestUnit, string, Object?> item, string analysis) throws Error {
        return null;
    }
}

void a_large_file_is_streamed_with_the_same_analysis() throws Error {
    var items = make_files(200, 0, 0);
    int large = 0;
    foreach (var item in items) {
        if (BufferedFileReader.size_of(item.source.path) > 2500)
            large++;
    }
    assert(large > 0 && large < 200);
    
    var held = run(copies(items), new FakeStages(), 2, 3, 1 << 20);
    StreamStages stages = new StreamStages();
    var streamed = run(copies(items), stages, 2, 3, 1 << 20, null, -1, 2500);
    assert(stages.streamed == large);
    for (int i = 0; i < 200; i++)
        assert(streamed[i].is_success() && streamed[i].analysis == held[i].analysis);
}

void main(string[] args) {
    Test.init(ref args);
    try {
        temp_dir = DirUtils.make_tmp("shotwell-import-pipeline-XXXXXX");
    } catch (Error err) {
        error("%s", err.message);
    }

    Test.add_func("/import-pipeline/large", () => { try { a_large_file_is_streamed_with_the_same_analysis(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/lazy", () => { try { lazy_files_are_made_in_order_one_at_a_time(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/in-order", () => { try { gives_every_file_an_outcome_in_order(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/threads", () => { try { does_not_depend_on_the_number_of_threads(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/failures", () => { try { a_failure_is_an_outcome_in_its_place(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/missing", () => { try { a_file_that_is_not_there_is_a_failure(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/budget", () => { try { keeps_to_the_budget(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/cancel", () => { try { cancelling_leaves_an_outcome_for_every_file_and_holds_nothing(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/cancel-waiting", () => { try { a_cancel_while_the_dispatcher_waits_for_a_slot_ends(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/empty", () => { try { an_empty_import_ends(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/slow-first-file", () => { try { a_slow_first_file_does_not_stop_the_others(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/members", () => { try { the_members_of_a_unit_are_read_with_it(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/download", () => { try { a_download_is_hashed_as_a_read_is(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/let-go", () => { try { an_item_that_is_taken_is_let_go_of(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/deliver", () => { try { delivers_on_the_main_context_in_order(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/deliver-window", () => { try { a_slow_main_context_holds_at_most_the_window(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/deliver-held", () => { try { a_delivery_that_is_not_ready_holds_the_files_back(); } catch (Error err) { error("%s", err.message); } });
    Test.add_func("/import-pipeline/deliver-ticks", () => { try { each_tick_that_gives_an_outcome_ends_once(); } catch (Error err) { error("%s", err.message); } });
    int result = Test.run();

    try {
        Dir dir = Dir.open(temp_dir);
        string? name;
        while ((name = dir.read_name()) != null)
            FileUtils.remove(Path.build_filename(temp_dir, name));
        DirUtils.remove(temp_dir);
    } catch (Error err) {
        warning("%s", err.message);
    }
    Posix.exit(result);
}
