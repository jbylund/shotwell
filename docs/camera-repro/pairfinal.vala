// The two map versions in the form they would have in ImportPage.vala, with stand-in types that
// have the same names and methods as the real ones, run against the current code on a set of cases.

enum PhotoFileFormat { RAW, JFIF, PNG }

abstract class ImportSource : Object {
    private string filename;
    private string? fulldir;
    protected ImportSource(string? fulldir, string filename) { this.fulldir = fulldir; this.filename = filename; }
    public string get_filename() { return filename; }
    public string? get_fulldir() { return fulldir; }
}
class PhotoImportSource : ImportSource {
    private PhotoFileFormat format;
    private PhotoImportSource? associated = null;
    public PhotoImportSource(string? fulldir, string filename, PhotoFileFormat format) { base(fulldir, filename); this.format = format; }
    public PhotoFileFormat get_file_format() { return format; }
    public void set_associated(PhotoImportSource? a) { associated = a; }
    public PhotoImportSource? get_associated() { return associated; }
}
class VideoImportSource : ImportSource {
    public VideoImportSource(string? fulldir, string filename) { base(fulldir, filename); }
}

long find_last_offset(string str, char c) {
    long offset = str.length;
    while (--offset >= 0) { if (str[offset] == c) return offset; }
    return -1;
}
void disassemble_filename(string basename, out string name, out string ext) {
    long offset = find_last_offset(basename, '.');
    if (offset <= 0) { name = basename; ext = null; } else { name = basename.substring(0, offset); ext = basename.substring(offset + 1, -1); }
}

class Pairing : Object {
    // ======================= current =======================
    public void current(Gee.ArrayList<ImportSource> import_list) {
        for (int i = 0; i < import_list.size; i++) {
            PhotoImportSource? current = import_list.get(i) as PhotoImportSource;
            PhotoImportSource? next = (i + 1 < import_list.size) ?
                import_list.get(i + 1) as PhotoImportSource : null;
            PhotoImportSource? prev = (i > 0) ?
                import_list.get(i - 1) as PhotoImportSource : null;
            if (current != null && current.get_file_format() == PhotoFileFormat.RAW) {
                string current_name;
                string ext;
                disassemble_filename(current.get_filename(), out current_name, out ext);
                PhotoImportSource? associated = null;
                if (next != null && next.get_file_format() == PhotoFileFormat.JFIF) {
                    string next_name;
                    disassemble_filename(next.get_filename(), out next_name, out ext);
                    if (next_name == current_name)
                        associated = next;
                }
                if (prev != null && prev.get_file_format() == PhotoFileFormat.JFIF) {
                    string prev_name;
                    disassemble_filename(prev.get_filename(), out prev_name, out ext);
                    if (prev_name == current_name)
                        associated = prev;
                }
                if (associated != null) {
                    current.set_associated(associated);
                    if (!import_list.remove(associated))
                        current.set_associated(null);
                }
            }
        }
    }

    // ======================= shared by both map versions =======================
    // What a RAW file and its JPEG have in common: the folder on the camera, and the name without
    // the extension. Photos in a folder that cannot be read have no key and are not paired.
    private static string? get_pair_key(PhotoImportSource photo) {
        string? fulldir = photo.get_fulldir();
        if (fulldir == null)
            return null;

        string name;
        string ext;
        disassemble_filename(photo.get_filename(), out name, out ext);

        return "%s/%s".printf(fulldir, name);
    }

    // The list without the JPEGs that were paired, in the same order.
    private static void remove_paired(Gee.ArrayList<ImportSource> import_list, Gee.Set<ImportSource> paired) {
        var kept = new Gee.ArrayList<ImportSource>();
        foreach (var source in import_list) {
            if (!paired.contains(source))
                kept.add(source);
        }

        import_list.clear();
        import_list.add_all(kept);
    }

    // ======================= A: add to a map, remove from it as the RAW files take them =======================
    public void add_remove(Gee.ArrayList<ImportSource> import_list) {
        // The first JPEG of each name.
        var jpegs = new Gee.HashMap<string, PhotoImportSource>();
        foreach (var source in import_list) {
            var photo = source as PhotoImportSource;
            if (photo == null || photo.get_file_format() != PhotoFileFormat.JFIF)
                continue;

            string? key = get_pair_key(photo);
            if (key != null && !jpegs.has_key(key))
                jpegs.set(key, photo);
        }

        // Each RAW file takes the JPEG of its name. A JPEG that has been taken is out of the map,
        // so it goes to one RAW file only.
        var paired = new Gee.HashSet<ImportSource>();
        foreach (var source in import_list) {
            var photo = source as PhotoImportSource;
            if (photo == null || photo.get_file_format() != PhotoFileFormat.RAW)
                continue;

            string? key = get_pair_key(photo);
            PhotoImportSource? jpeg = null;
            if (key != null && jpegs.unset(key, out jpeg)) {
                photo.set_associated(jpeg);
                paired.add(jpeg);
            }
        }

        remove_paired(import_list, paired);
    }

    // ======================= B: group by name, then decide for each group =======================
    // The rule: the first RAW file of a name takes the first JPEG of that name.
    // Returns the JPEG that was taken, or null if there was no pair.
    private static PhotoImportSource? pair_up(Gee.List<PhotoImportSource> same_name) {
        PhotoImportSource? raw = null;
        PhotoImportSource? jpeg = null;
        foreach (var photo in same_name) {
            if (raw == null && photo.get_file_format() == PhotoFileFormat.RAW)
                raw = photo;
            else if (jpeg == null && photo.get_file_format() == PhotoFileFormat.JFIF)
                jpeg = photo;
        }

        if (raw == null || jpeg == null)
            return null;

        raw.set_associated(jpeg);

        return jpeg;
    }

    public void buckets(Gee.ArrayList<ImportSource> import_list) {
        // Group the photos by name.
        var by_name = new Gee.HashMap<string, Gee.List<PhotoImportSource>>();
        foreach (var source in import_list) {
            var photo = source as PhotoImportSource;
            if (photo == null)
                continue;

            string? key = get_pair_key(photo);
            if (key == null)
                continue;

            var same_name = by_name.get(key);
            if (same_name == null) {
                same_name = new Gee.ArrayList<PhotoImportSource>();
                by_name.set(key, same_name);
            }
            same_name.add(photo);
        }

        // Decide for each name.
        var paired = new Gee.HashSet<ImportSource>();
        foreach (var same_name in by_name.values) {
            var jpeg = pair_up(same_name);
            if (jpeg != null)
                paired.add(jpeg);
        }

        remove_paired(import_list, paired);
    }
}

// ---------------- the cases ----------------
delegate void Algorithm(Gee.ArrayList<ImportSource> list);

class Case : Object {
    public string title;
    public Gee.ArrayList<ImportSource> items = new Gee.ArrayList<ImportSource>();
    public Case(string title) { this.title = title; }
    public Case raw(string dir, string name) { items.add(new PhotoImportSource(dir, name, PhotoFileFormat.RAW)); return this; }
    public Case jpg(string dir, string name) { items.add(new PhotoImportSource(dir, name, PhotoFileFormat.JFIF)); return this; }
    public Case png(string dir, string name) { items.add(new PhotoImportSource(dir, name, PhotoFileFormat.PNG)); return this; }
    public Case vid(string dir, string name) { items.add(new VideoImportSource(dir, name)); return this; }
    public Case raw_null_dir(string name) { items.add(new PhotoImportSource(null, name, PhotoFileFormat.RAW)); return this; }
    public Case jpg_null_dir(string name) { items.add(new PhotoImportSource(null, name, PhotoFileFormat.JFIF)); return this; }
}

string outcome(Gee.ArrayList<ImportSource> list) {
    var sb = new StringBuilder();
    foreach (var s in list) {
        var p = s as PhotoImportSource;
        if (p != null && p.get_associated() != null)
            sb.append("%s+%s ".printf(p.get_filename(), p.get_associated().get_filename()));
    }
    return "left %d; pairs: %s".printf(list.size, (sb.len == 0) ? "none" : sb.str.strip());
}

Case[] make_cases() {
    string d1 = "cam/DCIM/100OLYMP", d2 = "cam/DCIM/101OLYMP";
    return {
        new Case("RAW then JPEG, neighbours").raw(d1, "P1.ORF").jpg(d1, "P1.JPG").raw(d1, "P2.ORF").jpg(d1, "P2.JPG"),
        new Case("JPEG then RAW, neighbours").jpg(d1, "P1.JPG").raw(d1, "P1.ORF").jpg(d1, "P2.JPG").raw(d1, "P2.ORF"),
        new Case("unpaired RAW and unpaired JPEG").raw(d1, "P1.ORF").jpg(d1, "P2.JPG").raw(d1, "P3.ORF"),
        new Case("pair with another file in between").raw(d1, "P1.ORF").jpg(d1, "P9.JPG").jpg(d1, "P1.JPG"),
        new Case("same name in two folders, next to each other").jpg(d1, "P1.JPG").raw(d2, "P1.ORF"),
        new Case("same name in two folders, both paired").raw(d1, "P1.ORF").jpg(d1, "P1.JPG").raw(d2, "P1.ORF").jpg(d2, "P1.JPG"),
        new Case("one RAW, two JPEG files (.JPG and .JPEG)").raw(d1, "P1.ORF").jpg(d1, "P1.JPG").jpg(d1, "P1.JPEG"),
        new Case("two RAW files (.ORF, .DNG), one JPEG").raw(d1, "P1.ORF").raw(d1, "P1.DNG").jpg(d1, "P1.JPG"),
        new Case("video and PNG with the same name").vid(d1, "P1.MOV").png(d1, "P1.PNG").raw(d1, "P1.ORF").jpg(d1, "P1.JPG"),
        new Case("folder that cannot be read").raw_null_dir("P1.ORF").jpg_null_dir("P1.JPG"),
        new Case("name differs by case (p1.jpg, P1.ORF)").raw(d1, "P1.ORF").jpg(d1, "p1.jpg"),
        new Case("extension differs by case (P1.jpg, P1.ORF)").raw(d1, "P1.ORF").jpg(d1, "P1.jpg"),
        new Case("name with dots (a.b.ORF, a.b.JPG)").raw(d1, "a.b.ORF").jpg(d1, "a.b.JPG"),
        new Case("RAW, other RAW, JPEG of the second").raw(d1, "P1.ORF").raw(d1, "P2.ORF").jpg(d1, "P2.JPG"),
        new Case("JPEG of the first, RAW, RAW (JPEG before)").jpg(d1, "P1.JPG").raw(d1, "P1.ORF").raw(d1, "P2.ORF").jpg(d1, "P2.JPG")
    };
}

int main(string[] args) {
    var pairing = new Pairing();
    string[] names = { "current", "A add/remove", "B buckets" };
    var cases = make_cases();
    int differ_ab = 0;
    foreach (var c in cases) {
        string[] results = new string[3];
        for (int a = 0; a < 3; a++) {
            // a fresh copy of the items for each algorithm
            var list = new Gee.ArrayList<ImportSource>();
            foreach (var s in c.items) {
                var p = s as PhotoImportSource;
                if (p != null) list.add(new PhotoImportSource(p.get_fulldir(), p.get_filename(), p.get_file_format()));
                else list.add(new VideoImportSource(s.get_fulldir(), s.get_filename()));
            }
            switch (a) {
                case 0: pairing.current(list); break;
                case 1: pairing.add_remove(list); break;
                default: pairing.buckets(list); break;
            }
            results[a] = outcome(list);
        }
        if (results[1] != results[2]) differ_ab++;
        print("%s\n", c.title);
        print("    current     : %s\n    A add/remove: %s\n    B buckets   : %s%s\n", results[0], results[1], results[2],
            (results[1] == results[2]) ? "" : "   <-- A and B differ");
    }
    print("\nA and B differ in %d of %d cases\n", differ_ab, cases.length);
    return 0;
}
