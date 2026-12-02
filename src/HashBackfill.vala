/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Gives the photos, videos and tombstones of a library that was made before XXH3 their XXH3
// (and the photos their thumbnail's), in the background, so that the library stops needing the
// MD5 (see LegacyHashes and docs/xxhash-migration-plan.md, section 6).
//
// It is resumable without keeping any state: the rows that have no XXH3 are the work list, and
// a row is only written once it has been hashed. A file that is missing, or that is not what the
// row says it is, is left alone and tried again at the next start. The rows are read in chunks
// by one worker thread, and written in one transaction per chunk on the main thread.
public class HashBackfill : Object {
    // a chunk ends at this many files or bytes
    private const int CHUNK_FILES = 64;
    private const int64 CHUNK_BYTES = 128 * 1024 * 1024;
    
    private enum Kind {
        PHOTO,
        VIDEO,
        TOMBSTONE
    }
    
    private class Item {
        public Kind kind;
        public MediaSource? source;
        public Tombstone? tombstone;
        public File file;
        public int64 filesize;
        // the MD5 that the row has, if any: the hash of the file as it was when the row was made
        public string? md5;
        public PhotoFileFormat format;
        
        // OUT, from the worker
        public string? xxh3 = null;
        public string? thumbnail_xxh3 = null;
        public string? skipped = null;
        
        public Item(Kind kind, MediaSource? source, Tombstone? tombstone, File file, int64 filesize,
            string? md5, PhotoFileFormat format) {
            this.kind = kind;
            this.source = source;
            this.tombstone = tombstone;
            this.file = file;
            this.filesize = filesize;
            this.md5 = md5;
            this.format = format;
        }
    }
    
    private class ChunkJob : BackgroundJob {
        public Gee.ArrayList<Item> items;
        
        public ChunkJob(HashBackfill owner, Gee.ArrayList<Item> items) {
            base (owner, owner.on_chunk_hashed, owner.cancellable);
            
            this.items = items;
            
            set_completion_priority(Priority.LOW);
        }
        
        public override BackgroundJob.JobPriority get_priority() {
            return BackgroundJob.JobPriority.LOW;
        }
        
        public override void execute() {
            foreach (Item item in items) {
                if (is_cancelled())
                    return;
                
                hash(item);
            }
        }
        
        private static void hash(Item item) {
            try {
                FileInfo info = item.file.query_info(FileAttribute.STANDARD_SIZE,
                    FileQueryInfoFlags.NONE, null);
                if (info.get_size() != item.filesize) {
                    item.skipped = "its size is %s, not %s".printf(info.get_size().to_string(),
                        item.filesize.to_string());
                    
                    return;
                }
                
                // one read; the MD5 is only to check that this is the file that the row was made of
                ContentHashes hashes = content_hashes_file(item.file, item.md5 != null);
                if (item.md5 != null && item.md5 != hashes.md5) {
                    item.skipped = "its MD5 is not the one of the row";
                    
                    return;
                }
                
                item.xxh3 = hashes.xxh3;
            } catch (Error err) {
                item.skipped = err.message;
                
                return;
            }
            
            if (item.kind != Kind.PHOTO)
                return;
            
            try {
                PhotoMetadata? metadata = item.format.create_reader(item.file.get_path()).read_metadata();
                if (metadata != null)
                    item.thumbnail_xxh3 = metadata.thumbnail_hashes(false).xxh3;
            } catch (Error err) {
                // no metadata, no thumbnail hash: the same as at import
                debug("No thumbnail hash for %s: %s", item.file.get_path(), err.message);
            }
        }
    }
    
    private static HashBackfill? instance = null;
    
    private Cancellable cancellable = new Cancellable();
    private Workers workers = new Workers(1, false);
    private Gee.LinkedList<Item> queue = new Gee.LinkedList<Item>();
    private bool running = false;
    private int total = 0;
    private int converted = 0;
    private int skipped = 0;
    private int64 next_report = 1000;
    private Timer timer = new Timer();
    
    public signal void finished(int converted, int skipped);
    
    public static HashBackfill get_instance() {
        if (instance == null)
            instance = new HashBackfill();
        
        return instance;
    }
    
    public static void terminate() {
        if (instance != null)
            instance.cancellable.cancel();
    }
    
    public bool is_running() {
        return running;
    }
    
    // Call on the main thread, once the library is loaded. Does nothing if it is running.
    public void start() {
        if (running)
            return;
        
        queue.clear();
        collect();
        
        total = queue.size;
        converted = 0;
        skipped = 0;
        next_report = 1000;
        if (total == 0) {
            message("Every photo, video and tombstone of the library has an XXH3");
            
            // not at once: whoever started this may be at startup, before the main loop runs
            Idle.add(() => {
                finished(0, 0);
                
                return false;
            });
            
            return;
        }
        
        message("Hashing %d photos, videos and tombstones that have no XXH3 yet", total);
        running = true;
        timer.start();
        next_chunk();
    }
    
    private void collect() {
        // the photos that are in the library or in its trash can; one that is offline has no file
        Gee.ArrayList<DataSource> photos = new Gee.ArrayList<DataSource>();
        foreach (DataObject object in LibraryPhoto.global.get_all())
            photos.add((DataSource) object);
        photos.add_all(LibraryPhoto.global.get_trashcan().get_all());
        
        foreach (DataSource source in photos) {
            LibraryPhoto photo = (LibraryPhoto) source;
            ContentHashes hashes = photo.get_master_hashes();
            if (hashes.xxh3 != null)
                continue;
            
            BackingFileState[] states = photo.get_backing_files_state();
            queue.add(new Item(Kind.PHOTO, photo, null, photo.get_master_file(),
                states[0].filesize, hashes.md5, photo.get_master_file_format()));
        }
        
        foreach (DataObject object in Video.global.get_all()) {
            Video video = (Video) object;
            ContentHashes hashes = video.get_master_hashes();
            if (hashes.xxh3 != null)
                continue;
            
            BackingFileState[] states = video.get_backing_files_state();
            queue.add(new Item(Kind.VIDEO, video, null, video.get_master_file(),
                states[0].filesize, hashes.md5, PhotoFileFormat.UNKNOWN));
        }
        
        foreach (DataObject object in Tombstone.global.get_all()) {
            Tombstone tombstone = (Tombstone) object;
            ContentHashes hashes = tombstone.get_hashes();
            
            // a tombstone's file is usually gone, and then there is nothing to hash
            if (hashes.xxh3 != null || !tombstone.get_file().query_exists())
                continue;
            
            queue.add(new Item(Kind.TOMBSTONE, null, tombstone, tombstone.get_file(),
                tombstone.get_filesize(), hashes.md5, PhotoFileFormat.UNKNOWN));
        }
    }
    
    private void next_chunk() {
        if (cancellable.is_cancelled() || queue.size == 0) {
            finish();
            
            return;
        }
        
        Gee.ArrayList<Item> chunk = new Gee.ArrayList<Item>();
        int64 bytes = 0;
        while (queue.size > 0 && chunk.size < CHUNK_FILES && bytes < CHUNK_BYTES) {
            Item item = queue.poll_head();
            bytes += item.filesize;
            chunk.add(item);
        }
        
        workers.enqueue(new ChunkJob(this, chunk));
    }
    
    // on the main thread
    private void on_chunk_hashed(BackgroundJob j) {
        ChunkJob job = (ChunkJob) j;
        
        DatabaseTable.begin_transaction();
        foreach (Item item in job.items) {
            if (item.xxh3 == null) {
                if (item.skipped != null) {
                    skipped++;
                    warning("Not hashing %s: %s", item.file.get_path(), item.skipped);
                }
                
                continue;
            }
            
            switch (item.kind) {
                case Kind.PHOTO:
                    ((Photo) item.source).set_xxh3(item.xxh3, item.thumbnail_xxh3);
                break;
                
                case Kind.VIDEO:
                    ((Video) item.source).set_xxh3(item.xxh3);
                break;
                
                case Kind.TOMBSTONE:
                    item.tombstone.set_xxh3(item.xxh3);
                break;
            }
            
            converted++;
        }
        
        try {
            DatabaseTable.commit_transaction();
        } catch (DatabaseError err) {
            AppWindow.database_error(err);
            cancellable.cancel();
        }
        
        if (converted + skipped >= next_report) {
            message("Hashed %d of %d (%.0f s)", converted + skipped, total, timer.elapsed());
            next_report += 1000;
        }
        
        // the next chunk waits for the main loop to be idle, so that the user's own work comes first
        Idle.add_full(Priority.LOW, () => {
            next_chunk();
            
            return false;
        });
    }
    
    private void finish() {
        running = false;
        timer.stop();
        message("Hashed %d of %d photos, videos and tombstones in %.0f s, %d left for next time",
            converted, total, timer.elapsed(), skipped + queue.size);
        
        // the files that have an XXH3 now no longer need the MD5
        LegacyHashes.initialize();
        
        finished(converted, skipped);
    }
}
