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

double time_matcher(int m, Gee.ArrayList<Src> list) {
    switch (m) {
        case 0: return time_it(match_current, list);
        case 1: return time_it(match_single_pass, list);
        case 2: return time_it(match_hash, list);
        default: return time_it(match_bucket, list);
    }
}

double median(double[] v) {
    var a = v;
    for (int i = 1; i < a.length; i++) {
        double x = a[i]; int j = i - 1;
        while (j >= 0 && a[j] > x) { a[j + 1] = a[j]; j--; }
        a[j + 1] = x;
    }
    return a[a.length / 2];
}

int main(string[] args) {
    int[] file_counts = { 100, 1000, 10000 };
    int[] reps = { 101, 51, 11 };
    string[] layouts = { "RAW first (.CR2 then .JPG)", "JPEG first (.JPG then .NEF)", "mixed: unpaired files every 7th shot" };
    string[] names = { "current", "single pass", "hash add/remove", "hash buckets" };

    for (int l = 0; l < 3; l++) {
        print("\n%s\n%8s | %12s %12s %16s %14s   (median of N runs, microseconds)\n", layouts[l], "files", names[0], names[1], names[2], names[3]);
        for (int f = 0; f < 3; f++) {
            int pairs = file_counts[f] / 2;
            var times = new double[4, 101];
            for (int r = 0; r < reps[f]; r++) {
                var base_list = make_list(pairs, (l == 1) ? "NEF" : "CR2", l != 1, (l == 2) ? 7 : 0);
                for (int m = 0; m < 4; m++) {
                    var copy = copy_list(base_list);
                    times[m, r] = time_matcher(m, copy) * 1000.0;
                }
            }
            double[] med = new double[4];
            for (int m = 0; m < 4; m++) {
                var v = new double[reps[f]];
                for (int r = 0; r < reps[f]; r++) v[r] = times[m, r];
                med[m] = median(v);
            }
            print("%8d | %12.0f %12.0f %16.0f %14.0f   (N=%d)\n", file_counts[f], med[0], med[1], med[2], med[3], reps[f]);
            stdout.flush();
        }
    }
    return 0;
}
