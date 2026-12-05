/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the committer of an import decides about one file, as a function of what the workers made of it and of what
// the library has. ImportDecision.decide() asks the library through ImportLibraryView and changes nothing but the
// import's own table of the contents it has seen; BatchImport does what the decision says. This file uses no type of
// the rest of Shotwell but ImportResult and ContentHashes, so that a unit test can give decide() a library of its own.

// What the workers of an import found a file to be
public enum ImportAnalysisKind {
    // not imported for a reason found in the file, or because a video that was written could not be made
    // ready: the report names the refused file
    REFUSED,
    // the contents are a duplicate as far as the workers know: nothing was made
    SKIPPED,
    // to be imported, as a photo
    PHOTO,
    // to be imported, as a video
    VIDEO
}

// How the library has a file that it has registered
public enum ImportLibraryState {
    // as the master of a photo or a video that is online, or as the editable or a development of a photo
    REGISTERED,
    // as the master of one that is offline
    OFFLINE,
    // as the master of one in the trash
    TRASH
}

// What decide() asks the library. The photos and the videos are opaque to it: it gives them back in the decision.
public interface ImportLibraryView : Object {
    // The photo, or the video, that has `file`, and how; null if there is none
    public abstract Object? photo_of_file(File file, out ImportLibraryState state);
    public abstract Object? video_of_file(File file, out ImportLibraryState state);

    // The id of the first video, or photo, of the library with this file or these contents, or -1 if there is none
    // (DatabaseTable.get_duplicate_row_ids(): the same contents whatever the file is named)
    public abstract int64 duplicate_video_id(File file, ContentHashes hashes);
    public abstract int64 duplicate_photo_id(File file, ContentHashes hashes);

    // Whether the master file of a photo or a video of the library is on the disk, and is not `copy`: the file
    // that this import wrote, which can have the name of a master that is gone
    public abstract bool has_master_file(Object source, File? copy);
    
    // An offline video, a photo in the trash, or an offline photo, by its master file or by its contents
    public abstract Object? offline_video_of_file(File file);
    public abstract Object? offline_video_of_hashes(ContentHashes hashes);
    public abstract Object? trashed_photo_of_file(File file);
    public abstract Object? trashed_photo_of_hashes(ContentHashes hashes);
    public abstract Object? offline_photo_of_file(File file);
    public abstract Object? offline_photo_of_hashes(ContentHashes hashes);

    // The file of this import that came before the file at `sequence` with these contents (ImportIndex), or null
    public abstract File? earlier_in_import(ContentHashes hashes, int64 sequence);
}

// What decide() knows about one outcome of the pipeline
public class ImportCase {
    // the file, and its place in the order of the files
    public File? file = null;
    public int64 sequence = -1;
    // how the report names the file otherwise: its path (or the job's destination)
    public string path = "";
    public bool is_video = false;
    // the file is copied or downloaded into the library by the import (whether it was written or not), and is not
    // imported where it is
    public bool copied = false;
    // the copy, once it is written; null otherwise
    public File? copy = null;
    // the hashes of the file; null if it could not be read (or made)
    public ContentHashes? hashes = null;
    // the error of the read, the analysis or the write
    public Error? error = null;
    // what the workers found, if they made an analysis
    public bool analyzed = false;
    public ImportAnalysisKind kind = ImportAnalysisKind.PHOTO;
    public ImportResult analysis_result = ImportResult.SUCCESS;
    public File? refused_file = null;
}

public enum ImportDecisionKind {
    // not imported: reported with `result`
    FAILED,
    // the library has the file or its contents: reported as PHOTO_EXISTS
    EXISTS,
    // the library has its contents in a photo or a video that is brought back, and counted as imported
    REVIVED,
    // to be imported
    IMPORT
}

// How the report of a FAILED file names it
public enum ImportReportNaming {
    // the file, the source of its job, and its path
    BY_SOURCE,
    // the file, its path twice, and the error, as FILE_ERROR
    FROM_ERROR,
    // the refused file, and its path twice
    BY_REFUSED_FILE
}

// What is done to a photo or a video that is brought back
public enum ImportRevival {
    // nothing (a photo in the trash whose master is the file, when duplicates are not taken out of the trash)
    AS_IT_IS,
    // its master is the file, and it is online
    MARK_ONLINE,
    // its master is the file, it is taken out of the trash, and its edits are removed
    UNTRASH
}

public class ImportDecision {
    public ImportDecisionKind kind;

    // FAILED: the result, and how the report names the file
    public ImportResult result = ImportResult.SUCCESS;
    public ImportReportNaming naming = ImportReportNaming.BY_SOURCE;
    // a warning to log with the report
    public string? warning = null;

    // EXISTS: what the file duplicates: a photo or a video that has the file (its master is named), a file of this
    // import, or the id of a photo or a video
    public Object? duplicate_source = null;
    public File? duplicate_file = null;
    public int64 duplicate_photo_id = -1;
    public int64 duplicate_video_id = -1;
    // EXISTS: a photo or a video that has the file and is offline: it is marked online
    public Object? mark_online = null;

    // REVIVED: the photo or the video, and what is done to it
    public Object? revived = null;
    public bool revived_is_video = false;
    public ImportRevival revival = ImportRevival.AS_IT_IS;
    // REVIVED: it keeps its own master file, because the file is to be copied into the library and the master is
    // still there; otherwise its master is the file (its copy, when the file is copied)
    public bool in_place = false;

    private ImportDecision(ImportDecisionKind kind) {
        this.kind = kind;
    }

    private static ImportDecision failed(ImportResult result, ImportReportNaming naming) {
        ImportDecision decision = new ImportDecision(ImportDecisionKind.FAILED);
        decision.result = result;
        decision.naming = naming;

        return decision;
    }

    private static ImportDecision exists() {
        return new ImportDecision(ImportDecisionKind.EXISTS);
    }

    private static ImportDecision revive(Object source, bool is_video, ImportRevival revival) {
        ImportDecision decision = new ImportDecision(ImportDecisionKind.REVIVED);
        decision.revived = source;
        decision.revived_is_video = is_video;
        decision.revival = revival;

        return decision;
    }

    private static ImportDecision failed_for_error(ImportCase file) {
        ImportDecision error = failed(ImportResult.convert_error(file.error, ImportResult.FILE_ERROR),
            ImportReportNaming.FROM_ERROR);
        error.warning = "Import error %s: %s".printf(file.path, file.error.message);

        return error;
    }

    // What the library decides about a file, in this order:
    //   1. the import was stopped by a failure: every file left that has no error, or that the stop cancelled, is
    //      a failure of it
    //   2. a file that could not be read (or made) is a failure
    //   3. a file whose copy failed, or whose error stops the import (a full disk), is a failure: a failed copy
    //      brings nothing back and is no duplicate
    //   4. what the library has to say about the contents: a duplicate is reported as one, whatever else is
    //      wrong with it, and a photo or a video in the trash or offline is brought back
    //   5. the analysis failed
    //   6. a file refused for what is in it (or a video that could not be made ready), or one that the workers
    //      took for a duplicate that the library no longer has
    //   7. the file is imported
    public static ImportDecision decide(ImportCase file, ImportLibraryView library, ImportResult abort_result,
        bool untrash_duplicates, bool mark_duplicates_online) {
        if (abort_result != ImportResult.SUCCESS && (file.error == null || file.error is IOError.CANCELLED))
            return failed(abort_result, ImportReportNaming.BY_SOURCE);

        if (file.error != null && file.hashes == null) {
            ImportDecision unread = failed(ImportResult.convert_error(file.error, ImportResult.FILE_ERROR),
                ImportReportNaming.BY_SOURCE);
            if (unread.result != ImportResult.USER_ABORT)
                unread.warning = "Unable to read file %s: %s".printf(file.path, file.error.message);

            return unread;
        }

        if (file.error != null && !(file.error is IOError.CANCELLED)) {
            ImportResult result = ImportResult.convert_error(file.error, ImportResult.FILE_ERROR);
            if ((file.copied && file.copy == null) || result.is_nonuser_abort())
                return failed_for_error(file);
        }

        ImportDecision? known = ask_library(file, library, untrash_duplicates, mark_duplicates_online);
        if (known != null)
            return known;

        if (file.error != null)
            return failed_for_error(file);

        switch (file.kind) {
            case ImportAnalysisKind.REFUSED:
                return failed(file.analysis_result, ImportReportNaming.BY_REFUSED_FILE);

            case ImportAnalysisKind.SKIPPED:
                // the contents were known when the file was looked at, and are not any more (the photo has been
                // removed since, or the earlier file of the import that had them was not imported): nothing was
                // made for the file
                ImportDecision gone = failed(ImportResult.FILE_ERROR, ImportReportNaming.BY_SOURCE);
                gone.warning = ("Not importing %s: its contents were in the library or in an earlier file of the "
                    + "import when it was read, and are not in the library now").printf(file.path);

                return gone;

            default:
                return new ImportDecision(ImportDecisionKind.IMPORT);
        }
    }

    // Step 3: null if the library has nothing to say about the file
    private static ImportDecision? ask_library(ImportCase file, ImportLibraryView library,
        bool untrash_duplicates, bool mark_duplicates_online) {
        File path = file.file;
        ContentHashes hashes = file.hashes;

        // the file is registered already. The import's own copy is not: a photo or a video with its name has a
        // master that is gone, and its contents say what it is
        Object? photo = null;
        if (file.copy == null || !path.equal(file.copy)) {
            ImportLibraryState state;
            photo = library.photo_of_file(path, out state);
            if (photo != null && state != ImportLibraryState.TRASH)
                return exists_as(photo, state);

            Object? video = library.video_of_file(path, out state);
            if (video != null && state != ImportLibraryState.TRASH)
                return exists_as(video, state);
        }

        // a video with these contents: brought back if it is offline
        int64 video_id = file.is_video ? library.duplicate_video_id(path, hashes) : -1;
        if (video_id >= 0) {
            if (mark_duplicates_online) {
                Object? offline = library.offline_video_of_file(path);
                if (offline == null)
                    offline = library.offline_video_of_hashes(hashes);
                if (offline != null)
                    return revive_from(file, library, offline, true, ImportRevival.MARK_ONLINE);
            }

            ImportDecision duplicate = exists();
            duplicate.duplicate_video_id = video_id;

            return duplicate;
        }

        // an earlier file of this import, which the library does not know yet
        File? earlier = library.earlier_in_import(hashes, file.sequence);
        if (earlier != null) {
            ImportDecision duplicate = exists();
            duplicate.duplicate_file = earlier;

            return duplicate;
        }

        int64 photo_id = library.duplicate_photo_id(path, hashes);
        if (photo_id < 0)
            return null;

        // a photo with these contents: brought back if it is in the trash or offline. A photo in the trash whose
        // master is the file is brought back as it is when duplicates are not taken out of the trash.
        Object? revived = photo;
        ImportRevival revival = ImportRevival.AS_IT_IS;
        if (untrash_duplicates) {
            revived = library.trashed_photo_of_file(path);
            if (revived == null && !hashes.is_empty())
                revived = library.trashed_photo_of_hashes(hashes);
            revival = ImportRevival.UNTRASH;
        }

        if (revived == null && mark_duplicates_online) {
            revived = library.offline_photo_of_file(path);
            if (revived == null && !hashes.is_empty())
                revived = library.offline_photo_of_hashes(hashes);
            revival = ImportRevival.MARK_ONLINE;
        }

        if (revived != null)
            return revive_from(file, library, revived, false, revival);

        ImportDecision duplicate = exists();
        duplicate.duplicate_photo_id = photo_id;

        return duplicate;
    }

    // A file that is copied into the library brings back a photo or a video whose master is still there in place:
    // nothing of the copy is kept
    private static ImportDecision revive_from(ImportCase file, ImportLibraryView library, Object source,
        bool is_video, ImportRevival revival) {
        ImportDecision decision = revive(source, is_video, revival);
        decision.in_place = file.copied && library.has_master_file(source, file.copy);

        return decision;
    }

    private static ImportDecision exists_as(Object source, ImportLibraryState state) {
        ImportDecision duplicate = exists();
        duplicate.duplicate_source = source;
        if (state == ImportLibraryState.OFFLINE)
            duplicate.mark_online = source;

        return duplicate;
    }
}
