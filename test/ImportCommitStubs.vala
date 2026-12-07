// SPDX-License-Identifier: LGPL-2.1-or-later
// SPDX-FileCopyrightText: 2026 Shotwell contributors

// The parts of Shotwell that ImportCommit uses, for its test (testImportCommit.vala). Each one records what the
// committer did with it; nothing touches a database or the collections.

public enum RawDeveloper {
    SHOTWELL,
    CAMERA,
    EMBEDDED
}

public struct PhotoID {
    public int64 id;

    public PhotoID(int64 id = -1) {
        this.id = id;
    }
}

public struct VideoID {
    public int64 id;

    public VideoID(int64 id = -1) {
        this.id = id;
    }
}

public class BackingPhotoRow {
    public string? filepath = null;
    public DateTime? timestamp = null;
}

public class PhotoRow {
    public BackingPhotoRow master = new BackingPhotoRow();
}

public class VideoRow {
}

public class Alteration {
    public Alteration(string subject, string detail) {
    }
}

public class RawDevelopment {
    public RawDeveloper developer;

    public RawDevelopment(RawDeveloper developer) {
        this.developer = developer;
    }
}

public class ThumbnailCache {
    public enum Size {
        LARGEST
    }
}

public class Thumbnails {
    public Gdk.Pixbuf? get(ThumbnailCache.Size size) {
        return null;
    }
}

public class PhotoThumbnails {
    public BackingPhotoRow? backing = null;
    public RawDeveloper developer = RawDeveloper.CAMERA;

    public Gdk.Pixbuf? get_preview() {
        return null;
    }
}

public abstract class BatchImportJob {
    public abstract string get_source_identifier();
}

public class BatchImportResult {
    public BatchImportJob job;
    public File? file;
    public string src_identifier;
    public string dest_identifier;
    public ImportResult result;
    public string? errmsg = null;
    public DuplicatedFile? duplicate_of;

    public BatchImportResult(BatchImportJob job, File? file, string src_identifier, string dest_identifier,
        DuplicatedFile? duplicate_of, ImportResult result) {
        this.job = job;
        this.file = file;
        this.src_identifier = src_identifier;
        this.dest_identifier = dest_identifier;
        this.duplicate_of = duplicate_of;
        this.result = result;
    }

    public BatchImportResult.from_error(BatchImportJob job, File? file, string src_identifier,
        string dest_identifier, Error err, ImportResult default_result) {
        this(job, file, src_identifier, dest_identifier, null, ImportResult.convert_error(err, default_result));
        this.errmsg = err.message;
    }
}

public class DuplicatedFile : Object {
    public File? file = null;
    public int64 photo_id = -1;
    public int64 video_id = -1;

    public static DuplicatedFile create_from_file(File file) {
        DuplicatedFile duplicate = new DuplicatedFile();
        duplicate.file = file;

        return duplicate;
    }

    public static DuplicatedFile create_from_photo_id(PhotoID photo_id) {
        DuplicatedFile duplicate = new DuplicatedFile();
        duplicate.photo_id = photo_id.id;

        return duplicate;
    }

    public static DuplicatedFile create_from_video_id(VideoID video_id) {
        DuplicatedFile duplicate = new DuplicatedFile();
        duplicate.video_id = video_id.id;

        return duplicate;
    }
}

public class ImportManifest {
    public Gee.List<MediaSource> imported = new Gee.ArrayList<MediaSource>();
    public Gee.List<BatchImportResult> all = new Gee.ArrayList<BatchImportResult>();

    public void add_result(BatchImportResult result) {
        all.add(result);
    }
}

public abstract class MediaSource : Object {
    public File master;
    public bool online = false;

    public File get_master_file() {
        return master;
    }

    public void mark_online() {
        online = true;
    }

    public string to_string() {
        return master.get_path();
    }
}

public abstract class Monitorable : MediaSource {
    public void set_master_file(File file) {
        master = file;
    }
}

// The transactions the committer opened and committed, and how many are open
public class DatabaseTable {
    public static int begun = 0;
    public static int committed = 0;
    public static int depth = 0;

    public static void begin_transaction() {
        begun++;
        depth++;
    }

    public static void commit_transaction() throws DatabaseError {
        assert(depth > 0);
        committed++;
        depth--;
    }

    public static void reset() {
        begun = 0;
        committed = 0;
        depth = 0;
    }
}

public errordomain DatabaseError {
    ERROR
}

public class LibraryPhoto : Monitorable {
    // what import_create() gives
    public static ImportResult create_result = ImportResult.SUCCESS;

    public bool block_thumbnail_generation = false;
    public bool untrashed = false;
    public bool transformations_removed = false;
    public Gee.List<RawDevelopment> developments = new Gee.ArrayList<RawDevelopment>();
    public RawDevelopment? import_development = null;
    public int alterations = 0;

    public LibraryPhoto(File master) {
        this.master = master;
    }

    // what the calls of import_create() give, in turn, before create_result (set by the test: the class is not
    // initialised before its first instance)
    public static Gee.Queue<ImportResult>? create_results = null;

    public static ImportResult import_create(PhotoRow row, Gee.Collection<string>? keywords,
        Gee.Set<string>? hierarchical_keywords, out LibraryPhoto photo, PhotoID reserved = PhotoID()) {
        ImportResult result = (create_results == null || create_results.is_empty) ? create_result
            : create_results.poll();
        photo = (result == ImportResult.SUCCESS) ? new LibraryPhoto(File.new_for_path(row.master.filepath)) : null;

        return result;
    }

    public File get_file() {
        return master;
    }

    public void untrash() {
        untrashed = true;
    }

    public void remove_all_transformations() {
        transformations_removed = true;
    }

    public void add_development(RawDevelopment development, bool notify) throws Error {
        developments.add(development);
    }

    public void set_import_development(RawDevelopment development) {
        import_development = development;
    }

    public bool is_untransformed_development(RawDeveloper developer, BackingPhotoRow backing) {
        return true;
    }

    public void notify_altered(Alteration alteration) {
        alterations++;
    }
}

public class Video : Monitorable {
    public Video(File master) {
        this.master = master;
    }

    public static ImportResult import_create(VideoRow row, out Video video, VideoID reserved = VideoID()) {
        video = new Video(File.new_for_path("/library/video.mp4"));

        return ImportResult.SUCCESS;
    }
}

public class Tombstones {
    public Tombstone? locate(File file) {
        return null;
    }

    public void resurrect(Tombstone tombstone) {
    }
}

public class Tombstone {
    public static Tombstones global;
}

// What the workers made of a file (LibraryImportStages.vala has the real ones)
public class ImportRequest : Object {
    public BatchImportJob job;
    public File file;
    public bool is_video = false;
    public bool downloads = false;
    public bool copy_to_library = true;
    public uint64 listed_size = 1000;

    public ImportRequest(BatchImportJob job, File file) {
        this.job = job;
        this.file = file;
    }

    public bool copies_file(LibraryFiles.Naming naming) {
        return copy_to_library;
    }
}

public class PhotoAnalysis {
    public PhotoRow row = new PhotoRow();
    public Gee.Collection<string>? keywords = null;
    public Gee.Set<string>? hierarchical_keywords = null;
}

public class ImportAnalysis {
    public ImportAnalysisKind kind = ImportAnalysisKind.PHOTO;
    public ImportResult result = ImportResult.SUCCESS;
    public File? refused_file = null;
    public PhotoAnalysis? photo = new PhotoAnalysis();
}

public class ImportWritten {
    public ImportMadeFiles made;
    public File[] files = {};
    public File file { get { return files[0]; } }
    public DateTime? final_timestamp = null;
    public File? camera_jpeg { get { return (files.length > 1) ? files[1] : null; } }
    public RawDevelopment? camera_development = null;
    public RawDevelopment? raw_development = null;
    public PhotoThumbnails? thumbnails = new PhotoThumbnails();
    public VideoRow? video_row = null;
    public Thumbnails? video_thumbnails = null;
    public PhotoID photo_id = PhotoID();
    public VideoID video_id = VideoID();

    public ImportWritten(owned ImportMadeFiles made) {
        this.made = (owned) made;
    }
}

// What the library has for the files of a case, as ImportDecision.decide() asks it
namespace LibraryFiles {
    public class Naming {
    }
}

public class LibraryImportView : Object, ImportLibraryView {
    public ImportIndex index { get; private set; }
    public LibraryFiles.Naming naming = new LibraryFiles.Naming();
    public Object? photo = null;
    public ImportLibraryState photo_state = ImportLibraryState.REGISTERED;
    public bool duplicate_photo = false;
    public Object? trashed_photo = null;
    public bool master_there = false;

    public LibraryImportView() {
        index = new ImportIndex(new Gee.HashSet<string>());
    }

    public Object? photo_of_file(File file, out ImportLibraryState state) {
        state = photo_state;

        return photo;
    }

    public Object? video_of_file(File file, out ImportLibraryState state) {
        state = ImportLibraryState.REGISTERED;

        return null;
    }

    public int64 duplicate_video_id(File file, ContentHashes hashes) {
        return -1;
    }

    public int64 duplicate_photo_id(File file, ContentHashes hashes) {
        return duplicate_photo ? 5 : -1;
    }

    public bool has_master_file(Object source, File? copy) {
        return master_there;
    }

    public Object? offline_video_of_file(File file) {
        return null;
    }

    public Object? offline_video_of_hashes(ContentHashes hashes) {
        return null;
    }

    public Object? trashed_photo_of_file(File file) {
        return trashed_photo;
    }

    public Object? trashed_photo_of_hashes(ContentHashes hashes) {
        return null;
    }

    public Object? offline_photo_of_file(File file) {
        return null;
    }

    public Object? offline_photo_of_hashes(ContentHashes hashes) {
        return null;
    }

    public File? earlier_in_import(ContentHashes hashes, int64 sequence) {
        return index.earlier_in_import(hashes.xxh3, sequence);
    }
}

// The photos given to the hand-over, in order
public class ImportHandOver {
    public Gee.List<MediaSource> sources = new Gee.ArrayList<MediaSource>();

    public void add(MediaSource source, BatchImportJob job, Gdk.Pixbuf? preview, ImportMadeFiles made, uint64 size) {
        sources.add(source);
    }
}
