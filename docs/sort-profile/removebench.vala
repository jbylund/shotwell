// Old against new SortedList.remove() and remove_all() on a list of N photos, with the comparator of
// the exposure time sort of the Photos page (as in addbench.vala): DateTime compare, filename tiebreak,
// the wrapper of DataSet. OldSortedList is src/SortedList.vala of upstream, renamed by run-removebench.sh.
//
//   removebench LABEL N [REPEATS=5]    prints one TSV line per (implementation, operation)
//
// Each repeat takes the victims out of a list of N photos and puts them back (untimed), so the same
// list is used for all of them; the figure is the median of the repeats, in microseconds per removed item.

public class Media : Object {
    public DateTime? cached_exposure_time;
    public int64 epoch;
    public File file;
    public int64 photo_id;
    public DateTime? get_exposure_time() { return cached_exposure_time; }
    public File get_file() { return file; }
}

public class Thumb : Object {
    public Media media;
    public int64 ordinal;
}

int64 nullsafe_date_time_comperator(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null && b != null) return -1;
    if (a != null && b == null) return 1;
    return a.compare(b);
}

int64 photo_id_cmp(void *a, void *b) { return ((Thumb *) a)->media.photo_id - ((Thumb *) b)->media.photo_id; }

int64 filename_cmp(void *a, void *b) {
    string pa = ((Thumb *) a)->media.get_file().get_basename().down();
    string pb = ((Thumb *) b)->media.get_file().get_basename().down();
    if (!pa.validate()) pa = Uri.escape_string(pa, Uri.RESERVED_CHARS_ALLOWED_IN_PATH, true);
    if (!pb.validate()) pb = Uri.escape_string(pb, Uri.RESERVED_CHARS_ALLOWED_IN_PATH, true);
    int64 r = strcmp(pa.collate_key_for_filename(), pb.collate_key_for_filename());
    return (r != 0) ? r : photo_id_cmp(a, b);
}

int64 wrapper(void *a, void *b) {
    if (a == b) return 0;
    var r = nullsafe_date_time_comperator(((Thumb *) a)->media.get_exposure_time(), ((Thumb *) b)->media.get_exposure_time());
    if (r == 0) r = filename_cmp(a, b);
    if (r == 0) r = ((Thumb *) a)->ordinal - ((Thumb *) b)->ordinal;
    assert(r != 0);
    return r;
}

double now_ms() { return GLib.get_monotonic_time() / 1000.0; }

double median(double[] v) {
    var a = v;
    for (int i = 0; i < a.length; i++) for (int j = i + 1; j < a.length; j++) if (a[j] < a[i]) { var t = a[i]; a[i] = a[j]; a[j] = t; }
    return a[a.length / 2];
}

Thumb[] make_pool(int n) {
    Rand rnd = new Rand.with_seed(42);
    var pool = new Thumb[n];
    int64 t = 1500000000;
    for (int i = 0; i < n; i++) {
        // about one in ten shares the second of the one before (a burst), so that the tiebreaks are used
        if (i == 0 || rnd.int_range(0, 10) != 0)
            t += rnd.int_range(1, 3600);
        var media = new Media();
        media.epoch = t;
        media.cached_exposure_time = new DateTime.from_unix_utc(t);
        media.file = File.new_for_path("/photos/IMG_%07d.jpg".printf(rnd.int_range(0, n * 4)));
        media.photo_id = i;
        var thumb = new Thumb();
        thumb.media = media;
        thumb.ordinal = i;
        pool[i] = thumb;
    }
    return pool;
}

Gee.ArrayList<Thumb> pick(Thumb[] pool, int k, Rand rnd) {
    var chosen = new Gee.ArrayList<Thumb>();
    var seen = new Gee.HashSet<int>();
    while (chosen.size < k) {
        int i = rnd.int_range(0, pool.length);
        if (seen.add(i))
            chosen.add(pool[i]);
    }
    return chosen;
}

void report(string label, string impl, int n, string op, int k, double[] per_item_us) {
    print("%s\t%s\t%d\t%s\t%d\t%.2f\n", label, impl, n, op, k, median(per_item_us));
}

void main(string[] args) {
    string label = args[1];
    int n = int.parse(args[2]);
    int repeats = args.length > 3 ? int.parse(args[3]) : 5;
    Thumb[] pool = make_pool(n);
    Rand rnd = new Rand.with_seed(7);
    
    var old_list = new OldSortedList<Thumb>(wrapper);
    var new_list = new SortedList<Thumb>(wrapper);
    {
        var all = new Gee.ArrayList<Thumb>();
        foreach (Thumb thumb in pool)
            all.add(thumb);
        old_list.add_all(all);
        new_list.add_all(all);
    }
    
    // one at a time, then batches
    foreach (int k in new int[] { 1, 10, 100, 1000 }) {
        if (k > n / 4)
            continue;
        int singles = (k == 1) ? int.min(200, n / 4) : k;
        double[] old_single = new double[repeats];
        double[] new_single = new double[repeats];
        double[] old_batch = new double[repeats];
        double[] new_batch = new double[repeats];
        for (int r = 0; r < repeats; r++) {
            var victims = pick(pool, singles, rnd);
            
            double t0 = now_ms();
            foreach (Thumb thumb in victims) old_list.remove(thumb);
            old_single[r] = (now_ms() - t0) * 1000.0 / singles;
            foreach (Thumb thumb in victims) old_list.add(thumb);
            
            t0 = now_ms();
            foreach (Thumb thumb in victims) new_list.remove(thumb);
            new_single[r] = (now_ms() - t0) * 1000.0 / singles;
            foreach (Thumb thumb in victims) new_list.add(thumb);
            
            if (k > 1) {
                t0 = now_ms();
                old_list.remove_all(victims);
                old_batch[r] = (now_ms() - t0) * 1000.0 / k;
                foreach (Thumb thumb in victims) old_list.add(thumb);
                
                t0 = now_ms();
                new_list.remove_all(victims);
                new_batch[r] = (now_ms() - t0) * 1000.0 / k;
                foreach (Thumb thumb in victims) new_list.add(thumb);
            }
        }
        if (k == 1) {
            report(label, "old", n, "remove", 1, old_single);
            report(label, "new", n, "remove", 1, new_single);
        } else {
            report(label, "old", n, "remove_all", k, old_batch);
            report(label, "new", n, "remove_all", k, new_batch);
        }
    }
    
    // the lists must still be the same
    assert(old_list.size == new_list.size && old_list.size == n);
    for (int i = 0; i < n; i += int.max(1, n / 1000))
        assert(old_list.get_at(i) == new_list.get_at(i));
}
