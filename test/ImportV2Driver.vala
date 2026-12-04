// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// A headless import made of the real parts of the v2 pipeline (src/import/): the readers, the workers, the
// reorder buffer, FileFacts, JpegAnalyzer; the thumbnails are written to a directory and the rows go to a
// PhotoTable with the schema and the indexes of the application, 500 to a transaction. It is what the
// prototype of docs/import-pipeline-prototype did in one function, and says what the structure costs.
//
//   import-v2-driver [--readers N] [--workers N] [--budget-mb N] [--no-write] [--no-db] [--copy] LIST OUTDIR
//
// LIST is a file with one path of a JPEG in each line.

const string SCHEMA =
    "CREATE TABLE PhotoTable (id INTEGER PRIMARY KEY, filename TEXT UNIQUE NOT NULL, width INTEGER, height INTEGER, " +
    "filesize INTEGER, timestamp INTEGER, exposure_time INTEGER, orientation INTEGER, original_orientation INTEGER, " +
    "import_id INTEGER, event_id INTEGER, transformations TEXT, md5 TEXT, thumbnail_md5 TEXT, exif_md5 TEXT, xxh3 TEXT, " +
    "thumbnail_xxh3 TEXT, time_created INTEGER, flags INTEGER DEFAULT 0, rating INTEGER DEFAULT 0, file_format INTEGER DEFAULT 0, " +
    "title TEXT, backlinks TEXT, time_reimported INTEGER, editable_id INTEGER DEFAULT -1, metadata_dirty INTEGER DEFAULT 0, " +
    "developer TEXT, develop_shotwell_id INTEGER DEFAULT -1, develop_camera_id INTEGER DEFAULT -1, develop_embedded_id INTEGER DEFAULT -1, " +
    "has_gps INTEGER DEFAULT -1, gps_lat REAL, gps_lon REAL, comment TEXT);" +
    "CREATE INDEX PhotoEventIDIndex ON PhotoTable (event_id);" +
    "CREATE INDEX PhotoTableMD5FormatV2 ON PhotoTable(md5, file_format);" +
    "CREATE INDEX PhotoTableThumbnailMD5Format ON PhotoTable(thumbnail_md5, file_format);" +
    "CREATE INDEX PhotoTableThumbnailMD5MD5 ON PhotoTable(thumbnail_md5, md5);" +
    "CREATE INDEX PhotoTableXxh3Format ON PhotoTable(xxh3, file_format);" +
    "CREATE INDEX PhotoTableThumbnailXxh3Format ON PhotoTable(thumbnail_xxh3, file_format);" +
    "CREATE INDEX PhotoTableLegacyFilesize ON PhotoTable(filesize) WHERE xxh3 IS NULL;";

bool opt_write = true;
bool opt_db = true;
bool opt_copy = false;
string out_dir;

// 512, 360 and 128 on the long side, the other side rounded to the nearest pixel
void size_rule(int width, int height, out int[] widths, out int[] heights) {
    int[] longs = { 512, 360, 128 };
    widths = new int[3];
    heights = new int[3];
    int previous_w = width, previous_h = height;
    for (int k = 0; k < 3; k++) {
        int w, h;
        if (width >= height) {
            w = longs[k];
            h = (int) ((double) height * longs[k] / width + 0.5);
        } else {
            h = longs[k];
            w = (int) ((double) width * longs[k] / height + 0.5);
        }
        if (w > previous_w || h > previous_h) {
            w = previous_w;
            h = previous_h;
        }
        widths[k] = w;
        heights[k] = h;
        previous_w = w;
        previous_h = h;
    }
}

// the source is the path of the one file of a unit; the record is not used: null
class DriverStages : ImportStages<string, JpegAnalysis, Object?> {
    public override int member_count(string path) {
        return 1;
    }

    public override string member_path(string path, int member) {
        return path;
    }

    public override JpegAnalysis analyze(ImportItem<string, JpegAnalysis, Object?> item) throws Error {
        return JpegAnalyzer.analyze(item.facts_of(0).contents, size_rule);
    }

    public override Object? write(ImportItem<string, JpegAnalysis, Object?> item, JpegAnalysis analysis) throws Error {
        int64 sequence = item.sequence;
        if (!opt_write)
            return null;

        int[] sizes = { 512, 360, 128 };
        for (int k = 0; k < analysis.thumbnails.length; k++) {
            string path = "%s/thumbs%d/%02x/%08lld.jpg".printf(out_dir, sizes[k], (int) (sequence & 0xff), sequence);
            FileUtils.set_data(path, analysis.thumbnails[k].jpeg.get_data());
        }

        if (opt_copy)
            FileUtils.set_data("%s/library/%02x/IMG_%08lld.JPG".printf(out_dir, (int) (sequence & 0xff), sequence), item.facts_of(0).contents.get_data());

        return null;
    }
}

int main(string[] args) {
    int readers = 4, workers = (int) get_num_processors(), budget_mb = 512;
    int ai = 1;
    for (; ai < args.length && args[ai].has_prefix("--"); ai++) {
        switch (args[ai]) {
            case "--readers": readers = int.parse(args[++ai]); break;
            case "--workers": workers = int.parse(args[++ai]); break;
            case "--budget-mb": budget_mb = int.parse(args[++ai]); break;
            case "--no-write": opt_write = false; break;
            case "--no-db": opt_db = false; break;
            case "--copy": opt_copy = true; break;
            default: stderr.printf("unknown option %s\n", args[ai]); return 2;
        }
    }
    if (args.length - ai != 2) {
        stderr.printf("usage: import-v2-driver [options] LIST OUTDIR\n");
        return 2;
    }
    out_dir = args[ai + 1];

    var items = new Gee.ArrayList<ImportItem<string, JpegAnalysis, Object?>>();
    try {
        string list;
        FileUtils.get_contents(args[ai], out list);
        foreach (string line in list.split("\n"))
            if (line.length > 0)
                items.add(new ImportItem<string, JpegAnalysis, Object?>(line));
    } catch (Error err) {
        stderr.printf("%s\n", err.message);
        return 1;
    }

    DirUtils.create_with_parents(out_dir, 0755);
    int[] sizes = { 512, 360, 128 };
    for (int h = 0; h < 256; h++) {
        foreach (int size in sizes)
            DirUtils.create_with_parents("%s/thumbs%d/%02x".printf(out_dir, size, h), 0755);
        DirUtils.create_with_parents("%s/library/%02x".printf(out_dir, h), 0755);
    }

    Sqlite.Database? db = null;
    Sqlite.Statement? insert = null;
    if (opt_db) {
        Sqlite.Database.open(Path.build_filename(out_dir, "photo.db"), out db);
        db.exec("PRAGMA synchronous=OFF");
        string errmsg;
        if (db.exec(SCHEMA, null, out errmsg) != Sqlite.OK) {
            stderr.printf("schema: %s\n", errmsg);
            return 1;
        }
        db.prepare_v2("INSERT INTO PhotoTable (filename,width,height,filesize,timestamp,exposure_time,orientation,original_orientation," +
            "import_id,event_id,xxh3,thumbnail_xxh3,time_created,file_format,flags,rating) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", -1, out insert);
    }

    ImportPipeline<string, JpegAnalysis, Object?> pipeline = new ImportPipeline<string, JpegAnalysis, Object?>(new DriverStages(), readers, workers, (int64) budget_mb << 20);
    int64 t0 = get_monotonic_time();
    pipeline.start(items);

    int ok = 0, failed = 0, in_batch = 0;
    int64 bytes = 0;
    try {
        for (;;) {
            ImportItem<string, JpegAnalysis, Object?>? outcome = pipeline.take_outcome();
            if (outcome == null)
                break;

            if (!outcome.is_success()) {
                failed++;
                stderr.printf("failed: %s: %s\n", outcome.source, outcome.error.message);
                continue;
            }

            ok++;
            FileFacts facts = outcome.facts_of(0);
            bytes += facts.size;
            if (db != null) {
                if (in_batch == 0)
                    db.exec("BEGIN");
                insert.reset();
                insert.bind_text(1, outcome.source);
                insert.bind_int(2, outcome.analysis.width);
                insert.bind_int(3, outcome.analysis.height);
                insert.bind_int64(4, facts.size);
                insert.bind_int64(5, facts.mtime);
                insert.bind_int64(6, facts.mtime);
                insert.bind_int(7, 1);
                insert.bind_int(8, 1);
                insert.bind_int(9, 1);
                insert.bind_int(10, 1);
                insert.bind_text(11, facts.hashes.xxh3);
                insert.bind_text(12, "");
                insert.bind_int64(13, (int64) time_t());
                insert.bind_int(14, 0);
                insert.bind_int(15, 0);
                insert.bind_int(16, 0);
                insert.step();
                if (++in_batch >= 500) {
                    db.exec("COMMIT");
                    in_batch = 0;
                }
            }
        }
    } catch (Error err) {
        stderr.printf("%s\n", err.message);
        return 1;
    }
    if (db != null && in_batch > 0)
        db.exec("COMMIT");
    pipeline.join();
    double seconds = (get_monotonic_time() - t0) / 1e6;

    print("%d files (%d failed), %d readers, %d workers%s%s%s: %.2f s = %.0f files/s, %.2f GB/s read\n", items.size, failed, readers, workers,
        opt_write ? "" : ", no-write", opt_db ? "" : ", no-db", opt_copy ? ", copy" : "", seconds, items.size / seconds, bytes / 1e9 / seconds);

    return failed == 0 ? 0 : 1;
}
