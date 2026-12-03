/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The part of the import of files into the library that is done by the workers of the pipeline, before and
// without the main thread: how a file is analyzed and written (LibraryImportStages), and what has to be
// known about it (ImportRequest) and made of it (ImportAnalysis). What the library decides about the outcomes is in
// BatchImport.

// A file of an import, with what the source of the import knows about it
public class ImportRequest : Object {
    public BatchImportJob job;
    // null until the job has made it, for a file that is not there yet (a camera downloads it)
    public File? file;
    public File? associated;
    public BatchImportJob? associated_job;
    public bool copy_to_library;
    public bool is_video = false;
    
    // BatchImportJob.download(): the bytes of `file` and `associated`, which the stages write where they are (in the
    // staging folder of the file: staged_path()); a file whose attributes each is to be given (as File.copy() gives
    // them), or null; and what their final names are made from: the name of the file and the time that picks its
    // folder (as generate_unique_file() takes them), and the name of the associated file, which goes next to it
    public bool in_memory = false;
    public Bytes? contents = null;
    public Bytes? associated_contents = null;
    public File? attributes_of = null;
    public File? associated_attributes_of = null;
    public string? download_basename = null;
    public DateTime? download_time = null;
    public string? associated_basename = null;
    
    // where the stages write what they make for the file, and its place in the order of the import
    public ImportStaging? staging = null;
    public int64 sequence = -1;
    
    // what the import made for the file, undone if it is not imported
    public ImportMadeFiles made = new ImportMadeFiles((file) => { LibraryMonitor.unblacklist_file(file); });
    // the final names in the library that the main thread gave the files, blacklisted from the LibraryMonitor until
    // the photo is in the collections of the library (StagedFile.place_in_library())
    public Gee.ArrayList<File> placed = new Gee.ArrayList<File>();
    
    // Takes the final names off the blacklist
    public void release_placed() {
        foreach (File file in placed)
            LibraryMonitor.unblacklist_file(file);
        placed.clear();
    }
    
    public ImportRequest(BatchImportJob job, File? file, File? associated, BatchImportJob? associated_job,
        bool copy_to_library) {
        this.job = job;
        this.file = file;
        this.associated = associated;
        this.associated_job = associated_job;
        this.copy_to_library = copy_to_library;
        if (file != null)
            is_video = VideoReader.is_supported_video_file(file);
    }
    
    // A job has still to make the file, or its associated file (a camera downloads them): prepare() does it
    public bool needs_prepare() {
        return file == null || (associated == null && associated_job != null);
    }
    
    // Makes the file of the job, if it does not have it yet, and its associated file: called by the pipeline on
    // the thread that orders the files, for one file at a time, in the order of the files (a camera cannot
    // give two at once). Returns the path of the file, and gives the item the path of the associated file.
    public string prepare(ImportItem item, Cancellable cancellable) throws Error {
        if (file == null)
            make_file(item, cancellable);

        // a job can make the file associated with its own (a camera downloads the JPEG of a RAW file with it)
        if (associated == null)
            associated = job.get_associated_file();

        if (associated == null && associated_job != null) {
            try {
                if (!associated_job.prepare(out associated, out copy_to_library, cancellable))
                    warning("Unable to get the file of %s", associated_job.get_source_identifier());
            } catch (Error err) {
                if (err is IOError.CANCELLED)
                    throw err;
                
                warning("Unable to get the file of %s: %s", associated_job.get_source_identifier(),
                    err.message);
            }
        }
        
        is_video = VideoReader.is_supported_video_file(file);
        item.associated_path = (associated != null) ? associated.get_path() : null;
        if (in_memory) {
            // the readers take the bytes from the item, and the stages write them from the facts
            item.contents = contents;
            item.associated_contents = associated_contents;
            contents = null;
            associated_contents = null;
        }
        
        return file.get_path();
    }
    
    // The job downloads its file into memory, held in the budget of the pipeline, or else makes it its own way
    private void make_file(ImportItem item, Cancellable cancellable) throws Error {
        sequence = item.sequence;
        uint64 size = job.get_download_size();
        if (size > 0 && !item.reserve((int64) size, cancellable))
            throw new IOError.CANCELLED("Cancelled while waiting for room for %s", job.get_source_identifier());
        
        if (job.download(this, cancellable)) {
            in_memory = true;
            copy_to_library = false;
            
            return;
        }
        
        item.release_contents();
        if (!job.prepare(out file, out copy_to_library, cancellable))
            throw new FileError.FAILED("Unable to get the file of %s".printf(job.get_source_identifier()));
    }
    
    // A file named `basename` in the staging folder of this file (made here), for download() to say where the stages
    // write its bytes
    public File staged_path(string basename) throws Error {
        return staging.folder_for(sequence).get_child(basename);
    }
    
    // The path of the file, also while the job has not made it: where the job says it is
    public string get_path() {
        return (file != null) ? file.get_path()
            : File.new_for_path(job.get_path()).get_child(job.get_basename()).get_path();
    }
    
    // The file is copied into the library when it is written: never a file that is in the library directory already
    public bool copies_file() {
        return copy_to_library && !file.has_prefix(AppDirs.get_import_dir());
    }
}

// What the workers of an import made of a file (ImportAnalysisKind, in ImportDecision.vala). Each kind has the
// fields that are set for it: `result` for the two kinds that are refused, `refused_file` for REFUSED, `photo` for
// PHOTO, `video` for VIDEO, and the files written for a photo or a video (a video that is refused after it was
// written keeps them).
//
// final_file and final_associated_file are where the file and the camera JPEG of a pair are: the file itself for
// one imported where it is, or else the staged file until the main thread has given it its name
// (place_in_library()). staged_master and staged_associated say what those names are made from.
public class ImportAnalysis {
    public ImportAnalysisKind kind;
    public ImportResult result = ImportResult.SUCCESS;
    public File? refused_file = null;
    public PhotoAnalysis? photo = null;
    public VideoImportParams? video = null;
    public File? final_file = null;
    // the copy of the camera JPEG of a pair
    public File? final_associated_file = null;
    public StagedFile? staged_master = null;
    public StagedFile? staged_associated = null;
    // the thumbnails, as the photo or the video shows them, in the order of ThumbnailCache.ALL_SIZES: named after
    // its id once it has a row
    public File[]? staged_thumbnails = null;
    
    private ImportAnalysis(ImportAnalysisKind kind) {
        this.kind = kind;
    }
    
    public ImportAnalysis.refused_by_name(ImportResult result) {
        this(ImportAnalysisKind.REFUSED_BY_NAME);
        this.result = result;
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
    
    public ImportAnalysis.of_video() {
        this(ImportAnalysisKind.VIDEO);
    }
    
    // A photo or a video that was written and then could not be imported (a video that could not be made ready,
    // thumbnails that could not be written): refused, and the report names what was written for it
    public void refuse_written(ImportResult result) {
        assert(is_kept() && final_file != null);
        
        kind = ImportAnalysisKind.REFUSED;
        this.result = result;
        refused_file = final_file;
    }
    
    // The file is to be imported
    public bool is_kept() {
        return kind == ImportAnalysisKind.PHOTO || kind == ImportAnalysisKind.VIDEO;
    }
}

// The part of an import that is done by the pipeline's workers (ImportStages): the analysis of a file from
// its bytes and its copy into the library.
public class LibraryImportStages : ImportStages<ImportAnalysis> {
    private ImportID import_id;
    private RawDeveloper default_raw_developer;
    private ImportIndex index;
#if BENCHMARK
    // for the equivalence matrix: every n-th file fails, or is skipped
    private int fail_every = 0;
    private int skip_every = 0;
#endif
    
    public LibraryImportStages(ImportID import_id, RawDeveloper default_raw_developer, ImportIndex index) {
        this.import_id = import_id;
        this.default_raw_developer = default_raw_developer;
        this.index = index;
#if BENCHMARK
        fail_every = get_test_variable("SHOTWELL_FAIL_EVERY");
        skip_every = get_test_variable("SHOTWELL_SKIP_EVERY");
#endif
    }
    
#if BENCHMARK
    private static int get_test_variable(string name) {
        string value = Environment.get_variable(name);
        
        return (value == null || value.length == 0) ? 0 : int.parse(value);
    }
#endif
    
    // The JPEG of a pair whose RAW file the library has is not read: the RAW file is a duplicate, and nothing is
    // made of either
    public override bool wants_associated(FileFacts facts) {
        return !index.in_library(facts.hashes.xxh3);
    }
    
    public override ImportAnalysis analyze(FileFacts facts) throws Error {
        ImportRequest request = (ImportRequest) facts.source_data;
        File file = request.file;
        
        PhotoFileFormat format = PhotoFileFormat.get_by_file_extension(file);
        if (!request.is_video) {
            if (!Photo.is_file_image(file))
                return new ImportAnalysis.refused_by_name(ImportResult.NOT_AN_IMAGE);
            if (!PhotoFileFormat.is_file_supported(file) || format == PhotoFileFormat.UNKNOWN) {
                warning("Skipping %s: unrecognized file extension", file.get_path());
                
                return new ImportAnalysis.refused_by_name(ImportResult.UNSUPPORTED_FORMAT);
            }
        }
        
#if BENCHMARK
        // the test variables count the files, in the order of the files
        int64 count = facts.sequence + 1;
        if (fail_every > 0 && count % fail_every == 0)
            return new ImportAnalysis.refused_by_name(ImportResult.FILE_ERROR);
        if (skip_every > 0 && count % skip_every == 0)
            return new ImportAnalysis.refused_by_name(ImportResult.NOT_A_FILE);
#endif
        
        if (index.is_duplicate(facts.hashes.xxh3, facts.sequence))
            return new ImportAnalysis.skipped();
        
        // a video is made ready when it is written; a photo is analyzed from its bytes
        if (request.is_video)
            return new ImportAnalysis.of_video();
        
        // the JPEG that the camera made with a RAW file, read with it; if it could not be read it is copied from
        // the disk, and associated, as it always was
        FileFacts? camera_jpeg = (format == PhotoFileFormat.RAW) ? facts.associated : null;
        
        PhotoAnalysis photo = PhotoAnalyzer.analyze(facts, import_id, camera_jpeg,
            default_raw_developer != RawDeveloper.SHOTWELL);
        if (photo.result != ImportResult.SUCCESS)
            return new ImportAnalysis.refused(photo.result, file);
        
        return new ImportAnalysis.of_photo(photo);
    }
    
    public override void write(FileFacts facts, ImportAnalysis analysis) throws Error {
        if (!analysis.is_kept())
            return;
        
        ImportRequest request = (ImportRequest) facts.source_data;
        if (request.is_video) {
            write_video(facts, request, analysis);
            
            return;
        }
        
        PhotoAnalysis photo = analysis.photo;
        // A copy, or a download, is written into the staging folder of the file, from the bytes that were read;
        // the main thread gives it its final name. A file imported where it is stays where it is.
        File final_file = request.file;
        if (request.in_memory) {
            LibraryFiles.stage_contents(request.file, facts.contents, request.attributes_of);
            analysis.staged_master = new StagedFile.by_date(request.file, request.download_basename,
                request.download_time);
        } else if (request.copies_file()) {
            analysis.staged_master = LibraryFiles.stage_bytes(request.staging.folder_for(facts.sequence), request.file,
                photo.metadata, facts.contents);
            final_file = analysis.staged_master.file;
        }
        if (analysis.staged_master != null)
            request.made.add(analysis.staged_master.file);
        
        analysis.final_file = final_file;
        photo.row.master.filepath = final_file.get_path();
        // the row has the modification time of the file in the library, whatever the copy gave it (the final name
        // is the same file)
        photo.row.master.timestamp = query_file_modified(final_file);
        
        // the camera JPEG of a pair, the same way, and its row
        if (request.associated != null) {
            File camera_file = request.associated;
            if (request.in_memory) {
                if (facts.associated == null)
                    throw new FileError.FAILED("The download of %s has no bytes".printf(request.associated.get_path()));
                LibraryFiles.stage_contents(request.associated, facts.associated.contents,
                    request.associated_attributes_of);
                analysis.staged_associated = new StagedFile.next_to_master(request.associated,
                    request.associated_basename, null);
            } else if (request.copies_file()) {
                File folder = request.staging.folder_for(facts.sequence);
                analysis.staged_associated = (photo.camera_contents != null)
                    ? LibraryFiles.stage_bytes(folder, request.associated, photo.camera_metadata, photo.camera_contents)
                    : LibraryFiles.stage_copy(folder, request.associated);
                camera_file = analysis.staged_associated.file;
            }
            if (analysis.staged_associated != null)
                request.made.add(analysis.staged_associated.file);
            
            analysis.final_associated_file = camera_file;
            if (photo.camera_backing != null) {
                photo.camera_backing.filepath = camera_file.get_path();
                photo.camera_backing.timestamp = query_file_modified(camera_file);
            }
        }
        
        // a RAW file is developed here, with the metadata and the bytes that are at hand, and not by the main
        // thread (the default developer decides what is made)
        if (photo.row.master.file_format == PhotoFileFormat.RAW) {
            photo.raw_development = Photo.prepare_raw_development_for_import(final_file,
                analysis.final_associated_file != null, default_raw_developer, photo.metadata, facts.contents);
            PreparedRawDevelopment? made_development = photo.raw_development;
            if (made_development != null)
                request.made.add_undo(() => { made_development.delete_if_unused(); });
            
            // a pair whose photo shows a development of the RAW file has the thumbnails of that image
            PreparedRawDevelopment? development = photo.raw_development;
            if (analysis.final_associated_file != null && photo.camera_backing == null && development != null
                && development.row != null && development.readable)
                PhotoAnalyzer.make_development_thumbnails(photo, development.row, development.developer);
        }
        
        stage_thumbnails(facts, request, analysis);
    }
    
    // Writes the thumbnails into the staging folder of the file, as the thumbnail cache keeps them for the photo or
    // the video (Photo.get_preferred_thumbnail_format(), Video.get_preferred_thumbnail_format())
    //
    // A photo whose thumbnails cannot be written is not imported, with the result of the error: the thumbnail writer
    // of the main thread reported it that way when it could not write them.
    private void stage_thumbnails(FileFacts facts, ImportRequest request, ImportAnalysis analysis) throws Error {
        File folder = request.staging.thumbnails_folder_for(facts.sequence);
        try {
            if (analysis.video != null) {
                analysis.staged_thumbnails = ThumbnailCache.stage_pixbufs(folder, analysis.video.thumbnails,
                    PhotoFileFormat.get_system_default_format());
            } else if (analysis.photo.thumbnails != null) {
                analysis.staged_thumbnails = ThumbnailCache.stage_encoded(folder, analysis.photo.thumbnails);
            } else {
                PhotoFileFormat format = analysis.photo.row.master.file_format;
                analysis.staged_thumbnails = ThumbnailCache.stage_pixbufs(folder, analysis.photo.pixbuf_thumbnails,
                    format.can_write_image() ? format : PhotoFileFormat.get_system_default_format());
            }
        } catch (Error err) {
            warning("Not importing %s: unable to write its thumbnails: %s", request.file.get_path(), err.message);
            analysis.refuse_written(ImportResult.convert_error(err, ImportResult.FILE_ERROR));
            
            return;
        }
        
        foreach (File staged in analysis.staged_thumbnails)
            request.made.add(staged);
    }
    
    private void write_video(FileFacts facts, ImportRequest request, ImportAnalysis analysis) throws Error {
        // the copy is made from the bytes that were read, in the folder that the metadata of the video gives, as
        // LibraryFiles.duplicate() chooses it; GStreamer then reads what it needs of the copy (the preview frame,
        // the duration) and the metadata again
        File final_file = request.file;
        if (request.in_memory) {
            LibraryFiles.stage_contents(request.file, facts.contents, request.attributes_of);
            analysis.staged_master = new StagedFile.by_date(request.file, request.download_basename,
                request.download_time);
        } else if (request.copies_file()) {
            VideoMetadata? metadata = null;
            try {
                metadata = new VideoReader(request.file).read_metadata();
            } catch (Error err) {
                // the folder is chosen by the modification time of the file, as duplicate() does
            }
            analysis.staged_master = LibraryFiles.stage_bytes(request.staging.folder_for(facts.sequence), request.file,
                metadata, facts.contents);
            final_file = analysis.staged_master.file;
        }
        if (analysis.staged_master != null)
            request.made.add(analysis.staged_master.file);
        
        analysis.final_file = final_file;
        analysis.video = new VideoImportParams(final_file, import_id, facts.hashes.xxh3, new Thumbnails(),
            request.job.get_exposure_time_override());
        // a video that cannot be made ready is refused, and what was written for it is undone with the others
        ImportResult ready = VideoReader.prepare_for_import(analysis.video);
        if (ready != ImportResult.SUCCESS) {
            analysis.refuse_written(ready);
            
            return;
        }
        
        stage_thumbnails(facts, request, analysis);
    }
}
