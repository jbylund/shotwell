/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What an import made in the library for one of its files: the files it wrote (a copy, the copy of the JPEG of a
// pair, a download, the thumbnails), and anything else it made (the development of a RAW file). When the
// file is not imported, undo() takes it all back, in the reverse of the order it was made. A file that the import
// did not make (one imported where it is) is never in the record, so it is never deleted.
//
// The record is filled on a worker of the pipeline and undone on the main context, one after the other: the queues of
// the pipeline order them.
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
    // told of every file that the record is given, on the thread that gives it (the import's journal)
    private FileFunc? listener = null;

    // The classes that a thread is the first to use (see TypeRegistration)
    public static void register_types() {
        typeof(Step).class_ref();
    }
    
    // Before the record is given anything
    public void set_listener(owned FileFunc listener) {
        this.listener = (owned) listener;
    }

    // A file that the import writes, before it is written
    public void add(File file) {
        steps.add(new Step(file, null));
        if (listener != null)
            listener(file);
    }

    // A file that the import made that the record does not delete itself (a development, which its undo step
    // deletes if no photo uses it): only the listener is told
    public void note(File file) {
        if (listener != null)
            listener(file);
    }

    // Something else that the import made, and how to take it back
    public void add_undo(owned UndoFunc undo) {
        steps.add(new Step(null, (owned) undo));
    }

    public int size {
        get {
            return steps.size;
        }
    }

    // Takes back what the record has, from the last to the first, and empties it
    public void undo() {
        for (int i = steps.size - 1; i >= 0; i--) {
            Step step = steps[i];
            if (step.undo != null) {
                step.undo();

                continue;
            }

            try {
                step.file.delete(null);
            } catch (Error err) {
                // the import page of a camera deletes the download of a file that failed, and may be first
                if (!(err is IOError.NOT_FOUND))
                    warning("Unable to delete %s, which was made for a file that is not imported: %s",
                        step.file.get_path(), err.message);
            }
        }
        steps.clear();
    }
}
