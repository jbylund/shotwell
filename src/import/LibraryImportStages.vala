/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The part of the import of files into the library that is done by the workers of the pipeline, before and
// without the main thread: how a file is analyzed and written (LibraryImportStages), and what has to be
// known about it (PreparedFile, ImportRequest) and made of it (ReadyForImport). What the library decides about
// the outcomes is in BatchImport.

// What the import knows about a file before it is imported: where it is, what its job says about it, its
// contents (hashed), and whether it is copied into the library.
public class PreparedFile {
    public BatchImportJob job;
    public ImportResult result;
    public File file;
    public File? associated_file = null;
    public string source_id;
    public string dest_id;
    public bool copy_to_library;
    public string? exif_md5;
    public ContentHashes thumbnail;
    // XXH3 always; the MD5 only if a row of the library that has no XXH3 could be this file
    public ContentHashes full;
    public PhotoFileFormat file_format;
    public uint64 filesize;
    public bool is_video;
    public PreparedFile(BatchImportJob job, File file, File? associated_file, string source_id, string dest_id, 
        bool copy_to_library, string? exif_md5, ContentHashes thumbnail, ContentHashes full, 
        PhotoFileFormat file_format, uint64 filesize, bool is_video = false) {
        this.job = job;
        this.result = ImportResult.SUCCESS;
        this.file = file;
        this.associated_file = associated_file;
        this.source_id = source_id;
        this.dest_id = dest_id;
        this.copy_to_library = copy_to_library;
        this.exif_md5 = exif_md5;
        this.thumbnail = thumbnail;
        this.full = full;
        this.file_format = file_format;
        this.filesize = filesize;
        this.is_video = is_video;
    }
}


// A file that has been copied into the library and made ready for its row: what the main thread needs to
// register it. A photo has its row, its keywords and what a RAW file or a pair adds to it; a video has the
// parameters of the video import.
public class ReadyForImport {
    public File final_file;
    public PreparedFile prepared_file;
    public VideoImportParams? video_import_params = null;
    public BatchImportResult batch_result;
    public bool is_video;
    
    // the photo
    public PhotoRow? row = null;
    public Gee.Collection<string>? keywords = null;
    public Gee.Set<string>? hierarchical_keywords = null;
    // the camera JPEG of a RAW+JPEG pair, and the development of a RAW file that the worker made
    public File? final_associated_file = null;
    public PreparedRawDevelopment? raw_development = null;
    // the image the thumbnails of a pair were made from, and its developer
    public BackingPhotoRow? thumbnails_backing = null;
    public RawDeveloper thumbnails_developer = RawDeveloper.CAMERA;
    // the camera JPEG of a pair as its row, when the worker has read it (nothing is read again to add it)
    public BackingPhotoRow? camera_development = null;
    // The thumbnails as JPEG files, or as pixbufs for a photo that keeps them in its own format, and the picture to
    // report for the photo
    public EncodedThumbnail[]? encoded = null;
    public Thumbnails? thumbnails = null;
    public Gdk.Pixbuf? preview = null;
    
    public ReadyForImport.from_analysis(File final_file, File? final_associated_file, PreparedFile prepared_file,
        PhotoAnalysis analysis, BatchImportResult batch_result) {
        this.final_file = final_file;
        this.final_associated_file = final_associated_file;
        this.prepared_file = prepared_file;
        this.batch_result = batch_result;
        is_video = false;
        row = analysis.row;
        keywords = analysis.keywords;
        hierarchical_keywords = analysis.hierarchical_keywords;
        raw_development = analysis.raw_development;
        camera_development = analysis.camera_backing;
        thumbnails_backing = analysis.thumbnails_backing;
        thumbnails_developer = analysis.thumbnails_developer;
        encoded = analysis.thumbnails;
        thumbnails = analysis.pixbuf_thumbnails;
        preview = analysis.get_preview();
    }
    
    public ReadyForImport.from_video(File final_file, PreparedFile prepared_file, VideoImportParams params,
        BatchImportResult batch_result) {
        this.final_file = final_file;
        this.prepared_file = prepared_file;
        this.batch_result = batch_result;
        video_import_params = params;
        is_video = true;
    }
    
    public BatchImportResult abort() {
        // if file copied, delete it (and its camera JPEG)
        if (final_associated_file != null && prepared_file.copy_to_library) {
            try {
                final_associated_file.delete(null);
            } catch (Error err) {
                warning("Unable to delete copy of imported file (aborted import) %s: %s",
                    final_associated_file.get_path(), err.message);
            }
        }
        if (final_file != null && final_file != prepared_file.file) {
            debug("Deleting aborted import copy %s", final_file.get_path());
            try {
                final_file.delete(null);
            } catch (Error err) {
                warning("Unable to delete copy of imported file (aborted import) %s: %s",
                    final_file.get_path(), err.message);
            }
        }
        
        // if the RAW file was developed by the import worker, delete the development
        if (raw_development != null)
            raw_development.delete_if_unused();
        
        batch_result = new BatchImportResult(prepared_file.job, prepared_file.file,         
            prepared_file.job.get_source_identifier(), prepared_file.job.get_dest_identifier(), 
            null, ImportResult.USER_ABORT);
        
        return batch_result;
    }
    
    public Thumbnails? get_thumbnails() {
        return is_video ? video_import_params.thumbnails : thumbnails;
    }
}

// A file of an import, with what the source of the import knows about it
public class ImportRequest : Object {
    public BatchImportJob job;
    // null until the job has made it, for a file that is not there yet (a camera downloads it)
    public File? file;
    public File? associated;
    public BatchImportJob? associated_job;
    public bool copy_to_library;
    public bool is_video = false;
    
    public ImportRequest(BatchImportJob job, File? file, File? associated, BatchImportJob? associated_job,
        bool copy_to_library) {
        this.job = job;
        this.file = file;
        this.associated = associated;
        this.associated_job = associated_job;
        this.copy_to_library = copy_to_library;
    }
    
    // Makes the file of the job, if it does not have it yet, and its associated file: called by the pipeline on
    // the thread that orders the files, for one file at a time, in the order of the files (a camera cannot
    // give two at once). Returns the path of the file.
    public string prepare(Cancellable cancellable) throws Error {
        if (file == null && !job.prepare(out file, out copy_to_library, cancellable))
            throw new FileError.FAILED("Unable to get the file of %s".printf(job.get_source_identifier()));
        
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
        
        return file.get_path();
    }
    
    // The path of the file, also while the job has not made it: where the job says it is
    public string get_path() {
        return (file != null) ? file.get_path()
            : File.new_for_path(job.get_path()).get_child(job.get_basename()).get_path();
    }
    
    // never copy a file that is in the library directory already
    public bool is_copied() {
        return copy_to_library && !file.has_prefix(AppDirs.get_import_dir());
    }
    
    public PreparedFile make_prepared_file(FileFacts facts) {
        return new PreparedFile(job, file, associated, job.get_source_identifier(), job.get_dest_identifier(),
            is_copied(), null, new ContentHashes(null, null), facts.hashes,
            PhotoFileFormat.get_by_file_extension(file), (uint64) facts.size, is_video);
    }
}

// What the workers of an import made of a file
public class ImportAnalysis {
    // not SUCCESS: the file is not imported, for this reason
    public ImportResult result = ImportResult.SUCCESS;
    // the reason was found before the file was looked into (what it is called, the test variables): the report
    // names the job, as it always did; any other reason names the file
    public bool refused_by_name = false;
    // the contents are a duplicate as far as the workers know: nothing was made
    public bool skipped = false;
    // a photo, or a video, and the file that was written for it
    public PhotoAnalysis? photo = null;
    public VideoImportParams? video = null;
    public File? final_file = null;
    // the copy of the camera JPEG of a pair
    public File? final_associated_file = null;
    // the reason the file could not be written or made ready, found after it was checked against the library
    public ImportResult write_result = ImportResult.SUCCESS;
}

// The part of an import that is done by the pipeline's workers (ImportStages): the analysis of a file from
// its bytes and its copy into the library.
public class LibraryImportStages : ImportStages<ImportAnalysis> {
    private ImportID import_id;
    private RawDeveloper default_raw_developer;
    private ImportIndex index;
    // these are for debugging and testing only
    private int fail_every = 0;
    private int skip_every = 0;
    
    public LibraryImportStages(ImportID import_id, RawDeveloper default_raw_developer, ImportIndex index) {
        this.import_id = import_id;
        this.default_raw_developer = default_raw_developer;
        this.index = index;
        fail_every = get_test_variable("SHOTWELL_FAIL_EVERY");
        skip_every = get_test_variable("SHOTWELL_SKIP_EVERY");
    }
    
    private static int get_test_variable(string name) {
        string value = Environment.get_variable(name);
        
        return (value == null || value.length == 0) ? 0 : int.parse(value);
    }
    
    public override ImportAnalysis analyze(FileFacts facts) throws Error {
        ImportRequest request = (ImportRequest) facts.source_data;
        ImportAnalysis analysis = new ImportAnalysis();
        File file = request.file;
        
        PhotoFileFormat format = PhotoFileFormat.get_by_file_extension(file);
        if (!request.is_video) {
            if (!Photo.is_file_image(file)) {
                analysis.result = ImportResult.NOT_AN_IMAGE;
                analysis.refused_by_name = true;
                
                return analysis;
            }
            if (!PhotoFileFormat.is_file_supported(file) || format == PhotoFileFormat.UNKNOWN) {
                warning("Skipping %s: unrecognized file extension", file.get_path());
                analysis.result = ImportResult.UNSUPPORTED_FORMAT;
                analysis.refused_by_name = true;
                
                return analysis;
            }
        }
        
        // the test variables count the files, in the order of the files
        int64 count = facts.sequence + 1;
        if (fail_every > 0 && count % fail_every == 0) {
            analysis.result = ImportResult.FILE_ERROR;
            analysis.refused_by_name = true;
            
            return analysis;
        }
        if (skip_every > 0 && count % skip_every == 0) {
            analysis.result = ImportResult.NOT_A_FILE;
            analysis.refused_by_name = true;
            
            return analysis;
        }
        
        if (index.is_duplicate(facts.hashes.xxh3, facts.sequence)) {
            analysis.skipped = true;
            
            return analysis;
        }
        
        // a video is made ready when it is written; a photo is analyzed from its bytes
        if (request.is_video)
            return analysis;
        
        // the JPEG that the camera made with a RAW file is read once, here
        FileFacts? camera_jpeg = null;
        if (request.associated != null && format == PhotoFileFormat.RAW) {
            try {
                camera_jpeg = BufferedFileReader.read(facts.sequence, request.associated.get_path(), false);
            } catch (Error err) {
                // it is copied from the disk, and associated, as it always was
                debug("Not reading the camera JPEG %s: %s", request.associated.get_path(), err.message);
            }
        }
        
        PhotoAnalysis photo = PhotoAnalyzer.analyze(facts, import_id, camera_jpeg,
            default_raw_developer != RawDeveloper.SHOTWELL);
        if (photo.result != ImportResult.SUCCESS) {
            analysis.result = photo.result;
            
            return analysis;
        }
        
        analysis.photo = photo;
        
        return analysis;
    }
    
    public override void write(FileFacts facts, ImportAnalysis analysis) throws Error {
        if (analysis.skipped || analysis.result != ImportResult.SUCCESS)
            return;
        
        ImportRequest request = (ImportRequest) facts.source_data;
        if (request.is_video) {
            write_video(facts, request, analysis);
            
            return;
        }
        
        PhotoAnalysis photo = analysis.photo;
        // the copy is made from the bytes that were read, not by reading the file again
        File final_file = request.file;
        if (request.is_copied())
            final_file = LibraryFiles.write_bytes(request.file, photo.metadata, facts.contents, true);
        
        analysis.final_file = final_file;
        photo.row.master.filepath = final_file.get_path();
        // the row has the modification time of the file in the library, whatever the copy gave it
        photo.row.master.timestamp = query_file_modified(final_file);
        
        // the camera JPEG of a pair, the same way, and its row
        if (request.associated != null) {
            File camera_file = request.associated;
            if (request.is_copied()) {
                camera_file = (photo.camera_contents != null)
                    ? LibraryFiles.write_bytes(request.associated, photo.camera_metadata, photo.camera_contents, true)
                    : LibraryFiles.duplicate(request.associated, null, true);
            }
            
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
            
            // a pair whose photo shows a development of the RAW file has the thumbnails of that image
            PreparedRawDevelopment? development = photo.raw_development;
            if (analysis.final_associated_file != null && photo.camera_backing == null && development != null
                && development.row != null && development.readable)
                PhotoAnalyzer.make_development_thumbnails(photo, development.row, development.developer);
        }
    }
    
    private void write_video(FileFacts facts, ImportRequest request, ImportAnalysis analysis) throws Error {
        File final_file = request.file;
        if (request.is_copied()) {
            final_file = LibraryFiles.duplicate(request.file, null, true);
            if (final_file == null)
                throw new FileError.FAILED("Unable to copy %s".printf(request.file.get_path()));
        }
        
        analysis.final_file = final_file;
        analysis.video = new VideoImportParams(final_file, import_id, facts.hashes.xxh3, new Thumbnails(),
            request.job.get_exposure_time_override());
        analysis.write_result = VideoReader.prepare_for_import(analysis.video);
        if (analysis.write_result != ImportResult.SUCCESS && final_file != request.file) {
            debug("Deleting failed imported copy %s", final_file.get_path());
            try {
                final_file.delete(null);
            } catch (Error err) {
                // don't let this file error cause a failure
                warning("Unable to delete copy of imported file %s: %s", final_file.get_path(), err.message);
            }
        }
    }
}
