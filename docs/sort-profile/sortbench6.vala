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

int64 ncmp = 0;
int64 wrapper(void *a, void *b) {
    ncmp++;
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


// Same merge sort as SortedList, but over raw pointers: no reference counting while sorting.
void raw_merge(void*[] a, void*[] s, int lo, int mid, int hi) {
    int l = lo, r = mid, k = 0;
    while (l < mid && r <= hi) {
        if (wrapper(a[l], a[r]) <= 0) s[k++] = a[l++]; else s[k++] = a[r++];
    }
    while (l < mid) s[k++] = a[l++];
    while (r <= hi) s[k++] = a[r++];
    for (int i = 0; i < k; i++) a[lo + i] = s[i];
}
void raw_sort(void*[] a, void*[] s, int lo, int hi) {
    if (hi <= lo) return;
    int mid = lo + (hi - lo + 1) / 2;
    raw_sort(a, s, lo, mid - 1);
    raw_sort(a, s, mid, hi);
    if (wrapper(a[mid - 1], a[mid]) > 0) raw_merge(a, s, lo, mid, hi);
}
void raw_resort(Gee.ArrayList<Thumb> l) {
    int n = l.size;
    var a = new void*[n]; var s = new void*[n];
    for (int i = 0; i < n; i++) a[i] = (void*) l[i];
    raw_sort(a, s, 0, n - 1);
    for (int i = 0; i < n; i++) { unowned Thumb t = (Thumb) a[i]; l[i] = t; }
}

// A4: read the keys out once, radix sort them (stable), then order each run of equal keys with the full
// comparator keys (cached collation key, photo id, ordinal). Ownership changes once per element, on write back.
int64 tie_cmp(Thumb a, Thumb b) {
    int64 r = strcmp(a.media.ckey, b.media.ckey);
    if (r != 0) return r;
    r = a.media.photo_id - b.media.photo_id;
    if (r != 0) return r;
    return a.ordinal - b.ordinal;
}

void flat_radix_resort(Gee.ArrayList<Thumb> l) {
    int n = l.size;
    var objs = new Thumb[n];
    var k0 = new int64[n]; var i0 = new int[n]; var k1 = new int64[n]; var i1 = new int[n];
    int64 minv = int64.MAX, maxv = int64.MIN;
    for (int i = 0; i < n; i++) { objs[i] = l[i]; k0[i] = objs[i].media.epoch; i0[i] = i; if (k0[i] < minv) minv = k0[i]; if (k0[i] > maxv) maxv = k0[i]; }
    uint64 range = (uint64) (maxv - minv);
    for (int shift = 0; shift < 64 && (range >> shift) != 0; shift += 16) {
        var count = new int[65537];
        for (int i = 0; i < n; i++) count[(int) ((((uint64) (k0[i] - minv)) >> shift) & 0xffff) + 1]++;
        for (int d = 0; d < 65536; d++) count[d + 1] += count[d];
        for (int i = 0; i < n; i++) { int d = (int) ((((uint64) (k0[i] - minv)) >> shift) & 0xffff); int pos = count[d]++; k1[pos] = k0[i]; i1[pos] = i0[i]; }
        var tk = k0; k0 = k1; k1 = tk; var ti = i0; i0 = i1; i1 = ti;
    }
    // fix up runs of equal keys
    int start = 0;
    while (start < n) {
        int end = start + 1;
        while (end < n && k0[end] == k0[start]) end++;
        if (end - start > 1) {
            for (int a = start + 1; a < end; a++) {   // insertion sort: runs are bursts, normally a few items
                int cur = i0[a]; int b = a - 1;
                while (b >= start && tie_cmp(objs[i0[b]], objs[cur]) > 0) { i0[b + 1] = i0[b]; b--; }
                i0[b + 1] = cur;
            }
        }
        start = end;
    }
    for (int i = 0; i < n; i++) l[i] = objs[i0[i]];
}


// A5: adaptive (natural) merge sort over raw pointers: find runs, reverse strictly descending runs in place,
// then merge neighbouring runs until one is left. Sorted input costs n-1 compares, reversed input costs n-1 compares
// and an O(n) reversal, sorted input with a few new items at the end costs about n + k log k.
void raw_natural_sort(void*[] a, void*[] s, int n) {
    var starts = new Gee.ArrayList<int>();
    int i = 0;
    while (i < n) {
        int j = i + 1;
        if (j < n && wrapper(a[j - 1], a[j]) > 0) {
            while (j < n && wrapper(a[j - 1], a[j]) > 0) j++;
            for (int x = i, y = j - 1; x < y; x++, y--) { void* tmp = a[x]; a[x] = a[y]; a[y] = tmp; }
        } else {
            while (j < n && wrapper(a[j - 1], a[j]) <= 0) j++;
        }
        starts.add(i);
        i = j;
    }
    starts.add(n);
    while (starts.size > 2) {
        var next = new Gee.ArrayList<int>();
        int runs = starts.size - 1;
        int r = 0;
        while (r < runs) {
            next.add(starts[r]);
            if (r + 1 < runs && wrapper(a[starts[r + 1] - 1], a[starts[r + 1]]) > 0)
                raw_merge(a, s, starts[r], starts[r + 1], starts[r + 2] - 1);
            r += 2;
        }
        next.add(n);
        starts = next;
    }
}
void natural_resort(Gee.ArrayList<Thumb> l) {
    int n = l.size;
    var a = new void*[n]; var s = new void*[n];
    for (int i = 0; i < n; i++) a[i] = (void*) l[i];
    raw_natural_sort(a, s, n);
    for (int i = 0; i < n; i++) { unowned Thumb t = (Thumb) a[i]; l[i] = t; }
}
void main(string[] args) {
    int n = int.parse(args[1]);
    double tie_frac = double.parse(args[2]);
    int reps = int.parse(args[3]);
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
        for (int j = 0; j < 3; j++) junk.add(new Media());
    }
    variant = 2;
    var list = new SortedList<Thumb>(wrapper);
    list.add_all(items);
    var base_order = new Gee.ArrayList<Thumb>();
    base_order.add_all(list);
    var rev = new Gee.ArrayList<Thumb>();
    for (int i = base_order.size - 1; i >= 0; i--) rev.add(base_order[i]);
    var shuf = new Gee.ArrayList<Thumb>(); shuf.add_all(base_order);
    for (int i = shuf.size - 1; i > 0; i--) { int j = rnd.int_range(0, i + 1); var tmp = shuf[i]; shuf[i] = shuf[j]; shuf[j] = tmp; }
    // sorted order with 1% of the items taken out by position and appended in random order
    var tail = new Gee.ArrayList<Thumb>(); var extra_items = new Gee.ArrayList<Thumb>();
    for (int i = 0; i < n; i++) { if (i % 100 == 7) extra_items.add(base_order[i]); else tail.add(base_order[i]); }
    for (int i = extra_items.size - 1; i > 0; i--) { int j = rnd.int_range(0, i + 1); var tmp = extra_items[i]; extra_items[i] = extra_items[j]; extra_items[j] = tmp; }
    tail.add_all(extra_items);
    // sorted order with 5 items appended (a small batch)
    var small = new Gee.ArrayList<Thumb>(); var small_extra = new Gee.ArrayList<Thumb>();
    for (int i = 0; i < n; i++) { if (i % 12000 == 7) small_extra.insert(0, base_order[i]); else small.add(base_order[i]); }
    small.add_all(small_extra);
    string[] names = { "sorted", "reversed", "shuffled", "sorted + 1% tail", "sorted + 5 tail" };
    var inputs = new Gee.ArrayList<Gee.ArrayList<Thumb>>();
    inputs.add(base_order); inputs.add(rev); inputs.add(shuf); inputs.add(tail); inputs.add(small);
    print("n=%d ties=%.0f%%, ms, median of %d\n%-18s %14s %16s %16s %16s\n", n, tie_frac * 100, reps, "", "current merge", "raw-ptr merge", "adaptive (raw)", "flat radix");
    for (int which = 0; which < inputs.size; which++) {
        var input = inputs[which];
        double[] a0 = new double[reps], a3 = new double[reps], a5 = new double[reps], a4 = new double[reps];
        for (int r = 0; r < reps; r++) {
            var l = new SortedList<Thumb>(null); l.add_all(input);
            double t0 = now_ms(); l.resort(wrapper); a0[r] = now_ms() - t0;
            for (int i = 0; i < l.get_count(); i++) assert(l.get_at(i) == base_order[i]);
            var p3 = new Gee.ArrayList<Thumb>(); p3.add_all(input);
            t0 = now_ms(); raw_resort(p3); a3[r] = now_ms() - t0;
            for (int i = 0; i < p3.size; i++) assert(p3[i] == base_order[i]);
            var p5 = new Gee.ArrayList<Thumb>(); p5.add_all(input);
            t0 = now_ms(); natural_resort(p5); a5[r] = now_ms() - t0;
            for (int i = 0; i < p5.size; i++) assert(p5[i] == base_order[i]);
            var p4 = new Gee.ArrayList<Thumb>(); p4.add_all(input);
            t0 = now_ms(); flat_radix_resort(p4); a4[r] = now_ms() - t0;
            for (int i = 0; i < p4.size; i++) assert(p4[i] == base_order[i]);
        }
        print("%-18s %14.1f %16.1f %16.1f %16.1f\n", names[which], median(a0), median(a3), median(a5), median(a4));
    }
}
