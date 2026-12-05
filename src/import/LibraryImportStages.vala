/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The part of the import of files into the library that is done by the workers of the pipeline, before and
// without the main thread: how a file is analyzed and written (LibraryImportStages), what the source of the import
// knows about it (ImportRequest), what is known from its bytes (ImportAnalysis), and what was written for it
// (ImportWritten). What the library decides about the outcomes is in BatchImport.

// The kind of a file of an import, by its name: a photo of a format that Shotwell reads, a video, or a file that is
// refused by its name. of() decides it, once, when the listing makes the request of the file; the listing refuses
// the others, which are not read (ImportList).
public enum ImportFileKind {
    PHOTO,
    VIDEO,
    // an image of a format that Shotwell does not read
    UNSUPPORTED,
    NOT_AN_IMAGE;
    
    // `format` is the format of a PHOTO by its name (PhotoFileFormat.get_by_file_extension()), else UNKNOWN
    public static ImportFileKind of(File file, out PhotoFileFormat format) {
        format = PhotoFileFormat.UNKNOWN;
        if (VideoReader.is_supported_video_file(file))
            return VIDEO;
        
        format = PhotoFileFormat.get_by_file_extension(file);
        if (format != PhotoFileFormat.UNKNOWN)
            return PHOTO;
        
        return Photo.is_file_image(file) ? UNSUPPORTED : NOT_AN_IMAGE;
    }
    
    // what the listing gives to the import; a file given by itself that is not is reported as refused (refusal()),
    // and the walk of a folder leaves it out
    public bool is_imported() {
        return this == PHOTO || this == VIDEO;
    }
    
    // the result of a file that is refused by its name
    public ImportResult refusal() {
        return (this == UNSUPPORTED) ? ImportResult.UNSUPPORTED_FORMAT : ImportResult.NOT_AN_IMAGE;
    }
}

// A unit of an import, with what the source of the import knows about it. The listing makes it, and nothing
// changes it after that.
//
// Its members are its files, in the unit's order: the file, and for a RAW+JPEG pair the JPEG that the camera made
// with it. Each member has its file (for a download, the path the job has it under: the path on the camera) and its
// job, which downloads it for a camera. The kind and the format are the first member's.
public class ImportRequest : Object {
    private File[] member_files;
    private BatchImportJob[] member_jobs;
    // the first member's
    public BatchImportJob job { get { return member_jobs[0]; } }
    public File file { get { return member_files[0]; } }
    public int member_count { get { return member_files.length; } }
    public bool copy_to_library { get; private set; }
    // its kind and the format by its name (ImportFileKind.of())
    public ImportFileKind kind { get; private set; }
    public PhotoFileFormat format { get; private set; }
    public bool is_video { get { return kind == ImportFileKind.VIDEO; } }
    // the bytes of its members, as the listing counted them in the total of the import's progress
    public uint64 listed_size { get; private set; }
    
    public ImportRequest(BatchImportJob job, File file, bool copy_to_library, uint64 listed_size) {
        member_files = { file };
        member_jobs = { job };
        this.copy_to_library = copy_to_library;
        this.listed_size = listed_size;
        PhotoFileFormat format;
        kind = ImportFileKind.of(file, out format);
        this.format = format;
    }
    
    // A RAW file with the JPEG its camera made: the members of the RAW file, then the JPEG
    public ImportRequest.paired(ImportRequest raw, ImportRequest jpeg) {
        member_files = { raw.file, jpeg.file };
        member_jobs = { raw.job, jpeg.job };
        copy_to_library = raw.copy_to_library;
        kind = raw.kind;
        format = raw.format;
        listed_size = raw.listed_size + jpeg.listed_size;
    }
    
    public File file_of(int member) {
        return member_files[member];
    }
    
    public BatchImportJob job_of(int member) {
        return member_jobs[member];
    }
    
    // The job downloads the members (a camera): LibraryImportStages.prepare() does it
    public bool needs_prepare() {
        return job.downloads();
    }
    
    public string get_path() {
        return file.get_path();
    }
    
    // The file is copied into the library when it is written: never a file that is in the library directory already
    public bool copies_file() {
        return copy_to_library && !file.has_prefix(AppDirs.get_import_dir());
    }
}

// What the workers of an import know of a file from its bytes (ImportAnalysisKind, in ImportDecision.vala). Each
// kind has the fields that are set for it: `result` and `refused_file` for REFUSED, `photo` for PHOTO, `video` for
// VIDEO. It is the one record of a refusal: analyze() refuses a file, and
// the write refuses one that was written and then cannot be imported (refuse()); nothing else changes it.
public class ImportAnalysis {
    public ImportAnalysisKind kind;
    public ImportResult result = ImportResult.SUCCESS;
    public File? refused_file = null;
    public PhotoAnalysis? photo = null;
    public VideoAnalysis? video = null;
    
    private ImportAnalysis(ImportAnalysisKind kind) {
        this.kind = kind;
    }
    
    public ImportAnalysis.refused(ImportResult result, File refused_file) {
        this(ImportAnalysisKind.REFUSED);
        this.result = result;
        this.refused_file = refused_file;
    }
    
    public ImportAnalysis.skipped() {
        this(ImportAnalysisKind.SKIPPED);
    }
    
    public ImportAnalysis.of_photo(PhotoAnalysis photo) {
        this(ImportAnalysisKind.PHOTO);
        this.photo = photo;
    }
    
    public ImportAnalysis.of_video(VideoAnalysis video) {
        this(ImportAnalysisKind.VIDEO);
        this.video = video;
    }
    
    // The write refuses the unit, whose report names `refused_file`
    public void refuse(ImportResult result, File refused_file) {
        kind = ImportAnalysisKind.REFUSED;
        this.result = result;
        this.refused_file = refused_file;
    }
    
    // The file is to be imported
    public bool is_kept() {
        return kind == ImportAnalysisKind.PHOTO || kind == ImportAnalysisKind.VIDEO;
    }
}

// What is known of a video before it is written: its metadata, read once from the file, which picks the folder of
// its copy and fills its row. GStreamer reads the rest (the preview frame, the duration) from a file, so that is
// read from the written copy (VideoReader.prepare_for_import()), and so is the metadata of a download, whose
// file is not on the disk before it is written (`read` is false).
public class VideoAnalysis {
    public bool read = false;
    public VideoMetadata? metadata = null;
    public Error? error = null;
    
    // `copy` is the file's copy in the library if it was streamed into it, which is read in place of the file
    public static VideoAnalysis of(ImportRequest request, File? copy) {
        VideoAnalysis analysis = new VideoAnalysis();
        if (request.job.downloads())
            return analysis;
        
        analysis.read = true;
        try {
            analysis.metadata = new VideoReader((copy != null) ? copy : request.file).read_metadata();
        } catch (Error err) {
            analysis.error = err;
        }
        
        return analysis;
    }
}

// What the workers wrote for a photo or a video (LibraryImportStages.write()): its file in the library and its
// modification time, the copy of the camera JPEG of a pair and the development that it is, the development of a RAW
// file, the thumbnails and the id they are written under, the row of a video, and the record of it all, which is
// undone if the file is not imported. A file that was written and then cannot be imported (a video that cannot be
// made ready, thumbnails that cannot be made or written) is refused by its analysis (ImportAnalysis.refuse()).
public class ImportWritten {
    public ImportMadeFiles made;
    // the files of the unit's members in the library, in the members' order (LibraryFiles.write_unit()); for a unit
    // that is imported where it is, its files
    public File[] files = {};
    // the first member's file, and its modification time
    public File file { get { return files[0]; } }
    public DateTime? final_timestamp = null;
    // the camera JPEG of a pair: member 1
    public File? camera_jpeg { get { return (files.length > 1) ? files[1] : null; } }
    // the CAMERA development of a pair: the copy of its camera JPEG
    public RawDevelopment? camera_development = null;
    // the development of a RAW file, made for the developer that RawDevelopment chose
    public RawDevelopment? raw_development = null;
    // the thumbnails that were written for a photo
    public PhotoThumbnails? thumbnails = null;
    // the row of a video and the thumbnails of its preview frame (VideoReader.prepare_for_import())
    public VideoRow? video_row = null;
    public Thumbnails? video_thumbnails = null;
    // the id the row of the photo or the video is to have: the thumbnails are written under it
    public PhotoID photo_id = PhotoID();
    public VideoID video_id = VideoID();
    
    public ImportWritten(owned ImportMadeFiles made) {
        this.made = (owned) made;
    }
}

// The part of an import that is done by the pipeline's workers (ImportStages): the analysis of a file from
// its bytes and its copy into the library. start_pipeline() makes the pipeline of a library import with them.
public class LibraryImportStages : ImportStages<ImportRequest, ImportAnalysis, ImportWritten> {
    // The pipeline of an import: its threads and the bytes of files it holds in memory at most. A cold NVMe disk
    // gives 6 GB/s to 4 read threads and 3.5 to one (commit 059fd057). The workers wait for the disk when they
    // copy, so there are 1.5 for each processor: 36 against 17 gave 575 to 615 JPEG files/s and 5% more for RAW
    // files (commit e4ad3e9c). The budget of 2 GB (about 80 RAW files of 25 MB ahead of the workers) was not
    // measured against other values.
    private const int READ_THREADS = 4;
    private const int64 BUDGET_MB = 2048;
    // a file above this is streamed and not held (FileFacts); the GFX100's RAW files (about 256 MB) are held
    private const int64 LARGE_FILE_MB = 512;
    
    private ImportID import_id;
    private RawDeveloper default_raw_developer;
    private ImportIndex index;
    private ImportJournal journal;
    private int64 large_bytes;
#if BENCHMARK
    // the members that were streamed, and the units of them that were moved from the folder of their guess
    public static int streamed_files = 0;
    public static int moved_units = 0;
    // every n-th file that is written fails to be written (SHOTWELL_BENCHMARK_FAIL_WRITE_EVERY)
    private int fail_write_every = 0;
    // the write of the n-th file finds the disk full (SHOTWELL_BENCHMARK_DISK_FULL_AT)
    private int disk_full_at = 0;
#endif
    
    private LibraryImportStages(ImportID import_id, RawDeveloper default_raw_developer, ImportIndex index,
        ImportJournal journal, int64 large_bytes) {
        this.import_id = import_id;
        this.default_raw_developer = default_raw_developer;
        this.index = index;
        this.journal = journal;
        this.large_bytes = large_bytes;
#if BENCHMARK
        fail_write_every = get_test_variable("SHOTWELL_BENCHMARK_FAIL_WRITE_EVERY");
        disk_full_at = get_test_variable("SHOTWELL_BENCHMARK_DISK_FULL_AT");
#endif
    }
    
    private static int get_work_threads() {
        return int.max(1, (int) get_num_processors() * 3 / 2);
    }
    
    // A value of the pipeline, or in a benchmark build the one that `variable` gives (for the thread cases of the
    // equivalence matrix and for measurements)
    private static int64 tuned(string variable, int64 value, int64 max) {
#if BENCHMARK
        string? text = Environment.get_variable(variable);
        int64 parsed = (text == null || text == "") ? 0 : int64.parse(text);
        if (parsed >= 1 && parsed <= max)
            return parsed;
#endif
        return value;
    }
    
    // Starts the pipeline of the import of `requests` into the library, with the import's id, the index of the
    // contents it knows and the journal of the files it writes. A file that is there is given as it is; a
    // download is made when its turn comes, in the order of the files, on the thread that hands them out (a
    // camera gives one at a time).
    public static ImportPipeline<ImportRequest, ImportAnalysis, ImportWritten> start_pipeline(
        Gee.List<ImportRequest> requests, ImportID import_id, ImportIndex index, ImportJournal journal,
        Cancellable cancellable) {
        int64 large_bytes = tuned("SHOTWELL_LARGE_FILE_MB", LARGE_FILE_MB, 1 << 20) * 1024 * 1024;
        LibraryImportStages stages = new LibraryImportStages(import_id,
            Config.Facade.get_instance().get_default_raw_developer(), index, journal, large_bytes);
        var items = new Gee.ArrayList<ImportItem<ImportRequest, ImportAnalysis, ImportWritten>>();
        foreach (ImportRequest request in requests) {
            if (request.needs_prepare())
                items.add(new ImportItem<ImportRequest, ImportAnalysis, ImportWritten>.lazy(stages.prepare, request));
            else
                items.add(new ImportItem<ImportRequest, ImportAnalysis, ImportWritten>(request));
        }
        
        var pipeline = new ImportPipeline<ImportRequest, ImportAnalysis, ImportWritten>(stages,
            (int) tuned("SHOTWELL_HASH_THREADS", READ_THREADS, 64),
            (int) tuned("SHOTWELL_IMPORT_WORKERS", get_work_threads(), 64),
            tuned("SHOTWELL_HASH_AHEAD_MB", BUDGET_MB, 1 << 20) * 1024 * 1024, LegacyHashes.may_match_any(),
            large_bytes);
        pipeline.start(items, cancellable);
        
        return pipeline;
    }
    
#if BENCHMARK
    public static int get_test_variable(string name) {
        string value = Environment.get_variable(name);
        
        return (value == null || value.length == 0) ? 0 : int.parse(value);
    }
#endif
    
    // Downloads the members into their reads, held in the budget of the pipeline (FileFacts.downloaded(), which the
    // readers hash), or, for one above the large size, into a name claimed for its unit (FileFacts.downloaded_to()).
    // Called by the pipeline on the thread that orders the files, for one unit at a time, in the order of the files
    // (a camera cannot give two at once).
    private void prepare(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item, Cancellable cancellable)
        throws Error {
        ImportRequest request = item.source;
        uint64 size = 0;
        for (int member = 0; member < request.member_count; member++) {
            if (!is_large(request.job_of(member).get_download_size()))
                size += request.job_of(member).get_download_size();
        }
        BudgetHold? hold = null;
        if (size > 0 && (hold = item.reserve((int64) size, cancellable)) == null)
            throw new IOError.CANCELLED("Cancelled while waiting for room for %s", request.job.get_source_identifier());
        
        // the hold goes with the first member's read; if a download throws, freeing the reads gives it back
        FileFacts?[] reads = new FileFacts?[request.member_count];
        ImportMadeFiles? made = null;
        File[]? names = null;
        try {
            for (int member = 0; member < request.member_count; member++) {
                BatchImportJob job = request.job_of(member);
                BudgetHold? member_hold = (member == 0) ? hold : null;
                if (!is_large(job.get_download_size())) {
                    reads[member] = new FileFacts.downloaded(job.download(cancellable), member_hold);
                    
                    continue;
                }
                
                if (names == null) {
                    made = new_record();
                    names = claim_guess(request, request.job.get_download_time(), made);
                }
                job.download_to(names[member], cancellable);
                LibraryFiles.finish_file(names[member], job.get_download_attributes());
                reads[member] = new FileFacts.downloaded_to(names[member], member_hold);
                count_streamed();
            }
        } catch (Error err) {
            if (made != null)
                made.undo();
            
            throw err;
        }
        if (names != null)
            reads[0].set_claim(names, made);
        item.facts = (owned) reads;
    }
    
    // A member above the large size, streamed into a name claimed for its unit if it is copied (the first member
    // to be streamed claims the unit's names, which go with the first member's facts), else only hashed
    public override FileFacts stream_member(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item, int member,
        string path, bool with_md5, Cancellable cancellable) throws Error {
        ImportRequest request = item.source;
        if (!request.copies_file())
            return BufferedFileReader.stream(path, null, with_md5, cancellable);
        
        FileFacts? first = item.facts_of(0);
        File[]? names = (first != null) ? first.get_claimed() : null;
        ImportMadeFiles? made = null;
        if (names == null) {
            made = new_record();
            int64 mtime = (first != null) ? first.mtime : mtime_of(path);
            names = claim_guess(request, new DateTime.from_unix_utc(mtime), made);
        }
        
        try {
            FileFacts facts = BufferedFileReader.stream(path, names[member], with_md5, cancellable);
            LibraryFiles.finish_file(names[member], request.file_of(member));
            if (made != null)
                ((first != null) ? first : facts).set_claim(names, made);
            count_streamed();
            
            return facts;
        } catch (Error err) {
            if (made != null)
                made.undo();
            
            throw err;
        }
    }
    
    private bool is_large(uint64 size) {
        return large_bytes > 0 && size > large_bytes;
    }
    
    private static int64 mtime_of(string path) {
        Posix.Stat info;
        
        return (Posix.stat(path, out info) == 0) ? (int64) info.st_mtime : 0;
    }
    
    private ImportMadeFiles new_record() {
        return new ImportMadeFiles(journal.add, LibraryMonitor.unblacklist_file);
    }
    
    // The names the members of a unit have in the library before the date of its metadata is known: in the folder of
    // `time`, which is the folder of the unit when its metadata has the same day or no date (write_files())
    private File[] claim_guess(ImportRequest request, DateTime? time, ImportMadeFiles made) throws Error {
        File[] names = LibraryFiles.claim_unit(unit_basenames(request), null, time, made.tell);
        foreach (File name in names) {
            made.record(name);
            made.hold(name);
        }
        
        return names;
    }
    
    // The names that the members are given in the library: their own, or what the job of a download gives
    private static string[] unit_basenames(ImportRequest request) {
        string[] basenames = {};
        for (int member = 0; member < request.member_count; member++) {
            basenames += request.job.downloads() ? request.job_of(member).get_basename()
                : request.file_of(member).get_basename();
        }
        
        return basenames;
    }
    
    private static void count_streamed() {
#if BENCHMARK
        AtomicInt.inc(ref streamed_files);
#endif
    }
    
    // A streamed member, for the analysis of a photo, which reads the bytes: the file it was streamed into, or the
    // file itself, mapped
    private static void map_streamed(FileFacts? facts, File file) throws Error {
        if (facts != null && facts.contents == null)
            facts.contents = new MappedFile(((facts.copy != null) ? facts.copy : file).get_path(), false).get_bytes();
    }
    
    // a unit's members are the request's (for a download, the paths the job has them under)
    public override int member_count(ImportRequest request) {
        return request.member_count;
    }
    
    public override string member_path(ImportRequest request, int member) {
        return request.file_of(member).get_path();
    }
    
    // The JPEG of a pair whose RAW file the library has is not read: the RAW file is a duplicate, and nothing is
    // made of either
    public override bool wants_member(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item, int member) {
        return !index.in_library(item.facts_of(0).hashes.xxh3);
    }
    
    // The analyzer of the file's kind: a photo's from its bytes (PhotoAnalyzer, which takes the format that the
    // bytes have), or a video's (VideoAnalysis). The listing gives only photos and videos (ImportList).
    public override ImportAnalysis analyze(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item) throws Error {
        ImportRequest request = item.source;
        FileFacts facts = item.facts_of(0);
        File file = request.file;
        
        if (index.is_duplicate(facts.hashes.xxh3, item.sequence, file))
            return new ImportAnalysis.skipped();
        
        if (request.is_video)
            return new ImportAnalysis.of_video(VideoAnalysis.of(request, facts.copy));
        
        // member 1, the JPEG that the camera made with a RAW file, read with it. One that could not be read has no
        // row from its bytes: a unit that is copied then fails to write (write_files()), and one imported where it
        // is gets the JPEG's row from its file (RawDevelopment.camera())
        FileFacts? camera_jpeg = (request.format == PhotoFileFormat.RAW) ? item.facts_of(1) : null;
        map_streamed(facts, file);
        if (camera_jpeg != null)
            map_streamed(camera_jpeg, request.file_of(1));
        
        PhotoAnalysis photo = PhotoAnalyzer.analyze(request.get_path(), facts, import_id, camera_jpeg);
        if (photo.result != ImportResult.SUCCESS)
            return new ImportAnalysis.refused(photo.result, file);
        
        return new ImportAnalysis.of_photo(photo);
    }
    
    // Writes a photo or a video to import, and returns the record of it; null for any other file. A write that
    // fails undoes what it made, and throws.
    public override ImportWritten write(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item,
        ImportAnalysis analysis) throws Error {
        if (!analysis.is_kept())
            return null;
        
#if BENCHMARK
        if (fail_write_every > 0 && (item.sequence + 1) % fail_write_every == 0)
            throw new FileError.ACCES("%s: not written (SHOTWELL_BENCHMARK_FAIL_WRITE_EVERY)", item.source.get_path());
        if (disk_full_at > 0 && item.sequence + 1 == disk_full_at)
            throw new IOError.NO_SPACE("%s: not written (SHOTWELL_BENCHMARK_DISK_FULL_AT)", item.source.get_path());
#endif
        // the names claimed for a streamed member are the record's from here on
        File[]? claimed;
        ImportMadeFiles? claim = item.facts_of(0).take_claim(out claimed);
        ImportWritten written = new ImportWritten((claim != null) ? claim : new_record());
        try {
            if (item.source.is_video)
                write_video(item, analysis, written, claimed);
            else
                write_photo(item, analysis, written, claimed);
        } catch (Error err) {
            written.made.undo();
            
            throw err;
        }
        
        return written;
    }
    
    // The files of the request in the library, its unit (the file, and the camera JPEG of a pair), written by
    // LibraryFiles.write_unit() from the bytes that were read, not by reading the files again. A copy and a
    // download are written the same way: the folder is picked by `metadata`, which was read from the bytes, and
    // where it has no date by the time of the file (the reader's look at it, or for a download the time the job
    // gives: BatchImportJob.get_download_time()). They differ only in the names and the attributes the files are
    // given: their own, or what the job of a download gives (get_basename(), get_download_attributes()). The files
    // go into the record before they are made under their names, and the writer leaves them blacklisted. A file that
    // is not copied is imported where it is, with its JPEG.
    private void write_files(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item, MediaMetadata? metadata,
        ImportWritten written, File[]? claimed) throws Error {
        ImportRequest request = item.source;
        FileFacts facts = item.facts_of(0);
        File[] members = new File[request.member_count];
        for (int member = 0; member < request.member_count; member++)
            members[member] = request.file_of(member);
        written.files = members;
        bool downloads = request.job.downloads();
        if (!downloads && !request.copies_file())
            return;
        
        LibraryFiles.UnitFile[] unit = {};
        for (int member = 0; member < request.member_count; member++) {
            File file = request.file_of(member);
            BatchImportJob job = request.job_of(member);
            FileFacts? read = item.facts_of(member);
            // only a member after the first can be without a read: the camera JPEG
            if (read == null)
                throw new FileError.FAILED("The JPEG %s has no bytes".printf(file.get_path()));
            // a streamed member is in its claimed file already; its contents are a mapping of that file
            Bytes? contents = (read.copy != null) ? null : read.contents;
            unit += downloads
                ? new LibraryFiles.UnitFile(job.get_basename(), contents, job.get_download_attributes())
                : new LibraryFiles.UnitFile(file.get_basename(), contents, file);
        }
        
        DateTime? time = downloads ? request.job.get_download_time() : new DateTime.from_unix_utc(facts.mtime);
        if (claimed != null) {
            written.files = place_claimed(request, unit, metadata, time, claimed, written.made);
        } else {
            // the journal is told of each name before it is claimed; the record has only the names that were claimed
            written.files = LibraryFiles.write_unit(unit, metadata, time, written.made.tell);
            foreach (File file in written.files) {
                written.made.record(file);
                written.made.hold(file);
            }
        }
        
        // the reports name a download by its copy (BatchImport.reported_file())
        if (downloads)
            index.rename(facts.hashes.xxh3, item.sequence, written.file);
    }
    
    // A unit whose names were claimed before its metadata was read (claim_guess()): moved to the folder that its
    // metadata gives if that is another one, and its members in memory written into its names. A move claims the
    // names in the other folder, renames the files over them, and gives up the names of the guess.
    private File[] place_claimed(ImportRequest request, LibraryFiles.UnitFile[] unit, MediaMetadata? metadata,
        DateTime? time, File[] claimed, ImportMadeFiles made) throws Error {
        File[] files = claimed;
        if (!LibraryFiles.folder_for(metadata, time).equal(claimed[0].get_parent())) {
            files = LibraryFiles.claim_unit(unit_basenames(request), metadata, time, made.tell);
            foreach (File file in files) {
                made.record(file);
                made.hold(file);
            }
            for (int member = 0; member < files.length; member++) {
                claimed[member].move(files[member], FileCopyFlags.OVERWRITE | FileCopyFlags.NOFOLLOW_SYMLINKS);
                made.forget(claimed[member]);
            }
#if BENCHMARK
            AtomicInt.inc(ref moved_units);
#endif
        }
        LibraryFiles.write_claimed(files, unit);
        
        return files;
    }
    
    private void write_photo(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item, ImportAnalysis analysis,
        ImportWritten written, File[]? claimed) throws Error {
        PhotoAnalysis photo = analysis.photo;
        FileFacts facts = item.facts_of(0);
        write_files(item, photo.metadata, written, claimed);
        File final_file = written.file;
        // the row has the modification time of the file in the library, whatever the copy gave it
        written.final_timestamp = query_file_modified(final_file);
        
        // the camera JPEG of a pair is its CAMERA development: its row from what its bytes told, or else read from
        // the copy
        File? camera_jpeg = written.camera_jpeg;
        if (camera_jpeg != null)
            written.camera_development = RawDevelopment.camera(photo.camera_backing, camera_jpeg,
                (photo.camera_backing != null) ? query_file_modified(camera_jpeg) : null);
        
        // a RAW file is developed here, with the metadata and the bytes that are at hand, and not by the main
        // thread: the default developer, and what the file has, decide what is made
        written.thumbnails = photo.thumbnails;
        if (photo.row.master.file_format == PhotoFileFormat.RAW) {
            RawReader reader = (RawReader) PhotoFileFormat.RAW.create_reader(final_file.get_path());
            if (photo.metadata != null)
                reader.use_metadata(photo.metadata);
            if (facts.contents != null)
                reader.use_contents(facts.contents);
            // the photo has the camera JPEG unless the library cannot have it (Photo.add_development())
            bool has_camera = written.camera_development != null && written.camera_development.read_error == null;
            // the development's file is in the record from its name on, so that an undo deletes it even when no
            // image was written into it
            RawDevelopment development = RawDevelopment.make(reader, default_raw_developer, has_camera,
                written.made.add);
            written.raw_development = development;
            
            // a pair has the thumbnails of the image that its photo shows; one that has none is refused, and what
            // was written for it is undone with the others
            if (photo.pair) {
                ImportResult made = PhotoAnalyzer.make_pair_thumbnails(photo, final_file.get_path(), facts,
                    item.facts_of(1), development, written.camera_development);
                if (made != ImportResult.SUCCESS) {
                    analysis.refuse(made, final_file);
                    
                    return;
                }
            }
        }
        
        ImportResult thumbnails = write_thumbnails(item.source, photo.row.master.file_format, written);
        if (thumbnails != ImportResult.SUCCESS)
            analysis.refuse(thumbnails, final_file);
    }
    
    // The row of the photo or the video gets its id now, and its thumbnails are written under it, as the thumbnail
    // cache keeps them (Photo.thumbnail_format_for() the photo's `format`, Video.get_preferred_thumbnail_format()),
    // and go into the record. Not SUCCESS if they cannot be written (the result of the error): the unit is then not
    // imported.
    private ImportResult write_thumbnails(ImportRequest request, PhotoFileFormat format, ImportWritten written) {
        try {
            if (written.video_row != null) {
                written.video_id = VideoTable.get_instance().reserve_id();
                ThumbnailCache.write_pixbufs_for(Video.thumbnail_name_for(written.video_id),
                    written.video_thumbnails, PhotoFileFormat.get_system_default_format(), written.made.add);
            } else {
                written.photo_id = PhotoTable.get_instance().reserve_id();
                string name = Photo.thumbnail_name_for(written.photo_id);
                PhotoThumbnails thumbnails = written.thumbnails;
                if (thumbnails.encoded != null)
                    ThumbnailCache.write_encoded_for(name, thumbnails.encoded, written.made.add);
                else
                    ThumbnailCache.write_pixbufs_for(name, thumbnails.pixbufs, Photo.thumbnail_format_for(format),
                        written.made.add);
            }
        } catch (Error err) {
            warning("Not importing %s: unable to write its thumbnails: %s", request.file.get_path(), err.message);
            
            return ImportResult.convert_error(err, ImportResult.FILE_ERROR);
        }
        
        return ImportResult.SUCCESS;
    }
    
    private void write_video(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> item, ImportAnalysis analysis,
        ImportWritten written, File[]? claimed) throws Error {
        VideoAnalysis video = analysis.video;
        ImportRequest request = item.source;
        FileFacts facts = item.facts_of(0);
        // the copy is made in the folder that the metadata of the video gives, as LibraryFiles.duplicate() chooses
        // it (without metadata, by the modification time of the file); GStreamer then reads what it needs of the
        // copy (the preview frame, the duration)
        write_files(item, video.metadata, written, claimed);
        File final_file = written.file;
        
        // a video that cannot be made ready is refused, and what was written for it is undone with the others
        ImportResult ready = VideoReader.prepare_for_import(final_file, import_id, facts.hashes.xxh3, video,
            request.job.get_exposure_time_override(), out written.video_row, out written.video_thumbnails);
        if (ready != ImportResult.SUCCESS) {
            analysis.refuse(ready, final_file);
            
            return;
        }
        
        ImportResult thumbnails = write_thumbnails(request, PhotoFileFormat.UNKNOWN, written);
        if (thumbnails != ImportResult.SUCCESS)
            analysis.refuse(thumbnails, final_file);
    }
}
