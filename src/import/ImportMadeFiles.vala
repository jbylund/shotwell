/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What an import made in the library for one of its files: a copy, a download, the development of a RAW
// file, the thumbnails. Each file goes into the import's journal (`journal`). When the file is not imported,
// undo() deletes them, last made first. A file that the import did not make (one imported where it is) is
// never in the record, so it is never deleted.
//
// Held files are left blacklisted from the LibraryMonitor, so that it does not take them for new files before
// the photo is in the collections. release() and undo() take them off the blacklist.
//
// The record is filled on a worker of the pipeline and undone or released on the main context, one after the other:
// the pools of the pipeline and its reorder buffer order them.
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

    public void add(File file) {
        record(file);
        tell(file);
    }

    // A name about to be claimed, which may be given back: into the journal only
    public void tell(File file) {
        if (journal != null)
            journal(file);
    }

    // Into the record only: a name that was claimed, and was told before
    public void record(File file) {
        files.add(file);
    }

    public void hold(File file) {
        if (held == null)
            held = new Gee.ArrayList<File>(file_equal);
        held.add(file);
    }

    // A name that the record gives up (a streamed file moved to another name)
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
    
    public void release() {
        if (held == null)
            return;
        
        if (release_func != null) {
            foreach (File file in held)
                release_func(file);
        }
        held = null;
    }

    // `kept` is a file the library uses after all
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
