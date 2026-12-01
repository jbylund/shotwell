/* SPDX-FileCopyrightText: 2026 Software Freedom Conservancy Inc.
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Which files of the library could only be matched by their MD5.
//
// A photo, video or tombstone that has no XXH3 yet (a "legacy" row) can only be recognized by
// its MD5, so the MD5 of a file is only worth making when such a row has the same size. In a
// library that has been converted there is none, so no MD5 is ever made. See
// docs/xxhash-migration-plan.md, section 6.
//
// This keeps the sizes of the legacy rows. It is a superset of the truth: a row that has been
// converted since stays in it until the next initialize(), which costs an unneeded MD5 and
// nothing else. A new legacy row (a tombstone made from a row that has no XXH3) is added at
// once. Safe to use from any thread.
public class LegacyHashes {
    private static Mutex mutex;
    private static Gee.HashSet<int64?>? sizes = null;
    private static bool any_photos = true;
    private static bool any_photos_without_full_hash = true;
    
    // Loads the sizes from the database. Call once the library is open, from the main thread
    // (the database is not used from other threads), and again to shrink the set.
    public static void initialize() {
        Gee.HashSet<int64?> loaded = new Gee.HashSet<int64?>(int64_hash, int64_equal);
        
        // the tables make their XXH3 columns when they are first used
        PhotoTable.get_instance();
        VideoTable.get_instance();
        TombstoneTable.get_instance();
        
        Gee.ArrayList<int64?> photo_sizes = DatabaseTable.query_int64s(
            "SELECT DISTINCT filesize FROM PhotoTable WHERE xxh3 IS NULL");
        loaded.add_all(photo_sizes);
        loaded.add_all(DatabaseTable.query_int64s(
            "SELECT DISTINCT filesize FROM VideoTable WHERE xxh3 IS NULL"));
        loaded.add_all(DatabaseTable.query_int64s(
            "SELECT DISTINCT filesize FROM TombstoneTable WHERE xxh3 IS NULL"));
        
        bool without_full_hash = DatabaseTable.query_int64s(
            "SELECT 1 FROM PhotoTable WHERE xxh3 IS NULL AND (md5 IS NULL OR md5 = '') LIMIT 1").size > 0;
        
        mutex.lock();
        sizes = loaded;
        any_photos = photo_sizes.size > 0;
        any_photos_without_full_hash = without_full_hash;
        mutex.unlock();
        
        message("%d file sizes have photos, videos or tombstones that have no XXH3; photos with no full hash at all: %s",
            loaded.size, without_full_hash ? "yes" : "no");
    }
    
    // True if a row that has no XXH3 could be a file of this size. Before initialize() every
    // size could.
    public static bool may_match(int64 filesize) {
        bool result = true;
        
        mutex.lock();
        if (sizes != null)
            result = sizes.contains(filesize);
        mutex.unlock();
        
        return result;
    }
    
    // True if a row that has no XXH3 could be any file at all, which is when the MD5 has to be made with the
    // XXH3 of the files of an import
    public static bool may_match_any() {
        bool result = true;
        
        mutex.lock();
        if (sizes != null)
            result = sizes.size > 0;
        mutex.unlock();
        
        return result;
    }
    
    // True if any photo has no XXH3, which is when a thumbnail hash has an MD5 to be compared with
    public static bool has_legacy_photos() {
        bool result;
        
        mutex.lock();
        result = any_photos;
        mutex.unlock();
        
        return result;
    }
    
    // True if a photo has neither an XXH3 nor an MD5. A new photo is looked up by its thumbnail hash
    // as well only to find such a row (see PhotoTable.get_duplicate_stmt), so while there is none
    // the thumbnail hash of a file does not have to be made before the file is imported: the import
    // worker makes it from the metadata it reads anyway. Before initialize() there may be one.
    public static bool has_photos_without_full_hash() {
        bool result;
        
        mutex.lock();
        result = any_photos_without_full_hash;
        mutex.unlock();
        
        return result;
    }
    
    public static void add_size(int64 filesize) {
        mutex.lock();
        if (sizes != null)
            sizes.add(filesize);
        mutex.unlock();
    }
    
    // Hashes a file that is looked up in the library: its XXH3, and its MD5 if a row that has no
    // XXH3 could be it. The file is read once.
    public static ContentHashes hash_file(File file) throws Error {
        FileInfo info = file.query_info(FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE, null);
        
        return content_hashes_file(file, may_match(info.get_size()));
    }
}
