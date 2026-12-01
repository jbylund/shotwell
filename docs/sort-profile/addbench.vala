// Old against new SortedList.add_list() on a list of N photos and a batch of k, with the comparator of
// the exposure time sort of the Photos page (as in sortbench2.vala): DateTime compare, filename tiebreak,
// the wrapper of DataSet. OldSortedList is src/SortedList.vala of upstream, renamed by run-addbench.sh.
//
//   addbench LABEL N [SHUFFLE_BATCH=1]    prints one TSV line per (k, shape)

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

int64 cmp_count = 0;

int64 wrapper(void *a, void *b) {
    cmp_count++;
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

// which of the first n_total pool items are in the batch: g chunks that add up to k
bool[] choose_batch(int n_total, int k, int g, string where, Rand rnd) {
    var in_batch = new bool[n_total];
    if (where == "tail") {
        for (int i = n_total - k; i < n_total; i++) in_batch[i] = true;
    } else if (where == "front") {
        for (int i = 0; i < k; i++) in_batch[i] = true;
    } else {
        // g chunks, one in each of g equal parts of the range, so they cannot overlap
        int part = n_total / g;
        int base_size = k / g, extra = k % g;
        for (int c = 0; c < g; c++) {
            int size = base_size + ((c < extra) ? 1 : 0);
            int off = (size < part) ? rnd.int_range(0, part - size + 1) : 0;
            if (where == "mid" && g == 1) off = (part - size) / 2;
            for (int i = 0; i < size; i++) in_batch[c * part + off + i] = true;
        }
    }
    return in_batch;
}

void main(string[] args) {
    string label = args[1];
    int n = int.parse(args[2]);
    bool shuffle_batch = args.length < 4 || args[3] != "0";
    int k_max = 20000;
    var rnd = new Rand.with_seed(42);
    int64 t = new DateTime.utc(2010, 1, 1, 0, 0, 0).to_unix();
    var pool = new Gee.ArrayList<Thumb>();
    var junk = new Gee.ArrayList<Object>();
    for (int i = 0; i < n + k_max; i++) {
        t += 1 + rnd.int_range(0, 4000);
        var m = new Media();
        m.cached_exposure_time = new DateTime.from_unix_utc(t);
        m.epoch = t;
        m.file = File.new_for_path("/photos/%04d/IMG_%06d.JPG".printf(2010 + i / 5000, i));
        m.photo_id = i + 1;
        var th = new Thumb(); th.media = m; th.ordinal = i;
        pool.add(th);
        for (int j = 0; j < 3; j++) junk.add(new Media());
    }

    int[] ks = { 2, 10, 75, 300, 1000, 5000, 20000 };
    // shape: where, number of groups (0 means every item its own group)
    string[] wheres = { "tail", "front", "mid", "g", "g", "g", "g", "g", "g" };
    int[] gs = { 1, 1, 1, 4, 16, 64, 65, 256, 0 };
    int reps = (n >= 50000) ? 5 : 9;

    foreach (int k in ks) {
        if (k > k_max) continue;
        for (int s = 0; s < wheres.length; s++) {
            int g = (gs[s] == 0) ? k : gs[s];
            if (g > k) continue;
            if (gs[s] == 0 && k < 66 && s != wheres.length - 1) continue;
            var in_batch = choose_batch(n + k, k, g, wheres[s], rnd);
            var a_items = new Gee.ArrayList<Thumb>();
            var b_items = new Gee.ArrayList<Thumb>();
            for (int i = 0; i < n + k; i++) { if (in_batch[i]) b_items.add(pool[i]); else a_items.add(pool[i]); }
            if (shuffle_batch) {
                for (int i = b_items.size - 1; i > 0; i--) { int j = rnd.int_range(0, i + 1); var tmp = b_items[i]; b_items[i] = b_items[j]; b_items[j] = tmp; }
            }
            double[] old_ms = new double[reps], new_ms = new double[reps];
            int64 old_cmp = 0, new_cmp = 0;
            for (int rep = 0; rep < reps; rep++) {
                var lo = new OldSortedList<Thumb>(wrapper); lo.add_all(a_items);
                var ln = new SortedList<Thumb>(wrapper); ln.add_all(a_items);
                cmp_count = 0; double t0 = now_ms(); lo.add_list(b_items); old_ms[rep] = now_ms() - t0; old_cmp = cmp_count;
                cmp_count = 0; t0 = now_ms(); ln.add_list(b_items); new_ms[rep] = now_ms() - t0; new_cmp = cmp_count;
                if (rep == 0) {
                    assert(lo.size == ln.size);
                    for (int i = 0; i < lo.size; i++) assert(lo.get_at(i) == ln.get_at(i));
                }
            }
            double mo = median(old_ms), mn = median(new_ms);
            print("%s\t%d\t%d\t%s\t%d\t%.3f\t%.3f\t%.2f\t%lld\t%lld\n", label, n, k,
                  (wheres[s] == "g") ? "g=%d".printf(g) : wheres[s], g, mo, mn, mn / mo, old_cmp, new_cmp);
        }
    }
}
