// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// What the committer of an import decides about a file (ImportDecision.decide()), case by case, with a library that
// the test makes: one row of the table for each rule and for the order of the rules.

// A photo or a video of the library, as decide() sees it: opaque, with a name for the test
class Source : Object {
    public string name;

    public Source(string name) {
        this.name = name;
    }
}

// The library of one case: what it has for the one file of the case
class FakeLibrary : Object, ImportLibraryView {
    public Source? photo = null;
    public ImportLibraryState photo_state = ImportLibraryState.REGISTERED;
    public Source? video = null;
    public ImportLibraryState video_state = ImportLibraryState.REGISTERED;
    public bool duplicate_video = false;
    public bool duplicate_photo = false;
    public Source? offline_video_by_file = null;
    public Source? offline_video_by_hashes = null;
    public Source? trashed_photo_by_file = null;
    public Source? trashed_photo_by_hashes = null;
    public Source? offline_photo_by_file = null;
    public Source? offline_photo_by_hashes = null;
    public File? earlier = null;
    public bool master_there = true;
    public File master_path = File.new_for_path("/library/a.jpg");

    // what decide() asked: an earlier file of the import, and there was none
    public bool noted = false;
    public bool by_hashes = false;

    public Object? photo_of_file(File file, out ImportLibraryState state) {
        state = photo_state;
        return photo;
    }

    public Object? video_of_file(File file, out ImportLibraryState state) {
        state = video_state;
        return video;
    }

    public int64 duplicate_video_id(File file, ContentHashes hashes) {
        return duplicate_video ? 7 : -1;
    }

    public int64 duplicate_photo_id(File file, ContentHashes hashes) {
        return duplicate_photo ? 5 : -1;
    }

    public bool has_master_file(Object source, File? copy) {
        return master_there && (copy == null || !copy.equal(master_path));
    }

    public Object? offline_video_of_file(File file) {
        return offline_video_by_file;
    }

    public Object? offline_video_of_hashes(ContentHashes hashes) {
        by_hashes = true;
        return offline_video_by_hashes;
    }

    public Object? trashed_photo_of_file(File file) {
        return trashed_photo_by_file;
    }

    public Object? trashed_photo_of_hashes(ContentHashes hashes) {
        by_hashes = true;
        return trashed_photo_by_hashes;
    }

    public Object? offline_photo_of_file(File file) {
        return offline_photo_by_file;
    }

    public Object? offline_photo_of_hashes(ContentHashes hashes) {
        by_hashes = true;
        return offline_photo_by_hashes;
    }

    public File? earlier_in_import(ContentHashes hashes, int64 sequence) {
        if (earlier == null)
            noted = true;
        return earlier;
    }
}

// What a case decides with, besides the file and the library
class Options {
    public ImportResult abort_result = ImportResult.SUCCESS;
    public bool untrash_duplicates = true;
    public bool mark_duplicates_online = true;
}

delegate void Setup(ImportCase file, FakeLibrary library, Options options);

string name_of(ImportResult result) {
    switch (result) {
        case ImportResult.SUCCESS: return "SUCCESS";
        case ImportResult.FILE_ERROR: return "FILE_ERROR";
        case ImportResult.USER_ABORT: return "USER_ABORT";
        case ImportResult.DISK_FULL: return "DISK_FULL";
        case ImportResult.DISK_FAILURE: return "DISK_FAILURE";
        case ImportResult.FILE_WRITE_ERROR: return "FILE_WRITE_ERROR";
        case ImportResult.CAMERA_ERROR: return "CAMERA_ERROR";
        case ImportResult.NOT_AN_IMAGE: return "NOT_AN_IMAGE";
        case ImportResult.UNSUPPORTED_FORMAT: return "UNSUPPORTED_FORMAT";
        default: return "result %d".printf((int) result);
    }
}

// The decision as one line: what it is, and what decide() did with the library
string describe(ImportDecision decision, FakeLibrary library) {
    string text;
    switch (decision.kind) {
        case ImportDecisionKind.FAILED:
            string[] naming = { "BY_SOURCE", "FROM_ERROR", "BY_REFUSED_FILE" };
            text = "FAILED %s %s".printf(name_of(decision.result), naming[decision.naming]);
            if (decision.warning != null)
                text += " warning";
            break;

        case ImportDecisionKind.EXISTS:
            if (decision.duplicate_source != null)
                text = "EXISTS source=" + ((Source) decision.duplicate_source).name;
            else if (decision.duplicate_file != null)
                text = "EXISTS file=" + decision.duplicate_file.get_path();
            else if (decision.duplicate_video_id >= 0)
                text = "EXISTS video=%s".printf(decision.duplicate_video_id.to_string());
            else
                text = "EXISTS photo=%s".printf(decision.duplicate_photo_id.to_string());
            if (decision.mark_online != null)
                text += " mark-online=" + ((Source) decision.mark_online).name;
            break;

        case ImportDecisionKind.REVIVED:
            string[] revival = { "AS_IT_IS", "MARK_ONLINE", "UNTRASH" };
            text = "REVIVED %s %s %s".printf(((Source) decision.revived).name,
                decision.revived_is_video ? "video" : "photo", revival[decision.revival]);
            if (decision.in_place)
                text += " in-place";
            break;

        default:
            text = "IMPORT";
            break;
    }

    if (library.noted)
        text += " +noted";
    if (library.by_hashes)
        text += " +by-hashes";

    return text;
}

int failures = 0;

// One row: a photo /src/a.jpg that was read and analyzed, changed by `setup`, and the decision it must get
void row(string name, string expected, Setup setup) {
    ImportCase file = new ImportCase();
    file.file = File.new_for_path("/src/a.jpg");
    file.path = "/src/a.jpg";
    file.hashes = new ContentHashes("x1", null);
    file.analyzed = true;
    file.kind = ImportAnalysisKind.PHOTO;
    FakeLibrary library = new FakeLibrary();
    Options options = new Options();
    setup(file, library, options);

    string got = describe(ImportDecision.decide(file, library, options.abort_result, options.untrash_duplicates,
        options.mark_duplicates_online), library);
    if (got != expected) {
        printerr("%s: expected \"%s\", got \"%s\"\n", name, expected, got);
        failures++;
    }
}

void the_library_decides_in_its_order() {
    Source p = new Source("p");
    Source v = new Source("v");
    Source t = new Source("t");
    Source off = new Source("o");

    // 7. imported
    row("a photo", "IMPORT +noted", (f, l, o) => {});
    row("a video", "IMPORT +noted", (f, l, o) => { f.is_video = true; f.kind = ImportAnalysisKind.VIDEO; });

    // 1. the import was stopped
    row("stopped: a file without an error", "FAILED DISK_FULL BY_SOURCE", (f, l, o) => {
        o.abort_result = ImportResult.DISK_FULL;
        l.photo = p;
    });
    // a file that the stop cancelled, before or after it was read, is a failure of the stop
    row("stopped: a file the stop cancelled before it was read", "FAILED DISK_FULL BY_SOURCE", (f, l, o) => {
        o.abort_result = ImportResult.DISK_FULL;
        f.error = new IOError.CANCELLED("cancelled");
        f.hashes = null;
        f.analyzed = false;
    });
    row("stopped: a file the stop cancelled after it was read", "FAILED DISK_FULL BY_SOURCE", (f, l, o) => {
        o.abort_result = ImportResult.DISK_FULL;
        f.error = new IOError.CANCELLED("cancelled");
        f.analyzed = false;
    });
    row("stopped: a file with an error is reported for its error", "FAILED DISK_FAILURE BY_SOURCE warning", (f, l, o) => {
        o.abort_result = ImportResult.DISK_FULL;
        f.error = new IOError.FAILED("broken");
        f.hashes = null;
        f.analyzed = false;
    });

    // 2. not read
    row("not read: cancelled", "FAILED USER_ABORT BY_SOURCE", (f, l, o) => {
        f.error = new IOError.CANCELLED("cancelled");
        f.hashes = null;
        f.analyzed = false;
    });
    row("not read", "FAILED FILE_ERROR BY_SOURCE warning", (f, l, o) => {
        f.error = new IOError.NOT_FOUND("gone");
        f.hashes = null;
        f.analyzed = false;
    });
    // the error is classified as every failure is (ImportResult.convert_error())
    row("not read: the camera failed", "FAILED CAMERA_ERROR BY_SOURCE warning", (f, l, o) => {
        f.error = new GPhotoError.LIBRARY("the camera is gone");
        f.hashes = null;
        f.analyzed = false;
    });
    row("not read: the disk failed", "FAILED DISK_FAILURE BY_SOURCE warning", (f, l, o) => {
        f.error = new IOError.FAILED("Input/output error");
        f.hashes = null;
        f.analyzed = false;
    });

    // 3. a failed copy, or an error that stops the import, is a failure before the library is asked
    row("a copied file whose copy failed, of a photo in the trash whose master is gone: a failure",
        "FAILED FILE_WRITE_ERROR FROM_ERROR warning", (f, l, o) => {
        f.copied = true;
        f.error = new FileError.ACCES("denied");
        f.analyzed = false;
        l.master_there = false;
        l.duplicate_photo = true;
        l.trashed_photo_by_hashes = t;
    });
    row("a file whose write found the disk full, of a duplicate: the stop", "FAILED DISK_FULL FROM_ERROR warning",
        (f, l, o) => {
        f.error = new IOError.NO_SPACE("full");
        f.analyzed = false;
        l.duplicate_photo = true;
    });

    row("a file whose write found the disk broken: the stop", "FAILED DISK_FAILURE FROM_ERROR warning", (f, l, o) => {
        f.error = new IOError.FAILED("broken");
        f.analyzed = false;
    });

    // 4. what the library has: a file it has registered
    row("registered", "EXISTS source=p", (f, l, o) => { l.photo = p; });
    row("registered and offline: marked online", "EXISTS source=p mark-online=p", (f, l, o) => {
        l.photo = p;
        l.photo_state = ImportLibraryState.OFFLINE;
    });
    row("registered, whatever went wrong with the write (short of a stop)", "EXISTS source=p", (f, l, o) => {
        l.photo = p;
        f.error = new IOError.PERMISSION_DENIED("denied");
        f.analyzed = false;
    });
    row("registered, whatever is wrong in the file", "EXISTS source=p", (f, l, o) => {
        l.photo = p;
        f.kind = ImportAnalysisKind.REFUSED;
        f.analysis_result = ImportResult.UNSUPPORTED_FORMAT;
        f.refused_file = f.file;
    });
    row("registered as a video", "EXISTS source=v", (f, l, o) => { l.video = v; });
    row("registered as a video and offline", "EXISTS source=v mark-online=v", (f, l, o) => {
        l.video = v;
        l.video_state = ImportLibraryState.OFFLINE;
    });

    // 4. a video with the same contents
    row("a duplicate video offline by its file", "REVIVED v video MARK_ONLINE", (f, l, o) => {
        f.is_video = true;
        l.duplicate_video = true;
        l.offline_video_by_file = v;
    });
    row("a duplicate video offline by its contents", "REVIVED v video MARK_ONLINE +by-hashes", (f, l, o) => {
        f.is_video = true;
        l.duplicate_video = true;
        l.offline_video_by_hashes = v;
    });
    row("a duplicate video that is not offline", "EXISTS video=7 +by-hashes", (f, l, o) => {
        f.is_video = true;
        l.duplicate_video = true;
    });
    row("a duplicate video, duplicates not marked online", "EXISTS video=7", (f, l, o) => {
        f.is_video = true;
        l.duplicate_video = true;
        l.offline_video_by_file = v;
        o.mark_duplicates_online = false;
    });
    row("the duplicate check of videos is only for a video", "IMPORT +noted", (f, l, o) => {
        l.duplicate_video = true;
    });

    // 4. an earlier file of this import
    row("an earlier file of the import", "EXISTS file=/src/b.jpg", (f, l, o) => {
        l.earlier = File.new_for_path("/src/b.jpg");
        l.duplicate_photo = true;
    });

    // 4. a photo with the same contents
    row("a duplicate photo in the trash by its file", "REVIVED t photo UNTRASH +noted", (f, l, o) => {
        l.duplicate_photo = true;
        l.trashed_photo_by_file = t;
    });
    row("a duplicate photo in the trash by its contents", "REVIVED t photo UNTRASH +noted +by-hashes",
        (f, l, o) => {
        l.duplicate_photo = true;
        l.trashed_photo_by_hashes = t;
    });
    row("a copied file of a photo in the trash, whose master is there: in place",
        "REVIVED t photo UNTRASH in-place +noted +by-hashes", (f, l, o) => {
        f.copied = true;
        l.duplicate_photo = true;
        l.trashed_photo_by_hashes = t;
    });
    row("a copied file of a photo in the trash, whose master is gone: the copy is its master",
        "REVIVED t photo UNTRASH +noted +by-hashes", (f, l, o) => {
        f.copied = true;
        l.master_there = false;
        l.duplicate_photo = true;
        l.trashed_photo_by_hashes = t;
    });
    row("a copied file of a photo in the trash, written where its master was: the copy is its master",
        "REVIVED t photo UNTRASH +noted +by-hashes", (f, l, o) => {
        f.copied = true;
        f.copy = File.new_for_path("/library/a.jpg");
        l.duplicate_photo = true;
        l.trashed_photo_by_hashes = t;
    });
    row("a download written where the master of an offline photo was: the copy is its master",
        "REVIVED o photo MARK_ONLINE +noted +by-hashes", (f, l, o) => {
        f.file = File.new_for_path("/library/a.jpg");
        f.copied = true;
        f.copy = f.file;
        l.photo = off;
        l.photo_state = ImportLibraryState.OFFLINE;
        l.duplicate_photo = true;
        l.offline_photo_by_hashes = off;
    });
    row("a copied file of an offline photo, whose master is there: in place",
        "REVIVED o photo MARK_ONLINE in-place +noted +by-hashes", (f, l, o) => {
        f.copied = true;
        l.duplicate_photo = true;
        l.offline_photo_by_hashes = off;
    });
    row("a copied file of an offline video, whose master is there: in place", "REVIVED v video MARK_ONLINE in-place",
        (f, l, o) => {
        f.copied = true;
        f.is_video = true;
        l.duplicate_video = true;
        l.offline_video_by_file = v;
    });
    row("no hashes: nothing is looked up by them", "EXISTS photo=5 +noted", (f, l, o) => {
        f.hashes = new ContentHashes(null, null);
        l.duplicate_photo = true;
        l.trashed_photo_by_hashes = t;
        l.offline_photo_by_hashes = off;
    });
    row("duplicates not taken out of the trash: an offline one", "REVIVED o photo MARK_ONLINE +noted",
        (f, l, o) => {
        o.untrash_duplicates = false;
        l.duplicate_photo = true;
        l.trashed_photo_by_file = t;
        l.offline_photo_by_file = off;
    });
    row("registered in the trash, duplicates not taken out of it: brought back as it is",
        "REVIVED p photo AS_IT_IS +noted", (f, l, o) => {
        o.untrash_duplicates = false;
        l.photo = p;
        l.photo_state = ImportLibraryState.TRASH;
        l.duplicate_photo = true;
        l.offline_photo_by_file = off;
    });
    row("registered in the trash, no photo in the trash with it: an offline one",
        "REVIVED o photo MARK_ONLINE +noted +by-hashes", (f, l, o) => {
        l.photo = p;
        l.photo_state = ImportLibraryState.TRASH;
        l.duplicate_photo = true;
        l.offline_photo_by_file = off;
    });
    row("a duplicate photo with nothing to bring back", "EXISTS photo=5 +noted +by-hashes", (f, l, o) => {
        l.duplicate_photo = true;
    });
    row("a duplicate photo, neither taken out of the trash nor marked online", "EXISTS photo=5 +noted",
        (f, l, o) => {
        o.untrash_duplicates = false;
        o.mark_duplicates_online = false;
        l.duplicate_photo = true;
        l.trashed_photo_by_file = t;
        l.offline_photo_by_file = off;
    });

    // 5. the analysis failed
    row("the analysis failed", "FAILED FILE_ERROR FROM_ERROR warning +noted", (f, l, o) => {
        f.error = new FileError.FAILED("unreadable");
        f.analyzed = false;
    });

    // 6. refused for what is in it, or a duplicate that is gone
    row("refused for what is in it", "FAILED UNSUPPORTED_FORMAT BY_REFUSED_FILE +noted", (f, l, o) => {
        f.kind = ImportAnalysisKind.REFUSED;
        f.analysis_result = ImportResult.UNSUPPORTED_FORMAT;
        f.refused_file = f.file;
    });
    row("a duplicate that the library no longer has", "FAILED FILE_ERROR BY_SOURCE warning +noted", (f, l, o) => {
        f.kind = ImportAnalysisKind.SKIPPED;
    });

    assert(failures == 0);
}

int main(string[] args) {
    Test.init(ref args);
    Test.add_func("/import-decision/order", the_library_decides_in_its_order);

    return Test.run();
}
