/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the committer of an import decides about one file, as a function of what the workers made of it and of what the
// library has. decide() asks the library through ImportLibraryView and changes nothing but the import's own table of
// the contents it has seen; ImportCommit does what the decision says. This file uses no type of the rest of Shotwell but
// ImportResult and ContentHashes, so that a unit test can give decide() a library of its own.

public enum ImportAnalysisKind {
    // refused for a reason in the file, or a video that could not be made ready
    REFUSED,
    // a duplicate as far as the workers know: nothing was made
    SKIPPED,
    PHOTO,
    VIDEO
}

public enum ImportLibraryState {
    // as the master of a photo or a video that is online, or as the editable or a development of a photo
    REGISTERED,
    OFFLINE,
    TRASH
}

// What decide() asks the library. Photos and videos are opaque to it: it gives them back in the decision.
public interface ImportLibraryView : Object {
    public abstract Object? photo_of_file(File file, out ImportLibraryState state);
    public abstract Object? video_of_file(File file, out ImportLibraryState state);

    // The id of the first video, or photo, with this file or these contents, or -1
    // (DatabaseTable.get_duplicate_row_ids(): same contents, any file name)
    public abstract int64 duplicate_video_id(File file, ContentHashes hashes);
    public abstract int64 duplicate_photo_id(File file, ContentHashes hashes);

    // `copy` is the file this import wrote: it can have the name of a master that is gone
    public abstract bool has_master_file(Object source, File? copy);
    
    public abstract Object? offline_video_of_file(File file);
    public abstract Object? offline_video_of_hashes(ContentHashes hashes);
    public abstract Object? trashed_photo_of_file(File file);
    public abstract Object? trashed_photo_of_hashes(ContentHashes hashes);
    public abstract Object? offline_photo_of_file(File file);
    public abstract Object? offline_photo_of_hashes(ContentHashes hashes);

    public abstract File? earlier_in_import(ContentHashes hashes, int64 sequence);
}

public class ImportCase {
    public File? file = null;
    public int64 sequence = -1;
    public string path = "";
    public bool is_video = false;
    // copied or downloaded into the library (written or not), not imported in place
    public bool copied = false;
    public File? copy = null;
    public ContentHashes? hashes = null;
    public Error? error = null;
    public bool analyzed = false;
    public ImportAnalysisKind kind = ImportAnalysisKind.PHOTO;
    public ImportResult analysis_result = ImportResult.SUCCESS;
    public File? refused_file = null;
}

public enum ImportDecisionKind {
    FAILED,
    EXISTS,
    REVIVED,
    IMPORT
}

public enum ImportReportNaming {
    BY_SOURCE,
    FROM_ERROR,
    BY_REFUSED_FILE
}

public enum ImportRevival {
    // nothing (a photo in the trash whose master is the file, when duplicates are not taken out of the trash)
    AS_IT_IS,
    MARK_ONLINE,
    // its master is the file, it is taken out of the trash, and its edits are removed
    UNTRASH
}

public class ImportDecision {
    public ImportDecisionKind kind;

    public ImportResult result = ImportResult.SUCCESS;
    public ImportReportNaming naming = ImportReportNaming.BY_SOURCE;
    public string? warning = null;

    public Object? duplicate_source = null;
    public File? duplicate_file = null;
    public int64 duplicate_photo_id = -1;
    public int64 duplicate_video_id = -1;
    public Object? mark_online = null;

    public Object? revived = null;
    public bool revived_is_video = false;
    public ImportRevival revival = ImportRevival.AS_IT_IS;
    // REVIVED: it keeps its master file when the file is copied and the master is still there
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

    // The order of the checks matters:
    //   1. the import was stopped by a failure: every file with no error, or with the stop's cancel, fails with it
    //   2. a file that could not be read (or made) fails
    //   3. a failed copy, or an error that stops the import (a full disk), fails: it is no duplicate
    //   4. the library knows the contents: a duplicate is reported as one whatever else is wrong; a photo or a
    //      video in the trash or offline is brought back
    //   5. the analysis failed
    //   6. refused for what is in it, or taken for a duplicate that the library no longer has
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
                // the contents were known when the file was read and are not any more: nothing was made for it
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
