// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// The listing of an import (ImportList) with the stubs of ImportListStubs.vala: the two ways a file of the listing is
// not imported, and the RAW+JPEG pairs. A job that fails to be listed, and a listing that is cancelled, give failures
// and no request; nothing is made, so nothing is undone or handed over. BatchImport reports each failure as it reports
// the committer's. The listing pairs the files that it finds itself, and a download as its job is paired.

class TestJob : BatchImportJob {
    private string path;
    private bool folder;
    // prepare() fails
    public bool fails = false;
    // prepare() cancels the listing
    public Cancellable? cancels = null;
    // a download, as a camera's file is
    public bool is_download = false;
    public TestJob? paired = null;

    public TestJob(string path, bool folder = false) {
        this.path = path;
        this.folder = folder;
    }

    public override string get_dest_identifier() {
        return path;
    }

    public override string get_source_identifier() {
        return path;
    }

    public override bool is_directory() {
        return folder;
    }

    public override string get_basename() {
        return Path.get_basename(path);
    }

    public override string get_path() {
        return Path.get_dirname(path);
    }

    public override bool determine_file_size(out uint64 filesize, out File file_or_dir) {
        filesize = folder ? 0 : 100;
        file_or_dir = File.new_for_path(path);

        return true;
    }

    public override bool downloads() {
        return is_download;
    }

    public override BatchImportJob? get_paired_job() {
        return paired;
    }

    public override bool prepare(out File file_to_import, out bool copy_to_library, Cancellable? cancellable = null)
        throws Error {
        file_to_import = File.new_for_path(path);
        copy_to_library = false;
        if (cancels != null)
            cancels.cancel();

        return !fails;
    }
}

Gee.List<BatchImportJob> jobs_of(BatchImportJob[] jobs) {
    Gee.List<BatchImportJob> list = new Gee.ArrayList<BatchImportJob>();
    foreach (BatchImportJob job in jobs)
        list.add(job);

    return list;
}

// ImportList's warning for a failure, after the file and line of the message
void expect_failure(string path) {
    Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Import failure %s:*".printf(path));
}

void main(string[] args) {
    Test.init(ref args);

    Test.add_func("/import-list/listed", () => {
        ImportList list = new ImportList(jobs_of({ new TestJob("/card/a.jpg") }), null);

        assert(list.failures.size == 0);
        assert(list.requests.size == 1);
        assert(list.total_bytes == 100);
    });

    Test.add_func("/import-list/job-fails", () => {
        TestJob failing = new TestJob("/card/b.jpg");
        failing.fails = true;
        expect_failure("/card/b.jpg");
        ImportList list = new ImportList(jobs_of({ failing, new TestJob("/card/c.jpg") }), null);
        Test.assert_expected_messages();

        assert(list.failures.size == 1);
        assert(list.failures[0].job == failing);
        assert(list.failures[0].result == ImportResult.FILE_ERROR);
        // the job after it is listed
        assert(list.requests.size == 1);
        assert(list.requests[0].get_path() == "/card/c.jpg");
    });

    Test.add_func("/import-list/folder-fails", () => {
        string missing = Path.build_filename(Environment.get_tmp_dir(), "import-list-test-missing-%d".printf(
            Random.int_range(0, int.MAX)));
        Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Import error*%s*".printf(missing));
        ImportList list = new ImportList(jobs_of({ new TestJob(missing, true) }), null);
        Test.assert_expected_messages();

        assert(list.failures.size == 1);
        assert(list.failures[0].result == ImportResult.FILE_ERROR);
        assert(list.failures[0].errmsg != null);
        assert(list.requests.size == 0);
    });

    Test.add_func("/import-list/refused", () => {
        expect_failure("/card/notes.txt");
        ImportList list = new ImportList(jobs_of({ new TestJob("/card/notes.txt"), new TestJob("/card/d.jpg") }),
            null);
        Test.assert_expected_messages();

        assert(list.failures.size == 1);
        assert(list.failures[0].result == ImportResult.NOT_AN_IMAGE);
        assert(list.requests.size == 1);
        // a refused file's bytes are not in the progress
        assert(list.total_bytes == 100);
    });

    Test.add_func("/import-list/cancelled-before", () => {
        Cancellable cancellable = new Cancellable();
        cancellable.cancel();
        foreach (string path in new string[] { "/card/e.jpg", "/card/f.jpg" })
            expect_failure(path);
        ImportList list = new ImportList(jobs_of({ new TestJob("/card/e.jpg"), new TestJob("/card/f.jpg") }),
            cancellable);
        Test.assert_expected_messages();

        // every job is reported as cancelled, and none is listed
        assert(list.failures.size == 2);
        foreach (BatchImportResult result in list.failures)
            assert(result.result == ImportResult.USER_ABORT);
        assert(list.requests.size == 0);
    });

    Test.add_func("/import-list/cancelled-while-listing", () => {
        Cancellable cancellable = new Cancellable();
        TestJob cancelling = new TestJob("/card/g.jpg");
        cancelling.cancels = cancellable;
        ImportList list = new ImportList(jobs_of({ cancelling, new TestJob("/card/h.jpg") }), cancellable);

        // the job that was being listed is listed; the listing stops before the next one
        assert(list.failures.size == 0);
        assert(list.requests.size == 1);
        assert(list.requests[0].get_path() == "/card/g.jpg");
    });

    Test.add_func("/import-list/cancelled-before-it-runs", () => {
        Cancellable cancellable = new Cancellable();
        cancellable.cancel();
        expect_failure("/card/i.jpg");
        MainLoop loop = new MainLoop();
        int calls = 0;
        bool was_cancelled = false;
        ImportList? listed = null;
        uint guard = Timeout.add_seconds(10, () => {
            error("the listing gave no list");
        });
        ImportList.start(new Object(), jobs_of({ new TestJob("/card/i.jpg") }), cancellable, (list, cancelled) => {
            calls++;
            listed = list;
            was_cancelled = cancelled;
            loop.quit();
        }, () => {
            return true;
        });
        loop.run();
        Source.remove(guard);
        Test.assert_expected_messages();

        // the list is given once, as cancelled, with every job reported as cancelled
        assert(calls == 1);
        assert(was_cancelled);
        assert(listed.failures.size == 1);
        assert(listed.failures[0].result == ImportResult.USER_ABORT);
        assert(listed.requests.size == 0);
    });

    Test.add_func("/import-list/files-paired", () => {
        ImportList list = new ImportList(jobs_of({ new TestJob("/card/p.cr2"), new TestJob("/card/p.jpg") }), null);

        assert(list.requests.size == 1);
        assert(list.requests[0].member_count == 2);
        assert(list.requests[0].jpeg_file.get_path() == "/card/p.jpg");
        assert(list.total_bytes == 200);
    });

    // a download is paired as its job is, and not by its name
    Test.add_func("/import-list/paired-job", () => {
        TestJob raw = new TestJob("/card/q.cr2");
        raw.is_download = true;
        raw.paired = new TestJob("/card/q.jpg");
        raw.paired.is_download = true;
        TestJob alone = new TestJob("/card/r.cr2");
        alone.is_download = true;
        TestJob other = new TestJob("/card/r.jpg");
        other.is_download = true;
        ImportList list = new ImportList(jobs_of({ raw, alone, other }), null);

        assert(list.failures.size == 0);
        assert(list.requests.size == 3);
        assert(list.requests[0].member_count == 2);
        assert(list.requests[0].jpeg_file.get_path() == "/card/q.jpg");
        assert(list.requests[1].member_count == 1);
        assert(list.requests[2].member_count == 1);
        assert(list.total_bytes == 400);
    });

    Test.add_func("/import-list/paired-job-cancelled", () => {
        Cancellable cancellable = new Cancellable();
        cancellable.cancel();
        TestJob raw = new TestJob("/card/s.cr2");
        raw.is_download = true;
        raw.paired = new TestJob("/card/s.jpg");
        raw.paired.is_download = true;
        foreach (string path in new string[] { "/card/s.cr2", "/card/s.jpg" })
            expect_failure(path);
        ImportList list = new ImportList(jobs_of({ raw }), cancellable);
        Test.assert_expected_messages();

        // each job of the pair is reported as cancelled
        assert(list.failures.size == 2);
        assert(list.failures[0].job == raw);
        assert(list.failures[1].job == raw.paired);
        assert(list.requests.size == 0);
    });

    Test.run();
}
