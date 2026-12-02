/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What the workers of an import may know about the library without asking it: the contents the library has
// (by XXH3, of every photo and video, whatever its state), and which file of this import has a content first.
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
// Safe to use from every thread.
public class ImportIndex {
    private Gee.HashSet<string> library;
    private Gee.HashMap<string, int64?> first_in_import = new Gee.HashMap<string, int64?>();
    private Mutex mutex = Mutex();
    
    public ImportIndex(Gee.HashSet<string> library_hashes) {
        library = library_hashes;
    }
    
    // True if the library has the contents (in any state)
    public bool in_library(string? xxh3) {
        return xxh3 != null && library.contains(xxh3);
    }
    
    // True if the contents are in the library, or if a file with a smaller sequence has them in this import.
    // The file with the smallest sequence is the one that is not a duplicate, whichever is looked at first.
    public bool is_duplicate(string? xxh3, int64 sequence) {
        if (xxh3 == null)
            return false;
        
        if (library.contains(xxh3))
            return true;
        
        bool duplicate;
        mutex.lock();
        int64? first = first_in_import.get(xxh3);
        if (first == null || first > sequence) {
            first_in_import.set(xxh3, sequence);
            duplicate = false;
        } else {
            duplicate = first < sequence;
        }
        mutex.unlock();
        
        return duplicate;
    }
}
