// What the main thread would do per file if workers wrote into a staging directory and the main
// thread named, renamed and registered: make the date folder, claim the final name (as
// claim_file() does, File.create), rename the staged file onto it; and the same for the associated
// file or the development, and three thumbnail renames. Timed per file.
//
//   renamebench ROOT MODE N PREFILL STRATEGY MASTER_KB SECOND_KB
//   STRATEGY: replace (claim an empty file, rename over it: what claim_file() gives) or link (link() to the
//   final name, which fails if it exists, then unlink() the staged name: nothing is renamed over a file)
//   MODE: jpeg (1 master + 3 thumbnails), pair (RAW + camera JPEG + 3), rawdev (RAW + development + 3)

bool claim_file(File file) throws Error {
    try {
        file.create(FileCreateFlags.NONE, null);
        return true;
    } catch (Error err) {
        if (!(err is IOError.EXISTS))
            throw err;
        return false;
    }
}

File? generate_unique_file(File dir, string basename) throws Error {
    File file = dir.get_child(basename);
    if (claim_file(file))
        return file;
    int dot = basename.last_index_of_char('.');
    string name = basename.substring(0, dot), ext = basename.substring(dot + 1);
    for (int ctr = 1; ctr < int.MAX; ctr++) {
        file = dir.get_child("%s_%d.%s".printf(name, ctr, ext));
        if (claim_file(file))
            return file;
    }
    return null;
}

File date_dir(File library, DateTime tm) throws Error {
    File dir = File.new_for_path(library.get_path() + "/" + tm.format("%Y/%m/%d"));
    try {
        dir.make_directory_with_parents(null);
    } catch (Error err) {
        if (!(err is IOError.EXISTS))
            throw err;
    }
    return dir;
}

uint8[] filler;

void stage(string path, int kb) throws Error {
    if (filler.length < kb * 1024) {
        filler = new uint8[kb * 1024];
        for (int i = 0; i < filler.length; i++)
            filler[i] = (uint8) (i * 31);
    }
    FileUtils.set_data(path, filler[0:kb * 1024]);
}

bool use_link = false;

// moves `staged` to a unique name for `basename` in `dir`
void move_unique(string staged, File dir, string basename) throws Error {
    if (!use_link) {
        File dest = generate_unique_file(dir, basename);
        FileUtils.rename(staged, dest.get_path());
        return;
    }
    int dot = basename.last_index_of_char('.');
    string name = basename.substring(0, dot), ext = basename.substring(dot + 1);
    for (int ctr = 0; ctr < int.MAX; ctr++) {
        string candidate = dir.get_child((ctr == 0) ? basename : "%s_%d.%s".printf(name, ctr, ext)).get_path();
        if (Posix.link(staged, candidate) == 0) {
            Posix.unlink(staged);
            return;
        }
        if (Posix.errno != Posix.EEXIST)
            throw new IOError.FAILED("link %s: %s", candidate, strerror(Posix.errno));
    }
}

int main(string[] args) {
    string root = args[1];
    string mode = args[2];
    int n = int.parse(args[3]);
    int prefill = int.parse(args[4]);
    use_link = args[5] == "link";
    int master_kb = int.parse(args[6]);
    int second_kb = int.parse(args[7]);

    try {
        File library = File.new_for_path(root + "/library");
        string staging = root + "/library/.shotwell-import/1";
        string thumb_staging = root + "/cache/.staging/1";
        DirUtils.create_with_parents(staging, 0755);
        DirUtils.create_with_parents(thumb_staging, 0755);
        string[] thumb_dirs = { root + "/cache/thumbs128", root + "/cache/thumbs360", root + "/cache/thumbs1024" };
        foreach (string d in thumb_dirs)
            DirUtils.create_with_parents(d, 0755);

        DateTime base_time = new DateTime.utc(2015, 1, 1, 12, 0, 0);

        // a library that has `prefill` photos already, 30 a day, and their thumbnails
        for (int i = 0; i < prefill; i++) {
            File dir = date_dir(library, base_time.add_days(i / 30));
            stage(dir.get_child("OLD_%07d.JPG".printf(i)).get_path(), 0);
            foreach (string d in thumb_dirs)
                stage("%s/thumb%016x.jpg".printf(d, i), 0);
        }

        Posix.sync();
        // what the workers wrote
        for (int i = 0; i < n; i++) {
            stage("%s/%d.master".printf(staging, i), master_kb);
            if (mode != "jpeg")
                stage("%s/%d.second".printf(staging, i), second_kb);
            for (int t = 0; t < 3; t++)
                stage("%s/%d.%d.jpg".printf(thumb_staging, i, t), 30);
        }
        // the prefill is on the disk (synced above); what the workers just wrote is not, as in an import

        // the new photos are taken later than the old ones, 30 a day
        DateTime new_time = base_time.add_days(prefill / 30 + 10);
        double[] us = new double[n];
        for (int i = 0; i < n; i++) {
            int64 start = get_monotonic_time();

            File dir = date_dir(library, new_time.add_days(i / 30));
            string master_name = (mode == "jpeg") ? "IMG_%05d.JPG".printf(i) : "IMG_%05d.CR2".printf(i);
            move_unique("%s/%d.master".printf(staging, i), dir, master_name);
            if (mode == "pair")
                move_unique("%s/%d.second".printf(staging, i), dir, "IMG_%05d.JPG".printf(i));
            else if (mode == "rawdev")
                move_unique("%s/%d.second".printf(staging, i), dir, "IMG_%05d_cr2_shotwell.jpg".printf(i));
            int64 id = prefill + i;
            for (int t = 0; t < 3; t++)
                FileUtils.rename("%s/%d.%d.jpg".printf(thumb_staging, i, t), "%s/thumb%016llx.jpg".printf(thumb_dirs[t], id));

            us[i] = (double) (get_monotonic_time() - start);
        }

        double total = 0;
        foreach (double v in us)
            total += v;
        Posix.qsort(us, n, sizeof(double), (a, b) => {
            double x = *((double*) a), y = *((double*) b);
            return (x < y) ? -1 : (x > y) ? 1 : 0;
        });
        stdout.printf("{\"mode\": \"%s\", \"strategy\": \"%s\", \"n\": %d, \"prefill\": %d, \"mean_us\": %.1f, \"p50_us\": %.1f, \"p90_us\": %.1f, \"p99_us\": %.1f, \"max_us\": %.1f}\n",
            mode, use_link ? "link" : "replace", n, prefill, total / n, us[n / 2], us[n * 9 / 10], us[n * 99 / 100], us[n - 1]);
    } catch (Error err) {
        stderr.printf("%s\n", err.message);
        return 1;
    }

    return 0;
}
