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
    // the image the thumbnails of a pair were made from, and its developer (see
    // Photo.prepare_pair_thumbnails_for_import())
    public BackingPhotoRow? thumbnails_backing = null;
    public RawDeveloper thumbnails_developer = RawDeveloper.CAMERA;
    // The thumbnails as pixbufs (made from the file on disk), or as JPEG files and the picture to report for the
    // photo (made from the bytes of the file, see PhotoAnalyzer)
    public Thumbnails? thumbnails = null;
    // the camera JPEG of a pair as its row, when the worker has read it (nothing is read again to add it)
    public BackingPhotoRow? camera_development = null;
    public EncodedThumbnail[]? encoded = null;
    public Gdk.Pixbuf? preview = null;
    
    // a photo analyzed from its bytes
    public ReadyForImport.from_analysis(File final_file, PreparedFile prepared_file, PhotoAnalysis analysis,
        BatchImportResult batch_result) {
        this.final_file = final_file;
        this.prepared_file = prepared_file;
        this.batch_result = batch_result;
        is_video = false;
        row = analysis.row;
        keywords = analysis.keywords;
        hierarchical_keywords = analysis.hierarchical_keywords;
        raw_development = analysis.raw_development;
        if (analysis.camera_backing != null) {
            final_associated_file = File.new_for_path(analysis.camera_backing.filepath);
            camera_development = analysis.camera_backing;
            thumbnails_backing = analysis.camera_backing;
            thumbnails_developer = RawDeveloper.CAMERA;
        }
        encoded = analysis.thumbnails;
        thumbnails = analysis.pixbuf_thumbnails;
        preview = analysis.get_preview();
    }
    
    // a photo or video made from the file on disk
    public ReadyForImport(File final_file, PreparedFile prepared_file,
        PhotoImportParams? photo_import_params, VideoImportParams? video_import_params,
        BatchImportResult batch_result) {
        if (prepared_file.is_video)
            assert((video_import_params != null) && (photo_import_params == null));
        else
            assert((video_import_params == null) && (photo_import_params != null));

        this.final_file = final_file;
        this.prepared_file = prepared_file;
        this.batch_result = batch_result;
        this.video_import_params = video_import_params;
        this.is_video = prepared_file.is_video;
        if (photo_import_params != null) {
            row = photo_import_params.row;
            keywords = photo_import_params.keywords;
            hierarchical_keywords = photo_import_params.hierarchical_keywords;
            final_associated_file = photo_import_params.final_associated_file;
            raw_development = photo_import_params.raw_development;
            thumbnails_backing = photo_import_params.thumbnails_backing;
            thumbnails_developer = photo_import_params.thumbnails_developer;
            thumbnails = photo_import_params.thumbnails;
        }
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

// What is done to a file that has been read, in a worker: its copy into the library and what the old way of
// making a row and thumbnails needs, from the file on disk.
public class PreparedFileImport {
    // Copies a prepared file into the library, if it is to be, and makes it ready for import. Null if that
    // fails, and then `failed` is the failure.
    //
    // NOTE: This method is thread-safe.
    public static ReadyForImport? import_file(PreparedFile prepared_file, ImportID import_id,
        RawDeveloper default_raw_developer, out BatchImportResult? failed, Bytes? contents = null) {
        failed = null;
        File final_file = prepared_file.file;
        File? final_associated_file = prepared_file.associated_file;
        
        if (prepared_file.copy_to_library) {
            try {
                // Copy file: from the bytes that were read, if the file is one that the metadata can be read
                // from them of (the folder in the library is chosen by the time of its metadata)
                if (contents != null && prepared_file.file_format == PhotoFileFormat.RAW) {
                    PhotoMetadata? metadata = new PhotoMetadata();
                    try {
                        metadata.read_from_buffer(contents.get_data());
                    } catch (Error err) {
                        metadata = null;
                    }
                    final_file = LibraryFiles.write_bytes(prepared_file.file, metadata, contents, true);
                } else {
                    final_file = LibraryFiles.duplicate(prepared_file.file, null, true);
                }
                if (final_file == null) {
                    failed = new BatchImportResult(prepared_file.job, prepared_file.file,
                        prepared_file.file.get_path(), prepared_file.file.get_path(), null,
                        ImportResult.FILE_ERROR);
                    
                    return null;
                }
                
                // Copy associated file.
                if (final_associated_file != null) {
                    final_associated_file = LibraryFiles.duplicate(prepared_file.associated_file, null, true);
                }
            } catch (Error err) {
                string filename = final_file != null ? final_file.get_path() : prepared_file.source_id;
                failed = new BatchImportResult.from_error(prepared_file.job, prepared_file.file,
                    filename, filename, err, ImportResult.FILE_ERROR);
                
                return null;
            }
        }

        // See if the prepared job has a file associated already, then use that
        // Usually works for import from Cameras
        if (final_associated_file == null) {
            final_associated_file = prepared_file.job.get_associated_file();
        }
        
        return prepare_ready(prepared_file, final_file, final_associated_file, import_id,
            default_raw_developer, out failed, contents);
    }
    
    // What the import does to a file that is where it is to be imported: the row of the photo or video, its
    // thumbnails as pixbufs, and the development of a RAW file, all read from the file on disk. If that fails
    // the copy that was made for it is deleted and the failure is returned.
    //
    // NOTE: This method is thread-safe.
    public static ReadyForImport? prepare_ready(PreparedFile prepared_file, File final_file,
        File? final_associated_file, ImportID import_id, RawDeveloper default_raw_developer,
        out BatchImportResult? failed, Bytes? contents = null) {
        failed = null;
        debug("Importing %s", final_file.get_path());
        
        ImportResult result = ImportResult.SUCCESS;
        VideoImportParams? video_import_params = null;
        PhotoImportParams? photo_import_params = null;
        if (prepared_file.is_video) {
            video_import_params = new VideoImportParams(final_file, import_id,
                prepared_file.full.xxh3, new Thumbnails(),
                prepared_file.job.get_exposure_time_override());
            
            result = VideoReader.prepare_for_import(video_import_params);
        } else {
            // The thumbnails of a RAW+JPEG pair are made below, from the image of its developer
            photo_import_params = new PhotoImportParams(final_file, final_associated_file, import_id,
                PhotoFileSniffer.Options.GET_ALL, prepared_file.exif_md5,
                prepared_file.thumbnail.xxh3, prepared_file.full.xxh3,
                (final_associated_file == null) ? new Thumbnails() : null);
            photo_import_params.contents = contents;
            
            result = Photo.prepare_for_import(photo_import_params);
            
            // Develop RAW files here, not on the main thread in on_import_files_completed()
            if (result == ImportResult.SUCCESS
                && photo_import_params.row.master.file_format == PhotoFileFormat.RAW) {
                photo_import_params.raw_development = Photo.prepare_raw_development_for_import(
                    final_file, final_associated_file != null, default_raw_developer,
                    photo_import_params.metadata, contents);
                
                // not needed any more
                photo_import_params.metadata = null;
            }
            
            if (result == ImportResult.SUCCESS && photo_import_params.thumbnails == null) {
                result = Photo.prepare_pair_thumbnails_for_import(photo_import_params);
                
                // the photo is not imported, so its development is not either
                if (result != ImportResult.SUCCESS && photo_import_params.raw_development != null)
                    photo_import_params.raw_development.delete_if_unused();
            }
        }
        
        if (result != ImportResult.SUCCESS && final_file != prepared_file.file) {
            debug("Deleting failed imported copy %s", final_file.get_path());
            try {
                final_file.delete(null);
            } catch (Error err) {
                // don't let this file error cause a failure
                warning("Unable to delete copy of imported file %s: %s", final_file.get_path(),
                    err.message);
            }
        }
        
        if (result != ImportResult.SUCCESS && final_associated_file != null && prepared_file.copy_to_library) {
            try {
                final_associated_file.delete(null);
            } catch (Error err) {
                warning("Unable to delete copy of imported file %s: %s", final_associated_file.get_path(),
                    err.message);
            }
        }
        
        BatchImportResult batch_result = new BatchImportResult(prepared_file.job, final_file,
           final_file.get_path(), final_file.get_path(), null, result);
        if (batch_result.result != ImportResult.SUCCESS) {
            failed = batch_result;
            
            return null;
        }
        
        return new ReadyForImport(final_file, prepared_file, photo_import_params,
            video_import_params, batch_result);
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
    // made from the bytes of the file (a JPEG), and written to final_file
    public PhotoAnalysis? photo = null;
    public File? final_file = null;
    // the copy of the camera JPEG of a pair
    public File? final_associated_file = null;
    // made from the file on disk, the way the stages above do it (every other kind of file for now)
    public ReadyForImport? ready = null;
    public BatchImportResult? failed = null;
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
        
        if (!request.is_video && request.associated == null) {
            PhotoAnalysis photo;
            if (format == PhotoFileFormat.RAW)
                photo = RawAnalyzer.analyze(facts, import_id);
            else if (format == PhotoFileFormat.JFIF)
                photo = PhotoAnalyzer.analyze(facts, import_id);
            else
                photo = GlycinAnalyzer.analyze(facts, import_id);
            if (photo.result != ImportResult.SUCCESS) {
                analysis.result = photo.result;
                
                return analysis;
            }
            
            if (photo.reads_bytes)
                analysis.photo = photo;
        } else if (!request.is_video && request.associated != null && format == PhotoFileFormat.RAW
            && default_raw_developer != RawDeveloper.SHOTWELL) {
            // a RAW file and the JPEG of its camera, which is what the photo shows (the developer is the
            // camera's): its thumbnails are made from the JPEG, which is read here once. When the default
            // developer is Shotwell's the photo shows a development that is made of the RAW file instead, and
            // the old way imports the pair.
            PhotoAnalysis photo = RawAnalyzer.analyze(facts, import_id, false);
            if (photo.result != ImportResult.SUCCESS) {
                analysis.result = photo.result;
                
                return analysis;
            }
            
            try {
                FileFacts jpeg = BufferedFileReader.read(facts.sequence, request.associated.get_path(), false);
                if (PhotoAnalyzer.add_camera_jpeg(photo, jpeg))
                    analysis.photo = photo;
            } catch (Error err) {
                // the old way finds out what is wrong with the file, and says so
                debug("Not reading the camera JPEG %s from its bytes: %s", request.associated.get_path(),
                    err.message);
            }
        }
        
        return analysis;
    }
    
    public override void write(FileFacts facts, ImportAnalysis analysis) throws Error {
        if (analysis.skipped || analysis.result != ImportResult.SUCCESS)
            return;
        
        ImportRequest request = (ImportRequest) facts.source_data;
        if (analysis.photo != null) {
            // the copy is made from the bytes that were read, not by reading the file again
            File final_file = request.file;
            if (request.is_copied())
                final_file = LibraryFiles.write_bytes(request.file, analysis.photo.metadata, facts.contents, true);
            
            analysis.final_file = final_file;
            analysis.photo.row.master.filepath = final_file.get_path();
            
            // the camera JPEG of a pair, the same way, and its row
            BackingPhotoRow? camera = analysis.photo.camera_backing;
            if (camera != null) {
                File camera_file = request.associated;
                if (request.is_copied())
                    camera_file = LibraryFiles.write_bytes(request.associated, analysis.photo.camera_metadata,
                        analysis.photo.camera_contents, true);
                
                analysis.final_associated_file = camera_file;
                camera.filepath = camera_file.get_path();
                camera.timestamp = query_file_modified(camera_file);
            }
            // the row has the modification time of the file in the library, whatever the copy gave it
            analysis.photo.row.master.timestamp = query_file_modified(final_file);
            
            // a RAW file is developed here, with the metadata and the bytes that are at hand, and not by the
            // main thread (the default developer decides what is made)
            if (analysis.photo.row.master.file_format == PhotoFileFormat.RAW)
                analysis.photo.raw_development = Photo.prepare_raw_development_for_import(final_file,
                    analysis.photo.camera_backing != null,
                    default_raw_developer, analysis.photo.metadata, facts.contents);
            
            return;
        }
        
        analysis.ready = PreparedFileImport.import_file(request.make_prepared_file(facts), import_id,
            default_raw_developer, out analysis.failed, facts.contents);
        if (analysis.ready != null)
            analysis.final_file = analysis.ready.final_file;
    }
}
