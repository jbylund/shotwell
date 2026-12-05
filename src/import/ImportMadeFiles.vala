/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What an import made in the library for one of its files: the files it wrote (a copy, the copy of the JPEG of a
// pair, a download, the thumbnails), and anything else it made (the development of a RAW file). Each file goes
// into the import's journal when it is recorded (`journal`). When the file is not imported, undo() takes it all
// back, in the reverse of the order it was made. A file that the import did not make (one imported where it is) is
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
    public delegate void UndoFunc();

    private class Step {
        public File? file;
        public UndoFunc? undo;

        public Step(File? file, owned UndoFunc? undo) {
            this.file = file;
            this.undo = (owned) undo;
        }
    }

    private Gee.ArrayList<Step> steps = new Gee.ArrayList<Step>();
    private Gee.ArrayList<File>? held = null;
    private FileFunc? journal;
    private FileFunc? release_func;

    // The classes that a thread is the first to use (see TypeRegistration)
    public static void register_types() {
        typeof(Step).class_ref();
    }
    
    public ImportMadeFiles(owned FileFunc? journal = null, owned FileFunc? release = null) {
        this.journal = (owned) journal;
        this.release_func = (owned) release;
    }

    // A file that the import writes, before it is written
    public void add(File file) {
        steps.add(new Step(file, null));
        if (journal != null)
            journal(file);
    }

    // A file that the import made that the record does not delete itself (a development, which its undo step
    // deletes if no photo uses it): only the journal is told
    public void note(File file) {
        if (journal != null)
            journal(file);
    }

    // Something else that the import made, and how to take it back
    public void add_undo(owned UndoFunc undo) {
        steps.add(new Step(null, (owned) undo));
    }
    
    // A file that was written and that its writer left blacklisted
    public void hold(File file) {
        if (held == null)
            held = new Gee.ArrayList<File>();
        held.add(file);
    }

    public int size {
        get {
            return steps.size;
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

    // Takes back what the record has, from the last to the first, but `kept` (a file the library uses after all),
    // empties it, and releases the held files
    public void undo(File? kept = null) {
        for (int i = steps.size - 1; i >= 0; i--) {
            Step step = steps[i];
            if (kept != null && step.file != null && step.file.equal(kept))
                continue;
            if (step.undo != null) {
                step.undo();

                continue;
            }

            try {
                step.file.delete(null);
            } catch (Error err) {
                // a file is in the record before it is written, so a write that failed left none
                if (!(err is IOError.NOT_FOUND))
                    warning("Unable to delete %s, which was made for a file that is not imported: %s",
                        step.file.get_path(), err.message);
            }
        }
        steps.clear();
        release();
    }
}
