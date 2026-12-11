/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// From an outcome of the pipeline to a row of the library, on the main thread and in the order of the files: what only
// the library can decide (ImportDecision.decide(): duplicates, the trash, offline photos), and doing it: the row, the
// tombstone, the developments the worker made, and the hand-over. A file that is not imported has what was made for it
// undone, and is reported: failed(), exists() and stopped().
//
// The rows of one tick of the delivery go into the library in one transaction: the tick's first outcome opens it, and
// end_tick() commits it, before the main loop runs anything else. A row that breaks a constraint of its table (a file
// name that has a row) fails its file; SQLite undoes that statement only, and the tick's other rows stay. Any other
// error of a row stops the program (DatabaseTable.fatal()), as a failed commit does. A crash loses the rows of the open
// tick; their copies and thumbnails are deleted at the next start (ImportJournal.clean_up()).
public class ImportCommit {
    // Reports a file that is not imported, or that brought a photo back (SUCCESS), and its bytes are done. False if the
    // import stops (BatchImport).
    public delegate bool ReportFunc(BatchImportResult result, uint64 size);
    public delegate void ProgressFunc(uint64 increment);
    
    private LibraryImportView library;
    private ImportManifest manifest;
    private ImportHandOver handover;
    private Cancellable cancellable;
    private Cancellable stop;
    private bool untrash_duplicates;
    private bool mark_duplicates_online;
    private unowned ReportFunc report;
    private unowned ProgressFunc progress;
    // the failure that stopped the import (a full disk): every file after it fails with it
    private ImportResult abort_result = ImportResult.SUCCESS;
    // the tick's transaction is open
    private bool in_tick = false;
    
    // `cancellable` is the user's, and `stop` stops the pipeline
    public ImportCommit(LibraryImportView library, ImportManifest manifest, ImportHandOver handover,
        Cancellable cancellable, Cancellable stop, bool untrash_duplicates, bool mark_duplicates_online,
        ReportFunc report, ProgressFunc progress) {
        this.library = library;
        this.manifest = manifest;
        this.handover = handover;
        this.cancellable = cancellable;
        this.stop = stop;
        this.untrash_duplicates = untrash_duplicates;
        this.mark_duplicates_online = mark_duplicates_online;
        this.report = report;
        this.progress = progress;
    }
    
    public void commit(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_PROCESS_PREPARED_FILE); bench_scope.start();
#endif
        if (!in_tick) {
            DatabaseTable.begin_transaction();
            in_tick = true;
        }
        
        ImportCase case_ = case_of(outcome);
        ImportDecision decision = ImportDecision.decide(case_, library, abort_result, untrash_duplicates,
            mark_duplicates_online);
        if (decision.warning != null)
            warning("%s", decision.warning);
        
        switch (decision.kind) {
            case ImportDecisionKind.FAILED:
                failed(outcome, failure_of(decision, case_, outcome));
                break;
            
            case ImportDecisionKind.EXISTS:
                exists(outcome, decision, case_.file);
                break;
            
            case ImportDecisionKind.REVIVED:
                revived(outcome, decision, case_);
                break;
            
            case ImportDecisionKind.IMPORT:
                import_file(outcome, case_);
                break;
        }
    }
    
    // The end of a tick of the delivery: its rows are committed. On the main thread, at the end of each tick that gave an
    // outcome (ImportPipeline.deliver()).
    public void end_tick() {
        if (!in_tick)
            return;
        
        in_tick = false;
        try {
            DatabaseTable.commit_transaction();
        } catch (DatabaseError err) {
            error("Unable to commit the rows of the import: %s", err.message);
        }
#if BENCHMARK
        // no transaction is open when the tick returns to the main loop
        assert(DatabaseTable.bench_transaction_depth() == 0);
#endif
    }
    
    // A failure that stops the import (a full disk) stops the pipeline too
    private void failed(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome, BatchImportResult result) {
        undo(outcome);
        report(result, outcome.source.listed_size);
        
        if (result.result.is_nonuser_abort() && abort_result == ImportResult.SUCCESS) {
            abort_result = result.result;
            stop.cancel();
        }
    }
    
    // The library has the contents: the photo of the library that is offline is online again if the decision says so
    private void exists(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome, ImportDecision decision,
        File file) {
        undo(outcome);
        if (decision.mark_online != null)
            ((MediaSource) decision.mark_online).mark_online();
        report(result_of(outcome.source.job, file, ImportResult.PHOTO_EXISTS, duplicate_of(decision)),
            outcome.source.listed_size);
    }
    
    // The user stopped the import before the file's outcome was taken
    private void stopped(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        undo(outcome);
        report(result_of(outcome.source.job, outcome.written.file, ImportResult.USER_ABORT),
            outcome.source.listed_size);
    }
    
    // `kept` is a file that the library uses after all
    private static void undo(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome, File? kept = null) {
        if (outcome.written != null)
            outcome.written.made.undo(kept);
    }
    
    // A photo or a video that is brought back keeps the copy of the file as its master, unless it keeps its own
    private void revived(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome, ImportDecision decision,
        ImportCase case_) {
        File? master = decision.in_place ? null : (case_.copy ?? case_.file);
        undo(outcome, master);
        manifest.imported.add(revive(decision, master));
        report(result_of(outcome.source.job, case_.file, ImportResult.SUCCESS), outcome.source.listed_size);
    }
    
    // Puts a file that was written into the library: its row, tombstone and developments, and gives it to the hand-over
    private void import_file(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome, ImportCase case_) {
        ImportRequest request = outcome.source;
        ImportWritten written = outcome.written;
        progress(0);
        if (cancellable.is_cancelled()) {
            stopped(outcome);
            
            return;
        }
        
        Tombstone? tombstone = Tombstone.global.locate(written.file);
        if (tombstone != null)
            Tombstone.global.resurrect(tombstone);
        
        MediaSource? source = null;
        ImportResult result;
        if (request.is_video) {
            result = Video.import_create(written.video_row, out source, written.video_id);
        } else {
            PhotoAnalysis photo_analysis = outcome.analysis.photo;
            PhotoRow row = photo_analysis.row;
            row.master.filepath = written.file.get_path();
            row.master.timestamp = written.final_timestamp;
            result = LibraryPhoto.import_create(row, photo_analysis.keywords,
                photo_analysis.hierarchical_keywords, out source, written.photo_id);
        }
        
        if (result != ImportResult.SUCCESS) {
            failed(outcome, result_of(request.job, written.file, result));
            
            return;
        }
        
        bool regenerate_thumbnails = !request.is_video && add_developments((LibraryPhoto) source, written);
        
        // the thumbnails are written already, under the id of the row (LibraryImportStages.write_thumbnails())
        manifest.imported.add(source);
        manifest.add_result(result_of(request.job, written.file, result));
        if (regenerate_thumbnails) {
            debug("Regenerating the thumbnails of %s", source.to_string());
            ((LibraryPhoto) source).notify_altered(new Alteration("image", "developer"));
        }
        
        Gdk.Pixbuf? preview = request.is_video ? written.video_thumbnails.get(ThumbnailCache.Size.LARGEST)
            : written.thumbnails.get_preview();
        handover.add(source, request.job, preview, written.made, request.listed_size);
        library.index.imported(case_.hashes.xxh3, case_.sequence);
    }
    
    // The developments that the worker made: the camera's JPEG of a pair, and the development of the developer it chose
    // (RawDevelopment.make()). True if the photo shows another image than the one its thumbnails were made from; they
    // are then made again.
    private static bool add_developments(LibraryPhoto photo, ImportWritten written) {
        // the worker made the thumbnails from the image the photo shows: setting its developer and orientation must not
        // make them again
        photo.block_thumbnail_generation = true;
        
        if (written.camera_development != null) {
            debug("Associating %s with sibling %s", photo.get_file().get_path(), written.camera_jpeg.get_path());
            try {
                // no notification, which would regenerate the thumbnails; see below
                photo.add_development(written.camera_development, false);
            } catch (Error e) {
                warning("Unable to associate JPEG with RAW. File: %s Error: %s", written.camera_jpeg.get_path(),
                    e.message);
            }
        }
        
        if (written.raw_development != null)
            photo.set_import_development(written.raw_development);
        
        // the worker made the thumbnails of a pair from the image of the developer it used; a photo that shows
        // another image has them made again once they have been written
        bool regenerate = false;
        if (written.camera_jpeg != null) {
            BackingPhotoRow? thumbnails_backing = written.thumbnails.backing;
            regenerate = thumbnails_backing == null
                || !photo.is_untransformed_development(written.thumbnails.developer, thumbnails_backing);
        }
        photo.block_thumbnail_generation = false;
        
        return regenerate;
    }
    
    // its source, but for a download that was written its copy in the library (the source is on the camera)
    private static File reported_file(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        ImportRequest request = outcome.source;
        
        return (request.downloads && outcome.written != null) ? outcome.written.file : request.file;
    }
    
    private ImportCase case_of(ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        ImportRequest request = outcome.source;
        ImportCase file = new ImportCase();
        file.file = reported_file(outcome);
        file.sequence = outcome.sequence;
        file.path = file.file.get_path();
        file.is_video = request.is_video;
        file.copied = request.copies_file(library.naming) || request.downloads;
        file.copy = (file.copied && outcome.written != null) ? outcome.written.file : null;
        FileFacts? read = outcome.facts_of(0);
        file.hashes = (read != null) ? read.hashes : null;
        file.error = outcome.error;
        ImportAnalysis? analysis = outcome.analysis;
        if (analysis != null) {
            file.analyzed = true;
            file.kind = analysis.kind;
            file.analysis_result = analysis.result;
            file.refused_file = analysis.refused_file;
        }
        
        return file;
    }
    
    private static BatchImportResult failure_of(ImportDecision decision, ImportCase case_,
        ImportItem<ImportRequest, ImportAnalysis, ImportWritten> outcome) {
        BatchImportJob job = outcome.source.job;
        File file = case_.file;
        string path = case_.path;
        
        switch (decision.naming) {
            case ImportReportNaming.FROM_ERROR:
                return new BatchImportResult.from_error(job, file, path, path, outcome.error, ImportResult.FILE_ERROR);
            
            case ImportReportNaming.BY_REFUSED_FILE:
                return result_of(job, case_.refused_file, decision.result);
            
            default:
                return new BatchImportResult(job, file, job.get_source_identifier(), path, null, decision.result);
        }
    }
    
    private static BatchImportResult result_of(BatchImportJob job, File file, ImportResult result,
        DuplicatedFile? duplicate_of = null) {
        return new BatchImportResult(job, file, file.get_path(), file.get_path(), duplicate_of, result);
    }
    
    private static DuplicatedFile duplicate_of(ImportDecision decision) {
        if (decision.duplicate_source != null)
            return DuplicatedFile.create_from_file(((MediaSource) decision.duplicate_source).get_master_file());
        if (decision.duplicate_file != null)
            return DuplicatedFile.create_from_file(decision.duplicate_file);
        if (decision.duplicate_video_id >= 0)
            return DuplicatedFile.create_from_video_id(VideoID(decision.duplicate_video_id));
        
        return DuplicatedFile.create_from_photo_id(PhotoID(decision.duplicate_photo_id));
    }
    
    private static MediaSource revive(ImportDecision decision, File? master) {
        MediaSource source = (MediaSource) decision.revived;
        if (master != null)
            ((Monitorable) source).set_master_file(master);
        string path = source.get_master_file().get_path();
        
        if (decision.revived_is_video) {
            debug("duplicate video found offline, marking as online: %s", path);
            ((Video) source).mark_online();
            
            return source;
        }
        
        LibraryPhoto photo = (LibraryPhoto) source;
        switch (decision.revival) {
            case ImportRevival.UNTRASH:
                debug("duplicate linked photo found in trash, untrashing and removing transforms for %s", path);
                photo.untrash();
                photo.remove_all_transformations();
                break;
            
            case ImportRevival.MARK_ONLINE:
                debug("duplicate photo found marked offline, marking online: %s", path);
                photo.mark_online();
                break;
            
            default:
                break;
        }
        
        return photo;
    }
}
