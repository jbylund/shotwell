/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the workers of an import may know about the library without asking it: the contents the library has (by
// XXH3, of every photo and video, whatever its state), and which file of this import has a content first. It lets a
// worker leave a duplicate alone (no analysis, no copy).
//
// It is a filter, not the decision: the committer, on the main thread and in the order of the files, still asks the
// library what a duplicate means (trash, offline; docs/import-pipeline-design.md, P6). So a file can be a duplicate
// here and not there, and the other way round; the first is a failure the committer reports, the second a copy it
// deletes.
//
// A photo that the import brings back from the trash or offline (ImportRevival) keeps its master file if it is still
// there. If not, the file of the import becomes its master and must be written first. So such contents are a
// duplicate here only while the master file is there (`revivable`, which the workers look at on the disk).
//
// earlier_in_import() lets the committer report a later file as a duplicate of the first, once the first is
// imported (imported()).
//
// With -Ddupe_detection=false, `detects` is false: nothing is a duplicate here, and no file is earlier.
//
// Safe to use from every thread.
public class ImportIndex {
    private class First {
        public int64 sequence;
        public File? file;
        public bool imported = false;
        
        public First(int64 sequence, File? file) {
            this.sequence = sequence;
            this.file = file;
        }
    }
    
    private Gee.HashSet<string> library;
    private Gee.HashMap<string, File> revivable;
    private bool detects;
    private Gee.HashMap<string, First> first_in_import = new Gee.HashMap<string, First>();
    private Mutex mutex = Mutex();
    
    public static void register_types() {
        typeof(First).class_ref();
    }
    
    // the master file of each contents of `library_hashes` that is in the trash or offline
    public ImportIndex(Gee.HashSet<string> library_hashes, Gee.HashMap<string, File>? revivable = null,
        bool detects = true) {
        library = library_hashes;
        this.revivable = revivable ?? new Gee.HashMap<string, File>();
        this.detects = detects;
    }
    
    public bool in_library(string? xxh3) {
        if (!detects || xxh3 == null || !library.contains(xxh3))
            return false;
        
        File? master = revivable.get(xxh3);
        
        return master == null || master.query_exists(null);
    }
    
    // True if the contents are in the library, or if a file with a smaller sequence has them in this import;
    // `file` is the name of the one with the smallest sequence, which is not a duplicate.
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
    
    public void rename(string? xxh3, int64 sequence, File file) {
        if (!detects || xxh3 == null)
            return;
        
        mutex.lock();
        First? first = first_in_import.get(xxh3);
        if (first != null && first.sequence == sequence)
            first.file = file;
        mutex.unlock();
    }
    
    // The file at `sequence` is imported: it is named for a later file with its contents from now on
    public void imported(string? xxh3, int64 sequence) {
        if (!detects || xxh3 == null)
            return;
        
        mutex.lock();
        First? first = first_in_import.get(xxh3);
        if (first != null && first.sequence == sequence)
            first.imported = true;
        mutex.unlock();
    }
    
    // The file of this import that had the contents before the file at `sequence`, and is imported, or null
    public File? earlier_in_import(string? xxh3, int64 sequence) {
        if (!detects || xxh3 == null)
            return null;
        
        mutex.lock();
        First? first = first_in_import.get(xxh3);
        File? file = (first != null && first.sequence < sequence && first.imported) ? first.file : null;
        mutex.unlock();
        
        return file;
    }
}
