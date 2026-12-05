/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the library has, for ImportDecision.decide(): its collections and tables, and the contents of the files of
// this import seen so far
public class LibraryImportView : Object, ImportLibraryView {
    // the index of the workers: the contents the library had when the import started, and the first file of each
    // contents in this import
    public ImportIndex index { get; private set; }
    
    // Reads the contents the library has, for the index: make it when the import starts
    public LibraryImportView() {
#if NO_DUPE_DETECTION
        index = new ImportIndex(new Gee.HashSet<string>(), null, false);
#else
#if BENCHMARK
        int64 rss_before = BenchCounters.rss_kb();
        int64 start = BenchCounters.now_us();
        Gee.HashSet<string> known = get_known_hashes();
        Gee.HashMap<string, File> revivable = get_revivable();
        BenchCounters.index_read_us = BenchCounters.now_us() - start;
        BenchCounters.index_rss_growth_kb = BenchCounters.rss_kb() - rss_before;
        BenchCounters.index_entries = known.size;
        index = new ImportIndex(known, revivable);
#else
        index = new ImportIndex(get_known_hashes(), get_revivable());
#endif
#endif
    }
    
    // The contents the library has, of photos and videos in any state
    private static Gee.HashSet<string> get_known_hashes() {
        Gee.HashSet<string> known = PhotoTable.get_instance().get_all_xxh3();
        known.add_all(VideoTable.get_instance().get_all_xxh3());
        
        return known;
    }
    
    // The master file of each photo and video that an import can bring back (ImportDecision): the photos in the
    // trash or offline, and the offline videos, by their contents
    private static Gee.HashMap<string, File> get_revivable() {
        Gee.HashMap<string, File> revivable = new Gee.HashMap<string, File>();
        add_revivable(revivable, LibraryPhoto.global.get_trashcan_contents());
        add_revivable(revivable, LibraryPhoto.global.get_offline_bin_contents());
        add_revivable(revivable, Video.global.get_offline_bin_contents());
        
        return revivable;
    }
    
    private static void add_revivable(Gee.HashMap<string, File> revivable, Gee.Collection<MediaSource> sources) {
        foreach (MediaSource source in sources) {
            string? xxh3 = source.get_master_hashes().xxh3;
            if (xxh3 != null)
                revivable.set(xxh3, source.get_master_file());
        }
    }
    
    public bool has_master_file(Object source, File? copy) {
        File master = ((MediaSource) source).get_master_file();
        
        return (copy == null || !master.equal(copy)) && master.query_exists(null);
    }
    
    public Object? photo_of_file(File file, out ImportLibraryState state) {
        LibraryPhotoSourceCollection.State photo_state;
        LibraryPhoto? photo = LibraryPhoto.global.get_state_by_file(file, out photo_state);
        state = (photo_state == LibraryPhotoSourceCollection.State.TRASH) ? ImportLibraryState.TRASH
            : (photo_state == LibraryPhotoSourceCollection.State.OFFLINE) ? ImportLibraryState.OFFLINE
            : ImportLibraryState.REGISTERED;
        
        return photo;
    }
    
    public Object? video_of_file(File file, out ImportLibraryState state) {
        VideoSourceCollection.State video_state;
        Video? video = Video.global.get_state_by_file(file, out video_state);
        state = (video_state == VideoSourceCollection.State.TRASH) ? ImportLibraryState.TRASH
            : (video_state == VideoSourceCollection.State.OFFLINE) ? ImportLibraryState.OFFLINE
            : ImportLibraryState.REGISTERED;
        
        return video;
    }
    
    public int64 duplicate_video_id(File file, ContentHashes hashes) {
#if NO_DUPE_DETECTION
        return -1;
#else
        VideoID[] ids = VideoTable.get_instance().get_duplicate_ids(file, hashes);
        
        return (ids.length > 0) ? ids[0].id : -1;
#endif
    }
    
    public int64 duplicate_photo_id(File file, ContentHashes hashes) {
#if NO_DUPE_DETECTION
        return -1;
#else
        PhotoID[] ids = PhotoTable.get_instance().get_duplicate_ids(file, hashes);
        
        return (ids.length > 0) ? ids[0].id : -1;
#endif
    }
    
    public Object? offline_video_of_file(File file) {
        return Video.global.get_offline_bin().fetch_by_master_file(file);
    }
    
    public Object? offline_video_of_hashes(ContentHashes hashes) {
        return Video.global.get_offline_bin().fetch_by_hashes(hashes);
    }
    
    public Object? trashed_photo_of_file(File file) {
        return LibraryPhoto.global.get_trashed_by_file(file);
    }
    
    public Object? trashed_photo_of_hashes(ContentHashes hashes) {
        return LibraryPhoto.global.get_trashed_by_hashes(hashes);
    }
    
    public Object? offline_photo_of_file(File file) {
        return LibraryPhoto.global.get_offline_by_file(file);
    }
    
    public Object? offline_photo_of_hashes(ContentHashes hashes) {
        return LibraryPhoto.global.get_offline_by_hashes(hashes);
    }
    
    public File? earlier_in_import(ContentHashes hashes, int64 sequence) {
        return index.earlier_in_import(hashes.xxh3, sequence);
    }

    // What ImportJournal.clean_up() keeps: a master of a photo or a video in any state, or a thumbnail in the cache
    // whose photo or video has a row (an import writes the thumbnails under the id before it makes the row)
    public static bool library_has(File file) {
        LibraryPhotoSourceCollection.State photo_state;
        VideoSourceCollection.State video_state;
        if (LibraryPhoto.global.get_state_by_file(file, out photo_state) != null
            || Video.global.get_state_by_file(file, out video_state) != null)
            return true;
        if (!file.has_prefix(AppDirs.get_cache_subdir("thumbs")))
            return false;
        
        string name = file.get_basename();
        int dot = name.last_index_of_char('.');
        if (dot > 0)
            name = name.substring(0, dot);
        PhotoID photo_id = Photo.id_of_thumbnail_name(name);
        if (!photo_id.is_invalid())
            return PhotoTable.get_instance().has_row(photo_id);
        VideoID video_id = Video.id_of_thumbnail_name(name);
        
        return !video_id.is_invalid() && VideoTable.get_instance().has_row(video_id);
    }
}
