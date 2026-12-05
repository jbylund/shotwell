/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The library's LibraryIndex, read from the collections the first time it is asked for, and then kept current by
// their signals: the photos and videos that are added to the library or removed from it, that go to the trash or
// offline and come back, and the photos and videos whose hashes change (LibraryPhotoSourceCollection.hashes_changed,
// VideoSourceCollection.xxh3_set). A photo or a video is in one of three places, the collection, its trash or its
// offline bin, so its contents are in the index once for as long as it is in one of them; its thumbnail only
// while it is in the collection.
//
// Main thread only.
public class LibraryContents : Object {
    // What changed that the camera page asks about (changed): the thumbnail hashes (XXH3 and MD5) and the base
    // names of the photos and videos that came into the collection or left it, or whose hashes changed
    public class Change {
        public Gee.HashSet<string> thumbnails = new Gee.HashSet<string>();
        public Gee.HashSet<string> names = new Gee.HashSet<string>();

        public bool is_empty() {
            return thumbnails.size == 0 && names.size == 0;
        }
    }

    private static LibraryContents? instance = null;

    public LibraryIndex index { get; private set; }

    public signal void changed(Change change);

    public static LibraryContents get_instance() {
        if (instance == null)
            instance = new LibraryContents();

        return instance;
    }

    private LibraryContents() {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_LIBRARY_CONTENTS); bench_scope.start();
#endif
        MediaSourceHoldingTank photo_trash = LibraryPhoto.global.get_trashcan();
        MediaSourceHoldingTank photo_offline = LibraryPhoto.global.get_offline_bin();
        MediaSourceHoldingTank video_trash = Video.global.get_trashcan();
        MediaSourceHoldingTank video_offline = Video.global.get_offline_bin();

        index = new LibraryIndex(LibraryPhoto.global.get_count() + photo_trash.get_count()
            + photo_offline.get_count() + Video.global.get_count() + video_trash.get_count()
            + video_offline.get_count());

        foreach (DataObject object in LibraryPhoto.global.get_all())
            add_photo((LibraryPhoto) object, true, null);
        foreach (DataSource source in photo_trash.get_all())
            add_photo((LibraryPhoto) source, false, null);
        foreach (DataSource source in photo_offline.get_all())
            add_photo((LibraryPhoto) source, false, null);
        foreach (DataObject object in Video.global.get_all())
            add_video((Video) object, true, null);
        foreach (DataSource source in video_trash.get_all())
            add_video((Video) source, false, null);
        foreach (DataSource source in video_offline.get_all())
            add_video((Video) source, false, null);

        LibraryPhoto.global.contents_altered.connect(on_photos_altered);
        photo_trash.contents_altered.connect(on_photos_held);
        photo_offline.contents_altered.connect(on_photos_held);
        LibraryPhoto.global.hashes_changed.connect(on_photo_hashes_changed);
        Video.global.contents_altered.connect(on_videos_altered);
        video_trash.contents_altered.connect(on_videos_held);
        video_offline.contents_altered.connect(on_videos_held);
        Video.global.xxh3_set.connect(on_video_xxh3_set);
    }

    // `in_collection`: the photo is in the collection, not in the trash or offline
    private void add_photo(LibraryPhoto photo, bool in_collection, Change? change) {
        string? xxh3, thumbnail_xxh3, thumbnail_md5;
        PhotoFileFormat format;
        photo.get_index_hashes(out xxh3, out thumbnail_xxh3, out thumbnail_md5, out format);
        int64 key = LibraryIndex.photo_key(photo.get_photo_id().id);
        index.add_contents(xxh3, key);
        if (!in_collection)
            return;

        index.add_thumbnail(thumbnail_xxh3, thumbnail_md5, format.serialize(), photo.get_photo_id().id);
        if (change != null)
            note_photo(change, photo, thumbnail_xxh3, thumbnail_md5);
    }

    private void remove_photo(LibraryPhoto photo, bool in_collection, Change? change) {
        string? xxh3, thumbnail_xxh3, thumbnail_md5;
        PhotoFileFormat format;
        photo.get_index_hashes(out xxh3, out thumbnail_xxh3, out thumbnail_md5, out format);
        index.remove_contents(xxh3, LibraryIndex.photo_key(photo.get_photo_id().id));
        if (!in_collection)
            return;

        index.remove_thumbnail(thumbnail_xxh3, thumbnail_md5, format.serialize(), photo.get_photo_id().id);
        if (change != null)
            note_photo(change, photo, thumbnail_xxh3, thumbnail_md5);
    }

    private static void note_photo(Change change, LibraryPhoto photo, string? thumbnail_xxh3,
        string? thumbnail_md5) {
        if (thumbnail_xxh3 != null)
            change.thumbnails.add(thumbnail_xxh3);
        if (thumbnail_md5 != null)
            change.thumbnails.add(thumbnail_md5);
        change.names.add(photo.get_master_file().get_basename());
    }

    private void add_video(Video video, bool in_collection, Change? change) {
        index.add_contents(video.get_master_hashes().xxh3, LibraryIndex.video_key(video.get_video_id().id));
        if (in_collection && change != null)
            change.names.add(video.get_master_file().get_basename());
    }

    private void remove_video(Video video, bool in_collection, Change? change) {
        index.remove_contents(video.get_master_hashes().xxh3, LibraryIndex.video_key(video.get_video_id().id));
        if (in_collection && change != null)
            change.names.add(video.get_master_file().get_basename());
    }

    private void notify_changed(Change change) {
        if (!change.is_empty())
            changed(change);
    }

    private void on_photos_altered(Gee.Iterable<DataObject>? added, Gee.Iterable<DataObject>? removed) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_LIBRARY_CONTENTS); bench_scope.start();
#endif
        Change change = new Change();
        if (added != null) {
            foreach (DataObject object in added)
                add_photo((LibraryPhoto) object, true, change);
        }
        if (removed != null) {
            foreach (DataObject object in removed)
                remove_photo((LibraryPhoto) object, true, change);
        }
        notify_changed(change);
    }

    private void on_photos_held(Gee.Collection<DataSource>? added, Gee.Collection<DataSource>? removed) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_LIBRARY_CONTENTS); bench_scope.start();
#endif
        if (added != null) {
            foreach (DataSource source in added)
                add_photo((LibraryPhoto) source, false, null);
        }
        if (removed != null) {
            foreach (DataSource source in removed)
                remove_photo((LibraryPhoto) source, false, null);
        }
    }

    private void on_videos_altered(Gee.Iterable<DataObject>? added, Gee.Iterable<DataObject>? removed) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_LIBRARY_CONTENTS); bench_scope.start();
#endif
        Change change = new Change();
        if (added != null) {
            foreach (DataObject object in added)
                add_video((Video) object, true, change);
        }
        if (removed != null) {
            foreach (DataObject object in removed)
                remove_video((Video) object, true, change);
        }
        notify_changed(change);
    }

    private void on_videos_held(Gee.Collection<DataSource>? added, Gee.Collection<DataSource>? removed) {
#if BENCHMARK
        var bench_scope = new BenchCounters.Scope(BenchCounters.Probe.MAIN_LIBRARY_CONTENTS); bench_scope.start();
#endif
        if (added != null) {
            foreach (DataSource source in added)
                add_video((Video) source, false, null);
        }
        if (removed != null) {
            foreach (DataSource source in removed)
                remove_video((Video) source, false, null);
        }
    }

    private static bool is_held(MediaSourceCollection collection, MediaSource source) {
        return collection.get_trashcan().contains(source) || collection.get_offline_bin().contains(source);
    }

    private void on_photo_hashes_changed(LibraryPhoto photo, string? old_xxh3, string? old_thumbnail_xxh3,
        string? old_thumbnail_md5, PhotoFileFormat old_format) {
        bool in_collection = LibraryPhoto.global.contains(photo);
        if (!in_collection && !is_held(LibraryPhoto.global, photo))
            return;

        int64 id = photo.get_photo_id().id;
        index.remove_contents(old_xxh3, LibraryIndex.photo_key(id));
        Change change = new Change();
        if (in_collection) {
            index.remove_thumbnail(old_thumbnail_xxh3, old_thumbnail_md5, old_format.serialize(), id);
            note_photo(change, photo, old_thumbnail_xxh3, old_thumbnail_md5);
        }
        add_photo(photo, in_collection, in_collection ? change : null);
        notify_changed(change);
    }

    private void on_video_xxh3_set(Video video) {
        if (Video.global.contains(video) || is_held(Video.global, video))
            index.add_contents(video.get_master_hashes().xxh3, LibraryIndex.video_key(video.get_video_id().id));
    }
}
