// Isolated benchmark of auto_match_raw_jpeg: the current algorithm (copied from
// src/camera/ImportPage.vala) against a single-pass one. No Shotwell code is involved
// except disassemble_filename() and find_last_offset(), copied from src/util.

enum Fmt { RAW, JFIF, OTHER }

class Src : Object {
    public string filename;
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

// ---- inputs ----
delegate void Matcher(Gee.ArrayList<Src> list);

Gee.ArrayList<Src> make_list(int pairs, string raw_ext, bool raw_first, int unpaired_every) {
    var list = new Gee.ArrayList<Src>();
    for (int i = 0; i < pairs; i++) {
        string base_name = "IMG_%06d".printf(i);
        var raw = new Src("%s.%s".printf(base_name, raw_ext), Fmt.RAW);
        var jpg = new Src("%s.JPG".printf(base_name), Fmt.JFIF);
        if (unpaired_every > 0 && i % unpaired_every == 0) {
            // an unpaired RAW and an unpaired JPEG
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
        sb.append("%s>%s;".printf(s.filename, (s.associated != null) ? s.associated.filename : "-"));
    return sb.str;
}

double time_it(Matcher m, Gee.ArrayList<Src> list) {
    int64 t0 = get_monotonic_time();
    m(list);
    return (get_monotonic_time() - t0) / 1000.0;   // ms
}

int main(string[] args) {
    // 1. same result on sorted listings (RAW first, JPEG first, with unpaired files)
    string[] cases = { "CR2 first", "NEF last", "CR2 first, some unpaired", "NEF last, some unpaired" };
    bool all_same = true;
    for (int c = 0; c < 4; c++) {
        var a = make_list(2000, (c % 2 == 0) ? "CR2" : "NEF", c % 2 == 0, (c >= 2) ? 7 : 0);
        var b = make_list(2000, (c % 2 == 0) ? "CR2" : "NEF", c % 2 == 0, (c >= 2) ? 7 : 0);
        match_current(a);
        match_single_pass(b);
        bool same = describe(a) == describe(b);
        all_same = all_same && same;
        print("same result, %-26s: %s (%d items left)\n", cases[c], same ? "yes" : "NO", a.size);
    }

    // 2. random neighbours: how often do the two differ?
    var rnd = new Rand.with_seed(42);
    int diffs = 0, trials = 300;
    for (int t = 0; t < trials; t++) {
        var base_list = make_list(30, "NEF", false, 5);
        var arr = base_list.to_array();
        for (int k = arr.length - 1; k > 0; k--) {         // a random shuffle
            int j = rnd.int_range(0, k + 1);
            var tmp = arr[k]; arr[k] = arr[j]; arr[j] = tmp;
        }
        var a = new Gee.ArrayList<Src>(); var b = new Gee.ArrayList<Src>();
        // two independent copies of the items, so that set_associated() does not mix them up
        foreach (var s in arr) { a.add(new Src(s.filename, s.fmt)); b.add(new Src(s.filename, s.fmt)); }
        match_current(a);
        match_single_pass(b);
        if (describe(a) != describe(b))
            diffs++;
    }
    print("random order, 60-file lists: %d of %d differ\n\n", diffs, trials);

    // 3. time
    print("%8s %8s | %12s %12s | %s\n", "pairs", "files", "current ms", "single ms", "layout");
    int[] sizes = { 500, 1000, 2000, 4000, 6000, 12000 };
    string[] layouts = { "RAW first (CR2)", "JPEG first (NEF)" };
    for (int l = 0; l < 2; l++) {
        foreach (int n in sizes) {
            double best_a = double.MAX, best_b = double.MAX;
            for (int rep = 0; rep < 3; rep++) {
                var a = make_list(n, (l == 0) ? "CR2" : "NEF", l == 0, 0);
                var b = make_list(n, (l == 0) ? "CR2" : "NEF", l == 0, 0);
                best_a = double.min(best_a, time_it(match_current, a));
                best_b = double.min(best_b, time_it(match_single_pass, b));
            }
            print("%8d %8d | %12.1f %12.1f | %s\n", n, n * 2, best_a, best_b, layouts[l]);
        }
    }
    return all_same ? 0 : 1;
}
