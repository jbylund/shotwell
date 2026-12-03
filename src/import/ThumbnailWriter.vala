/* SPDX-FileCopyrightText: 2016 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */


private class CompletedImportObject {
    public Thumbnails? thumbnails;
    public BatchImportResult batch_result;
    public MediaSource source;
    public BatchImportJob original_job;
    public Gdk.Pixbuf user_preview;
    
    // The thumbnails are not made from the image the photo shows; regenerate them once written
    public bool regenerate_thumbnails = false;
    
    // The request of the photo: what the import made for it, and the files it wrote into the library
    public ImportRequest? request = null;
    
    // The photo is not imported: deletes the thumbnails that may have been written, undoes what was made, and
    // takes the files that were written off the blacklist
    public void undo() {
        ThumbnailCache.remove(source);
        if (request != null) {
            request.made.undo();
            request.release_written();
        }
    }
    
    // The thumbnails as JPEG files, to be written as they are; then `thumbnails` is null
    public EncodedThumbnail[]? encoded = null;
    
    public CompletedImportObject(MediaSource source, Thumbnails? thumbnails,
        BatchImportJob original_job, BatchImportResult import_result, Gdk.Pixbuf? preview = null) {
        this.thumbnails = thumbnails;
        this.batch_result = import_result;
        this.source = source;
        this.original_job = original_job;
        user_preview = (preview != null) ? preview : thumbnails.get(ThumbnailCache.Size.LARGEST);
    }
}

private class ThumbnailWriterJob : BackgroundJob {
    public CompletedImportObject completed_import_source;
    
    public ThumbnailWriterJob(BatchImport owner, CompletedImportObject completed_import_source,
        CompletionCallback callback, Cancellable cancellable, CancellationCallback cancel_callback) {
        base (owner, callback, cancellable, cancel_callback);
        
        assert(completed_import_source.thumbnails != null || completed_import_source.encoded != null);
        this.completed_import_source = completed_import_source;
        
        set_completion_priority(Priority.LOW);
    }
    
    public override void execute() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.WORKER_THUMBNAIL_WRITER); bench_scope.start();
#endif
        try {
            if (completed_import_source.encoded != null)
                ThumbnailCache.import_encoded(completed_import_source.source,
                    completed_import_source.encoded, true);
            else
                ThumbnailCache.import_thumbnails(completed_import_source.source,
                    completed_import_source.thumbnails, true);
            completed_import_source.batch_result.result = ImportResult.SUCCESS;
        } catch (Error err) {
            completed_import_source.batch_result.result = ImportResult.convert_error(err,
                ImportResult.FILE_ERROR);
        }
        
        // destroy the thumbnails (but not the user preview) to free up memory
        completed_import_source.thumbnails = null;
        completed_import_source.encoded = null;
    }
}
