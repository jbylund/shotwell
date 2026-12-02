// Isolated benchmark of auto_match_raw_jpeg: the current algorithm (copied from
// src/camera/ImportPage.vala) against a single-pass one. No Shotwell code is involved
// except disassemble_filename() and find_last_offset(), copied from src/util.

enum Fmt { RAW, JFIF, OTHER }

class Src : Object {
    public string filename;
    public string folder = "/DCIM/100TEST";
    public Fmt fmt;
    public Src? associated = null;
    public Src(string filename, Fmt fmt) { this.filename = filename; this.fmt = fmt; }
    public string get_filename() { return filename; }
    public Fmt get_file_format() { return fmt; }
    public void set_associated(Src? a) { associated = a; }
}

long find_last_offset(string str, char c) {
    long offset = str.length;
    while (--offset >= 0) {
        if (str[offset] == c)
            return offset;
    }
    return -1;
}

void disassemble_filename(string basename, out string name, out string ext) {
    long offset = find_last_offset(basename, '.');
    if (offset <= 0) {
        name = basename;
        ext = null;
    } else {
        name = basename.substring(0, offset);
        ext = basename.substring(offset + 1, -1);
    }
}

// ---- current algorithm, as it is in ImportPage.vala (types renamed) ----
void match_current(Gee.ArrayList<Src> import_list) {
    for (int i = 0; i < import_list.size; i++) {
        Src? current = import_list.get(i);
        Src? next = (i + 1 < import_list.size) ? import_list.get(i + 1) : null;
        Src? prev = (i > 0) ? import_list.get(i - 1) : null;
        if (current != null && current.get_file_format() == Fmt.RAW) {
            string current_name;
            string ext;
            disassemble_filename(current.get_filename(), out current_name, out ext);

            Src? associated = null;
            if (next != null && next.get_file_format() == Fmt.JFIF) {
                string next_name;
                disassemble_filename(next.get_filename(), out next_name, out ext);
                if (next_name == current_name)
                    associated = next;
            }
            if (prev != null && prev.get_file_format() == Fmt.JFIF) {
                string prev_name;
                disassemble_filename(prev.get_filename(), out prev_name, out ext);
                if (prev_name == current_name)
                    associated = prev;
            }

            if (associated != null) {
                current.set_associated(associated);
                if (!import_list.remove(associated)) {
                    current.set_associated(null);
                }
            }
        }
    }
}

// ---- proposed: the same matching on the original positions, one pass, one rebuild ----
void match_single_pass(Gee.ArrayList<Src> import_list) {
    int size = import_list.size;
    var paired = new bool[size];   // a JPEG that has been given to a RAW file

    for (int i = 0; i < size; i++) {
        Src current = import_list.get(i);
        if (current.get_file_format() != Fmt.RAW)
            continue;

        string current_name;
        string ext;
        disassemble_filename(current.get_filename(), out current_name, out ext);

        int associated = -1;
        if (i + 1 < size && !paired[i + 1]) {
            Src next = import_list.get(i + 1);
            if (next.get_file_format() == Fmt.JFIF) {
                string next_name;
                disassemble_filename(next.get_filename(), out next_name, out ext);
                if (next_name == current_name)
                    associated = i + 1;
            }
        }
        if (i > 0 && !paired[i - 1]) {
            Src prev = import_list.get(i - 1);
            if (prev.get_file_format() == Fmt.JFIF) {
                string prev_name;
                disassemble_filename(prev.get_filename(), out prev_name, out ext);
                if (prev_name == current_name)
                    associated = i - 1;
            }
        }

        if (associated >= 0) {
            current.set_associated(import_list.get(associated));
            paired[associated] = true;
        }
    }

    var kept = new Gee.ArrayList<Src>();
    for (int i = 0; i < size; i++) {
        if (!paired[i])
            kept.add(import_list.get(i));
    }
    import_list.clear();
    import_list.add_all(kept);
}

// ---- proposed 2: group by (folder, name before the extension) in a hash map ----
void match_hash(Gee.ArrayList<Src> import_list) {
    // the first JPEG of every (folder, name)
    var jpegs = new Gee.HashMap<string, int>();
    for (int i = 0; i < import_list.size; i++) {
        Src s = import_list.get(i);
        if (s.get_file_format() != Fmt.JFIF)
            continue;
        string name;
        string ext;
        disassemble_filename(s.get_filename(), out name, out ext);
        string key = s.folder + "/" + name;
        if (!jpegs.has_key(key))
            jpegs.set(key, i);
    }

    var paired = new bool[import_list.size];
    for (int i = 0; i < import_list.size; i++) {
        Src current = import_list.get(i);
        if (current.get_file_format() != Fmt.RAW)
            continue;
        string name;
        string ext;
        disassemble_filename(current.get_filename(), out name, out ext);
        string key = current.folder + "/" + name;
        int j;
        if (jpegs.unset(key, out j)) {          // each JPEG goes to one RAW file only
            current.set_associated(import_list.get(j));
            paired[j] = true;
        }
    }

    var kept = new Gee.ArrayList<Src>();
    for (int i = 0; i < import_list.size; i++) {
        if (!paired[i])
            kept.add(import_list.get(i));
    }
    import_list.clear();
    import_list.add_all(kept);
}

// ---- proposed 3: partition by (folder, name before the extension), then decide per bucket ----
string pair_key(Src s) {
    string name;
    string ext;
    disassemble_filename(s.get_filename(), out name, out ext);
    return s.folder + "/" + name;
}

// What to do with the files that share one name. This is the whole pairing rule, and it does not
// depend on any other file: the first RAW file takes the first JPEG, the rest stay as they are.
void pair_bucket(Gee.List<Src> bucket, Gee.Set<Src> paired_jpegs) {
    Src? raw = null;
    Src? jpeg = null;
    foreach (Src s in bucket) {
        if (raw == null && s.get_file_format() == Fmt.RAW)
            raw = s;
        else if (jpeg == null && s.get_file_format() == Fmt.JFIF)
            jpeg = s;
    }
    if (raw != null && jpeg != null) {
        raw.set_associated(jpeg);
        paired_jpegs.add(jpeg);
    }
}

void match_bucket(Gee.ArrayList<Src> import_list) {
    var buckets = new Gee.HashMap<string, Gee.ArrayList<Src>>();
    foreach (Src s in import_list) {
        string key = pair_key(s);
        var bucket = buckets.get(key);
        if (bucket == null) {
            bucket = new Gee.ArrayList<Src>();
            buckets.set(key, bucket);
        }
        bucket.add(s);
    }

    var paired_jpegs = new Gee.HashSet<Src>();
    foreach (var bucket in buckets.values)
        pair_bucket(bucket, paired_jpegs);

    var kept = new Gee.ArrayList<Src>();
    foreach (Src s in import_list) {
        if (!paired_jpegs.contains(s))
            kept.add(s);
    }
    import_list.clear();
    import_list.add_all(kept);
}

delegate void Matcher(Gee.ArrayList<Src> list);

Gee.ArrayList<Src> make_list(int pairs, string raw_ext, bool raw_first, int unpaired_every) {
    var list = new Gee.ArrayList<Src>();
    for (int i = 0; i < pairs; i++) {
        string base_name = "IMG_%06d".printf(i);
        var raw = new Src("%s.%s".printf(base_name, raw_ext), Fmt.RAW);
        var jpg = new Src("%s.JPG".printf(base_name), Fmt.JFIF);
        if (unpaired_every > 0 && i % unpaired_every == 0) {
            list.add(raw);
            list.add(new Src("%s_x.JPG".printf(base_name), Fmt.JFIF));
        } else if (raw_first) {
            list.add(raw); list.add(jpg);
        } else {
            list.add(jpg); list.add(raw);
        }
    }
    return list;
}

string describe(Gee.ArrayList<Src> list) {
    var sb = new StringBuilder();
    foreach (var s in list)
        sb.append("%s/%s>%s;".printf(s.folder, s.filename, (s.associated != null) ? s.associated.filename : "-"));
    return sb.str;
}

Gee.ArrayList<Src> copy_list(Gee.ArrayList<Src> src) {
    var c = new Gee.ArrayList<Src>();
    foreach (var s in src) {
        var n = new Src(s.filename, s.fmt);
        n.folder = s.folder;
        c.add(n);
    }
    return c;
}

double time_it(Matcher m, Gee.ArrayList<Src> list) {
    int64 t0 = get_monotonic_time();
    m(list);
    return (get_monotonic_time() - t0) / 1000.0;   // ms
}

int main(string[] args) {
    // same answers?
    string[] cases = { "CR2 first", "NEF last", "CR2 first, some unpaired", "NEF last, some unpaired" };
    for (int c = 0; c < 4; c++) {
        var base_list = make_list(2000, (c % 2 == 0) ? "CR2" : "NEF", c % 2 == 0, (c >= 2) ? 7 : 0);
        var h = copy_list(base_list); var b = copy_list(base_list);
        match_hash(h); match_bucket(b);
        print("sorted, %-26s: add/remove == buckets: %s\n", cases[c], (describe(h) == describe(b)) ? "yes" : "NO");
    }
    var rnd = new Rand.with_seed(7);
    int differ = 0;
    for (int t = 0; t < 2000; t++) {
        // a shuffled list with repeated stems, JPEG variants and two RAW formats
        var arr = new Gee.ArrayList<Src>();
        for (int i = 0; i < 4; i++) {
            arr.add(new Src("IMG_%d.NEF".printf(i), Fmt.RAW));
            arr.add(new Src("IMG_%d.JPG".printf(i), Fmt.JFIF));
            if (i % 2 == 0) arr.add(new Src("IMG_%d.JPEG".printf(i), Fmt.JFIF));
            if (i % 3 == 0) arr.add(new Src("IMG_%d.DNG".printf(i), Fmt.RAW));
        }
        var items = arr.to_array();
        for (int k = items.length - 1; k > 0; k--) {
            int j = rnd.int_range(0, k + 1);
            var tmp = items[k]; items[k] = items[j]; items[j] = tmp;
        }
        var l = new Gee.ArrayList<Src>();
        foreach (var s in items) l.add(s);
        var h = copy_list(l); var b = copy_list(l);
        match_hash(h); match_bucket(b);
        if (describe(h) != describe(b)) differ++;
    }
    print("shuffled, duplicate stems (two JPEG names, two RAW formats): %d of 2000 differ\n\n", differ);

    print("%8s %8s | %10s %10s %10s | %s\n", "pairs", "files", "single", "add/remove", "buckets", "layout (ms)");
    stdout.flush();
    int[] sizes = { 3000, 6000, 12000, 24000, 48000 };
    for (int l = 0; l < 2; l++) {
        foreach (int n in sizes) {
            var base_list = make_list(n, (l == 0) ? "CR2" : "NEF", l == 0, 0);
            var a = copy_list(base_list); var h = copy_list(base_list); var b = copy_list(base_list);
            double ta = time_it(match_single_pass, a);
            double th = time_it(match_hash, h);
            double tb = time_it(match_bucket, b);
            print("%8d %8d | %10.1f %10.1f %10.1f | %s\n", n, n * 2, ta, th, tb, (l == 0) ? "RAW first" : "JPEG first");
            stdout.flush();
        }
    }
    return 0;
}
