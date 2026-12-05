/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the workers of an import may know about the library without asking it: the contents the library has
// (by XXH3, of every photo and video, whatever its state: LibraryIndex's, as it was when the import started), and
// which file of this import has a content first.
// It lets a worker leave a file alone that is a duplicate (no analysis, no copy), which for a second import of
// the same folder is all the work there is.
//
// It is a filter and not the decision: the committer, on the main thread and in the order of the files,
// still asks the library what a duplicate means (trash, offline, tombstones; docs/import-pipeline-design.md,
// section 7), and is the one that gives the result of each file. So a file can be a duplicate here and not
// there (the photo was deleted meanwhile), and the other way round (the first of two files with the same
// contents finished later than the second one); the first is a failure the committer reports, the second a
// copy the committer deletes.
//
// A photo or a video that the import brings back from the trash or from offline (ImportRevival) keeps its own
// master file if the file is still there. If it is gone, the file of the import becomes its master, and a file
// that is copied into the library must be written first: so the contents of such a photo are a duplicate here only
// while its master file is there (`revivable`, which the workers look at on the disk).
//
// It is also the one that knows which file of this import had the contents first, and its name: the committer
// asks it (earlier_in_import()) to report a later file as a duplicate of it.
//
// In a build without the detection of duplicates (-Ddupe_detection=false) `detects` is false: nothing is a
// duplicate here, and no file is earlier.
//
// Safe to use from every thread.
public class ImportIndex {
    private class First {
        public int64 sequence;
        public File? file;
        
        public First(int64 sequence, File? file) {
            this.sequence = sequence;
            this.file = file;
        }
    }
    
    private LibraryContentsSnapshot library;
    private Gee.HashMap<string, File> revivable;
    private bool detects;
    private Gee.HashMap<string, First> first_in_import = new Gee.HashMap<string, First>();
    private Mutex mutex = Mutex();
    
    // The classes that a thread is the first to use (see TypeRegistration)
    public static void register_types() {
        typeof(First).class_ref();
    }
    
    // `revivable` has the master file of each contents of `library` that is in the trash or offline
    public ImportIndex(LibraryContentsSnapshot library, Gee.HashMap<string, File>? revivable = null,
        bool detects = true) {
        this.library = library;
        this.revivable = revivable ?? new Gee.HashMap<string, File>();
        this.detects = detects;
    }
    
    // True if the library has the contents, and the file of the import is not to become the master of a photo or
    // a video that the library has in the trash or offline (see above)
    public bool in_library(string? xxh3) {
        if (!detects || xxh3 == null || !library.contains(xxh3))
            return false;
        
        File? master = revivable.get(xxh3);
        
        return master == null || master.query_exists(null);
    }
    
    // True if the contents are in the library, or if a file with a smaller sequence has them in this import.
    // The file with the smallest sequence is the one that is not a duplicate, whichever is looked at first;
    // `file` is its name.
    public bool is_duplicate(string? xxh3, int64 sequence, File? file = null) {
        if (!detects || xxh3 == null)
            return false;
        if (in_library(xxh3))
            return true;
        
        bool duplicate;
        mutex.lock();
        First? first = first_in_import.get(xxh3);
        if (first == null || first.sequence > sequence) {
            first_in_import.set(xxh3, new First(sequence, file));
            duplicate = false;
        } else {
            duplicate = first.sequence < sequence;
        }
        mutex.unlock();
        
        return duplicate;
    }
    
    // The file at `sequence` has another name in the reports from now on (a download, once it is written)
    public void rename(string? xxh3, int64 sequence, File file) {
        if (!detects || xxh3 == null)
            return;
        
        mutex.lock();
        First? first = first_in_import.get(xxh3);
        if (first != null && first.sequence == sequence)
            first.file = file;
        mutex.unlock();
    }
    
    // The file of this import that had the contents before the file at `sequence` (is_duplicate()), or null
    public File? earlier_in_import(string? xxh3, int64 sequence) {
        if (!detects || xxh3 == null)
            return null;
        
        mutex.lock();
        First? first = first_in_import.get(xxh3);
        mutex.unlock();
        
        return (first != null && first.sequence < sequence) ? first.file : null;
    }
}
