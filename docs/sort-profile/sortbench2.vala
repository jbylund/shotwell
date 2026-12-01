// Standalone model of resorting a 60k-item view. Real src/SortedList.vala; comparator shapes copied from
// Thumbnail.vala. Variants: comparator cost (V0 current, V1 integer exposure key, V2 + cached collation key)
// and algorithm (A0 current merge sort, A1 run check first, A2 flat key array + qsort).

public class Media : Object {
    public DateTime? cached_exposure_time;
    public int64 epoch;
    public File file;
    public string ckey;      // cached collation key of the lowercased basename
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

int64 filename_cached_cmp(void *a, void *b) {
    int64 r = strcmp(((Thumb *) a)->media.ckey, ((Thumb *) b)->media.ckey);
    return (r != 0) ? r : photo_id_cmp(a, b);
}

int variant = 0;

int64 user_cmp(void *a, void *b) {
    switch (variant) {
        case 0: {
            var r = nullsafe_date_time_comperator(((Thumb *) a)->media.get_exposure_time(), ((Thumb *) b)->media.get_exposure_time());
            return (r != 0) ? r : filename_cmp(a, b);
        }
        case 1: {
            int64 ta = ((Thumb *) a)->media.epoch, tb = ((Thumb *) b)->media.epoch;
            if (ta != tb) return (ta < tb) ? -1 : 1;
            return filename_cmp(a, b);
        }
        default: {
            int64 ta = ((Thumb *) a)->media.epoch, tb = ((Thumb *) b)->media.epoch;
            if (ta != tb) return (ta < tb) ? -1 : 1;
            return filename_cached_cmp(a, b);
        }
    }
}

int64 wrapper(void *a, void *b) {
    if (a == b) return 0;
    int64 r = user_cmp(a, b);
    if (r == 0) r = ((Thumb *) a)->ordinal - ((Thumb *) b)->ordinal;
    assert(r != 0);
    return r;
}

double now_ms() { return GLib.get_monotonic_time() / 1000.0; }

// A1: look for an already sorted or exactly reversed list first (n-1 compares, no copying)
bool is_sorted_list(Gee.List<Thumb> l, bool reversed) {
    for (int i = 1; i < l.size; i++) {
        int64 c = wrapper(l[i - 1], l[i]);
        if (reversed ? c < 0 : c > 0) return false;
    }
    return true;
}

// A2: sort an int index array by keys held in flat arrays (objects are touched once to build them)
void flat_sort(Gee.List<Thumb> l) {
    int n = l.size;
    var times = new int64[n];
    var keys = new string[n];
    var ords = new int64[n];
    var order = new int[n];
    for (int i = 0; i < n; i++) {
        Thumb t = l[i];
        times[i] = t.media.epoch; keys[i] = t.media.ckey; ords[i] = t.ordinal; order[i] = i;
    }
    qsort_with_data<int>(order, (ssize_t) sizeof(int), (x, y) => {
        if (times[x] != times[y]) return (times[x] < times[y]) ? -1 : 1;
        int r = strcmp(keys[x], keys[y]);
        if (r != 0) return r;
        return (ords[x] < ords[y]) ? -1 : 1;
    });
    var sorted = new Thumb[n];
    for (int i = 0; i < n; i++) sorted[i] = l[order[i]];
    for (int i = 0; i < n; i++) l[i] = sorted[i];
}

double median(double[] v) {
    var a = v;
    for (int i = 0; i < a.length; i++) for (int j = i + 1; j < a.length; j++) if (a[j] < a[i]) { var t = a[i]; a[i] = a[j]; a[j] = t; }
    return a[a.length / 2];
}

void main(string[] args) {
    int n = int.parse(args[1]);
    double tie_frac = double.parse(args[2]);
    var rnd = new Rand.with_seed(42);
    int64 t = new DateTime.utc(2010, 1, 1, 0, 0, 0).to_unix();
    var items = new Gee.ArrayList<Thumb>();
    var junk = new Gee.ArrayList<Object>();
    for (int i = 0; i < n; i++) {
        if (rnd.next_double() >= tie_frac) t += 1 + rnd.int_range(0, 4000);
        var m = new Media();
        m.cached_exposure_time = new DateTime.from_unix_utc(t);
        m.epoch = t;
        m.file = File.new_for_path("/photos/%04d/IMG_%06d.JPG".printf(2010 + i / 5000, i));
        m.ckey = m.file.get_basename().down().collate_key_for_filename();
        m.photo_id = i + 1;
        var th = new Thumb(); th.media = m; th.ordinal = i;
        items.add(th);
        for (int j = 0; j < 3; j++) junk.add(new Media());   // spread the heap like a running app
    }
    print("n=%d ties=%.0f%%  (median of 5, ms)\n", n, tie_frac * 100);
    print("%-44s %9s %9s %9s\n", "variant", "sorted", "reversed", "shuffled");
    string[] names = { "A0 merge sort, V0 current comparator", "A0 merge sort, V1 integer exposure key", "A0 merge sort, V2 + cached collation key", "A1 run check first (+A0), V2", "A2 flat key array + qsort, V2" };
    for (int v = 0; v < 5; v++) {
        double[] r_sorted = new double[5], r_rev = new double[5], r_shuf = new double[5];
        for (int rep = 0; rep < 5; rep++) {
            variant = (v < 3) ? v : 2;
            // build a list in fully sorted order (ground truth), then derive the three inputs
            var list = new SortedList<Thumb>(wrapper);
            list.add_all(items);   // sorted by wrapper
            var base_order = new Gee.ArrayList<Thumb>();
            base_order.add_all(list);
            double t0, t1;

            // sorted input
            var l1 = new SortedList<Thumb>(wrapper); l1.add_all(base_order);
            t0 = now_ms();
            if (v == 3) { var tmp = new Gee.ArrayList<Thumb>(); tmp.add_all(l1); if (!is_sorted_list(tmp, false)) l1.resort(wrapper); }
            else if (v == 4) { var tmp = new Gee.ArrayList<Thumb>(); tmp.add_all(l1); flat_sort(tmp); }
            else l1.resort(wrapper);
            r_sorted[rep] = now_ms() - t0;

            // reversed input (what flipping ascending/descending does)
            var rev = new Gee.ArrayList<Thumb>();
            for (int i = base_order.size - 1; i >= 0; i--) rev.add(base_order[i]);
            var l2 = new SortedList<Thumb>(wrapper);
            // load without sorting: SortedList sorts on add, so keep a plain list for A1/A2 and sort a copy for A0
            if (v <= 2) { l2.add_all(rev); var l2b = new SortedList<Thumb>(null); l2b.add_all(rev); t0 = now_ms(); l2b.resort(wrapper); r_rev[rep] = now_ms() - t0; }
            else if (v == 3) { t0 = now_ms(); if (is_sorted_list(rev, true)) { var rr = new Gee.ArrayList<Thumb>(); for (int i = rev.size - 1; i >= 0; i--) rr.add(rev[i]); } r_rev[rep] = now_ms() - t0; }
            else { t0 = now_ms(); flat_sort(rev); r_rev[rep] = now_ms() - t0; }

            // shuffled input (first sort of a view)
            var shuf = new Gee.ArrayList<Thumb>(); shuf.add_all(base_order);
            for (int i = shuf.size - 1; i > 0; i--) { int j = rnd.int_range(0, i + 1); var tmp = shuf[i]; shuf[i] = shuf[j]; shuf[j] = tmp; }
            if (v <= 3) { var l3 = new SortedList<Thumb>(null); l3.add_all(shuf); t0 = now_ms(); l3.resort(wrapper); r_shuf[rep] = now_ms() - t0; }
            else { t0 = now_ms(); flat_sort(shuf); r_shuf[rep] = now_ms() - t0;
                   for (int i = 0; i < shuf.size; i++) assert(shuf[i] == base_order[i]); }
        }
        print("%-44s %9.1f %9.1f %9.1f\n", names[v], median(r_sorted), median(r_rev), median(r_shuf));
    }
}
