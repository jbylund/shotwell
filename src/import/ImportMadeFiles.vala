/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What an import made in the library for one of its files: the files it wrote (a copy, the copy of the JPEG of a
// pair, a download, the development of a RAW file, the thumbnails). Each file goes into the import's journal when
// it is recorded (`journal`). When the file is not imported, undo() deletes them, in the reverse of the order they
// were made. A file that the import did not make (one imported where it is) is
// never in the record, so it is never deleted.
//
// The files that the writers left blacklisted from the LibraryMonitor (held(): the files in the library, which the
// monitor is not to take for new ones before the photo is in the collections of the library) are taken off it by
// `release`, by release() or by undo().
//
// The record is filled on a worker of the pipeline and undone or released on the main context, one after the other:
// the queues of the pipeline order them.
public class ImportMadeFiles {
    public delegate void FileFunc(File file);

    private Gee.ArrayList<File> files = new Gee.ArrayList<File>(file_equal);
    private Gee.ArrayList<File>? held = null;
    private FileFunc? journal;
    private FileFunc? release_func;

    private static bool file_equal(File a, File b) {
        return a.equal(b);
    }

    public ImportMadeFiles(owned FileFunc? journal = null, owned FileFunc? release = null) {
        this.journal = (owned) journal;
        this.release_func = (owned) release;
    }

    // A file that the import writes, before it is written
    public void add(File file) {
        record(file);
        tell(file);
    }

    // Into the journal only: a name about to be claimed, which may be given back
    public void tell(File file) {
        if (journal != null)
            journal(file);
    }

    // Into the record only: a name that was claimed, and was told before
    public void record(File file) {
        files.add(file);
    }

    // A file that was written and that its writer left blacklisted
    public void hold(File file) {
        if (held == null)
            held = new Gee.ArrayList<File>(file_equal);
        held.add(file);
    }

    // A name that the record gives up (a streamed file moved to another name): out of the record and off the
    // blacklist
    public void forget(File file) {
        files.remove(file);
        if (held != null && held.remove(file) && release_func != null)
            release_func(file);
    }

    public int size {
        get {
            return files.size;
        }
    }
    
    // Takes the held files off the blacklist
    public void release() {
        if (held == null)
            return;
        
        if (release_func != null) {
            foreach (File file in held)
                release_func(file);
        }
        held = null;
    }

    // Deletes the files of the record, from the last to the first, but `kept` (a file the library uses after all),
    // empties it, and releases the held files
    public void undo(File? kept = null) {
        for (int i = files.size - 1; i >= 0; i--) {
            File file = files[i];
            if (kept != null && file.equal(kept))
                continue;

            try {
                file.delete(null);
            } catch (Error err) {
                // a file is in the record before it is written, so a write that failed left none
                if (!(err is IOError.NOT_FOUND))
                    warning("Unable to delete %s, which was made for a file that is not imported: %s",
                        file.get_path(), err.message);
            }
        }
        files.clear();
        release();
    }
}
