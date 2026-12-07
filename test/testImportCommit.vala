// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// The committer of an import (ImportCommit) with the library of ImportCommitStubs.vala: for each way an outcome of the
// pipeline goes, what is reported, what is undone and what is handed over. The two ways a file of the listing is not
// imported (it fails to be listed, or the listing is cancelled) come before there is a committer: testImportList.vala.

class TestJob : BatchImportJob {
    public override string get_source_identifier() {
        return "source";
    }
}

// One file of the import, as the pipeline gives it: a request, the read of its first member, and what was written
class Outcome {
    public ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item;
    // what the worker made: the copy, then a thumbnail
    public File copy;
    public File thumbnail;

    public Outcome(string dir, string name, int64 sequence, bool written = true) {
        ImportRequest request = new ImportRequest(new TestJob(), File.new_for_path("/card/" + name));
        item = new ImportItem<ImportRequest, ImportAnalysis, ImportWritten>(request);
        item.sequence = sequence;
        item.facts = { new FileFacts(1000, 0, new ContentHashes("hash-" + name, null), null) };
        copy = File.new_for_path(Path.build_filename(dir, name));
        thumbnail = File.new_for_path(Path.build_filename(dir, name + ".thumbnail"));
        if (!written)
            return;

        item.analysis = new ImportAnalysis();
        ImportMadeFiles made = new ImportMadeFiles();
        foreach (File file in new File[] { copy, thumbnail }) {
            made.add(file);
            try {
                FileUtils.set_contents(file.get_path(), "made");
            } catch (Error err) {
                error("%s", err.message);
            }
        }
        item.written = new ImportWritten((owned) made);
        item.written.files = { copy };
        item.written.thumbnails.backing = new BackingPhotoRow();
    }

    public bool made_is_there() {
        return copy.query_exists(null) || thumbnail.query_exists(null);
    }
}

// A committer and what it did
class Commit {
    public LibraryImportView library = new LibraryImportView();
    public ImportManifest manifest = new ImportManifest();
    public ImportHandOver handover = new ImportHandOver();
    public Cancellable cancellable = new Cancellable();
    public Cancellable stop = new Cancellable();
    public ImportCommit committer;
    public Gee.List<BatchImportResult> reported = new Gee.ArrayList<BatchImportResult>();
    public int progress = 0;
    public string dir;

    public Commit() {
        try {
            dir = DirUtils.make_tmp("shotwell-import-commit-XXXXXX");
        } catch (Error err) {
            error("%s", err.message);
        }
        committer = new ImportCommit(library, manifest, handover, cancellable, stop, true, true, report, progressed);
        DatabaseTable.reset();
    }

    private bool report(BatchImportResult result, uint64 size) {
        reported.add(result);

        return !result.result.is_nonuser_abort();
    }

    private void progressed(uint64 increment) {
        progress++;
    }

    // The one file that was reported, with `result`
    public BatchImportResult reported_once(ImportResult result) {
        assert(reported.size == 1);
        assert(reported[0].result == result);

        return reported[0];
    }
}

void add_tests() {
    Test.add_func("/import-commit/import", () => {
        Commit commit = new Commit();
        Outcome file = new Outcome(commit.dir, "a.cr2", 0);
        // the developer that the worker chose and made the development of
        RawDevelopment development = new RawDevelopment(RawDeveloper.EMBEDDED);
        file.item.written.raw_development = development;

        commit.committer.commit(file.item);

        // the row is made and handed over; it is reported with the hand-over (BatchImport.file_done())
        assert(commit.reported.size == 0);
        assert(commit.manifest.all.size == 1 && commit.manifest.all[0].result == ImportResult.SUCCESS);
        assert(commit.manifest.imported.size == 1);
        assert(commit.handover.sources.size == 1 && commit.handover.sources[0] == commit.manifest.imported[0]);
        assert(file.copy.query_exists(null) && file.thumbnail.query_exists(null));
        assert(commit.progress == 1);
        // the photo has the worker's development as it is, and its thumbnails are not made again
        LibraryPhoto photo = (LibraryPhoto) commit.manifest.imported[0];
        assert(photo.import_development == development);
        assert(photo.alterations == 0 && !photo.block_thumbnail_generation);
    });

    Test.add_func("/import-commit/failed", () => {
        Commit commit = new Commit();
        Outcome file = new Outcome(commit.dir, "a.jpg", 0);
        // written, and then refused for what is in it (its thumbnails could not be made)
        file.item.analysis.kind = ImportAnalysisKind.REFUSED;
        file.item.analysis.result = ImportResult.PIXBUF_CORRUPT_IMAGE;
        file.item.analysis.refused_file = file.copy;

        commit.committer.commit(file.item);

        BatchImportResult result = commit.reported_once(ImportResult.PIXBUF_CORRUPT_IMAGE);
        assert(result.file.equal(file.copy));
        assert(!file.made_is_there());
        assert(commit.handover.sources.size == 0 && commit.manifest.imported.size == 0);
        assert(!commit.stop.is_cancelled());
    });

    Test.add_func("/import-commit/exists", () => {
        Commit commit = new Commit();
        commit.library.duplicate_photo = true;
        commit.library.trashed_photo = null;
        Outcome file = new Outcome(commit.dir, "a.jpg", 0);

        commit.committer.commit(file.item);

        BatchImportResult result = commit.reported_once(ImportResult.PHOTO_EXISTS);
        assert(result.duplicate_of.photo_id == 5);
        assert(!file.made_is_there());
        assert(commit.handover.sources.size == 0 && commit.manifest.imported.size == 0);
    });

    Test.add_func("/import-commit/exists-offline", () => {
        Commit commit = new Commit();
        LibraryPhoto offline = new LibraryPhoto(File.new_for_path("/library/a.jpg"));
        commit.library.photo = offline;
        commit.library.photo_state = ImportLibraryState.OFFLINE;
        Outcome file = new Outcome(commit.dir, "a.jpg", 0);

        commit.committer.commit(file.item);

        // the photo that has the file is online again, and the file is reported as it
        BatchImportResult result = commit.reported_once(ImportResult.PHOTO_EXISTS);
        assert(result.duplicate_of.file.equal(offline.master));
        assert(offline.online);
        assert(!file.made_is_there());
    });

    Test.add_func("/import-commit/stopped", () => {
        Commit commit = new Commit();
        commit.cancellable.cancel();
        Outcome file = new Outcome(commit.dir, "a.jpg", 0);

        // written before the user stopped the import, taken after
        commit.committer.commit(file.item);

        BatchImportResult result = commit.reported_once(ImportResult.USER_ABORT);
        assert(result.file.equal(file.copy));
        assert(!file.made_is_there());
        assert(commit.handover.sources.size == 0 && commit.manifest.imported.size == 0);
    });

    Test.add_func("/import-commit/row-failed", () => {
        Commit commit = new Commit();
        Outcome file = new Outcome(commit.dir, "a.jpg", 0);
        LibraryPhoto.create_result = ImportResult.DATABASE_ERROR;

        commit.committer.commit(file.item);
        LibraryPhoto.create_result = ImportResult.SUCCESS;

        BatchImportResult result = commit.reported_once(ImportResult.DATABASE_ERROR);
        assert(result.file.equal(file.copy));
        assert(!file.made_is_there());
        assert(commit.handover.sources.size == 0 && commit.manifest.imported.size == 0);
        assert(!commit.stop.is_cancelled());
    });

    // The rows of a tick go in one transaction: the first outcome opens it and end_tick() commits it. A row that fails
    // (a constraint of its table) fails its file only; the files before it and after it in the tick are imported.
    Test.add_func("/import-commit/tick", () => {
        Commit commit = new Commit();
        Outcome a = new Outcome(commit.dir, "a.jpg", 0);
        Outcome b = new Outcome(commit.dir, "b.jpg", 1);
        Outcome c = new Outcome(commit.dir, "c.jpg", 2);
        LibraryPhoto.create_results = new Gee.ArrayQueue<ImportResult>();
        LibraryPhoto.create_results.offer(ImportResult.SUCCESS);
        LibraryPhoto.create_results.offer(ImportResult.DATABASE_ERROR);
        LibraryPhoto.create_results.offer(ImportResult.SUCCESS);

        commit.committer.commit(a.item);
        commit.committer.commit(b.item);
        commit.committer.commit(c.item);
        assert(LibraryPhoto.create_results.is_empty);
        assert(DatabaseTable.begun == 1 && DatabaseTable.committed == 0 && DatabaseTable.depth == 1);

        commit.committer.end_tick();
        assert(DatabaseTable.begun == 1 && DatabaseTable.committed == 1 && DatabaseTable.depth == 0);
        BatchImportResult result = commit.reported_once(ImportResult.DATABASE_ERROR);
        assert(result.file.equal(b.copy));
        assert(!b.made_is_there() && a.made_is_there() && c.made_is_there());
        assert(commit.manifest.imported.size == 2 && commit.handover.sources.size == 2);
        assert(((LibraryPhoto) commit.manifest.imported[0]).get_file().equal(a.copy));
        assert(((LibraryPhoto) commit.manifest.imported[1]).get_file().equal(c.copy));
        assert(!commit.stop.is_cancelled());

        // a tick that gave nothing commits nothing; the next outcome opens the next tick's transaction
        commit.committer.end_tick();
        assert(DatabaseTable.committed == 1);
        Outcome d = new Outcome(commit.dir, "d.jpg", 3);
        commit.committer.commit(d.item);
        assert(DatabaseTable.begun == 2 && DatabaseTable.depth == 1);
        commit.committer.end_tick();
        assert(DatabaseTable.committed == 2 && DatabaseTable.depth == 0);
    });

    Test.add_func("/import-commit/disk-full", () => {
        Commit commit = new Commit();
        // the write found the disk full, and left nothing behind
        Outcome full = new Outcome(commit.dir, "a.jpg", 0, false);
        full.item.error = new IOError.NO_SPACE("no space");
        // written before that
        Outcome later = new Outcome(commit.dir, "b.jpg", 1);

        Test.expect_message(null, LogLevelFlags.LEVEL_WARNING, "*Import error /card/a.jpg: no space");
        commit.committer.commit(full.item);
        Test.assert_expected_messages();

        assert(commit.reported_once(ImportResult.DISK_FULL).errmsg == "no space");
        assert(commit.stop.is_cancelled());

        // every file after it fails with it, and what was made for it is undone
        commit.committer.commit(later.item);
        assert(commit.reported.size == 2 && commit.reported[1].result == ImportResult.DISK_FULL);
        assert(!later.made_is_there());
        assert(commit.handover.sources.size == 0 && commit.manifest.imported.size == 0);
    });

    Test.add_func("/import-commit/user-halt", () => {
        Commit commit = new Commit();
        commit.cancellable.cancel();
        // not read: the pipeline gives it with the cancel's error
        Outcome file = new Outcome(commit.dir, "a.jpg", 0, false);
        file.item.facts = {};
        file.item.error = new IOError.CANCELLED("cancelled");

        commit.committer.commit(file.item);

        commit.reported_once(ImportResult.USER_ABORT);
        assert(commit.handover.sources.size == 0 && commit.manifest.imported.size == 0);
        assert(!commit.stop.is_cancelled());
    });

    Test.add_func("/import-commit/revived", () => {
        Commit commit = new Commit();
        // a photo with the contents is in the trash, and its master is gone
        LibraryPhoto trashed = new LibraryPhoto(File.new_for_path("/library/gone.jpg"));
        commit.library.duplicate_photo = true;
        commit.library.trashed_photo = trashed;
        Outcome file = new Outcome(commit.dir, "a.jpg", 0);

        commit.committer.commit(file.item);

        // brought back with the copy as its master: the copy is kept, the rest undone
        BatchImportResult result = commit.reported_once(ImportResult.SUCCESS);
        assert(result.file.equal(file.item.source.file));
        assert(trashed.master.equal(file.copy) && trashed.untrashed && trashed.transformations_removed);
        assert(file.copy.query_exists(null) && !file.thumbnail.query_exists(null));
        assert(commit.manifest.imported.size == 1 && commit.manifest.imported[0] == trashed);
        assert(commit.handover.sources.size == 0);
    });

    Test.add_func("/import-commit/revived-in-place", () => {
        Commit commit = new Commit();
        // its master is still there: nothing of the copy is kept
        LibraryPhoto trashed = new LibraryPhoto(File.new_for_path("/library/there.jpg"));
        commit.library.duplicate_photo = true;
        commit.library.trashed_photo = trashed;
        commit.library.master_there = true;
        Outcome file = new Outcome(commit.dir, "a.jpg", 0);

        commit.committer.commit(file.item);

        commit.reported_once(ImportResult.SUCCESS);
        assert(trashed.master.get_path() == "/library/there.jpg");
        assert(!file.made_is_there());
    });
}

int main(string[] args) {
    Test.init(ref args);
    Tombstone.global = new Tombstones();
    add_tests();

    return Test.run();
}
