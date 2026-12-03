/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The names of the files that an import wrote into the library (copies, the names of downloads, developments),
// one per line, in a file of the data directory, so that what a killed process wrote and never registered can be
// deleted at the next start. The workers append a name as soon as it is claimed, before the bytes are written. The
// journal is deleted when the import ends. At start-up, before the LibraryMonitor starts, clean_up() reads what
// journals are left: a file that no photo or video has is deleted, with the developments named after it.
public class ImportJournal {
    private const string PREFIX = "import-";
    private const string SUFFIX = ".journal";

    private File file;
    private FileStream? stream = null;
    private Mutex mutex = Mutex();

    // On the main thread, when the import starts
    public ImportJournal(ImportID import_id) {
        file = AppDirs.get_data_dir().get_child(PREFIX + import_id.id.to_string() + SUFFIX);
        stream = FileStream.open(file.get_path(), "a");
        if (stream == null)
            warning("Unable to open the journal of the import %s: %s", file.get_path(), strerror(errno));
    }

    // A file that the import is about to write, or has claimed. Any thread.
    public void add(File written) {
        mutex.lock();
        if (stream != null) {
            stream.puts(written.get_path());
            stream.putc('\n');
            // into the kernel at once: a killed process loses nothing of it
            stream.flush();
        }
        mutex.unlock();
    }

    // When the import has ended: what it wrote is registered or was deleted
    public void remove() {
        mutex.lock();
        stream = null;
        mutex.unlock();
        try {
            file.delete(null);
        } catch (Error err) {
            if (!(err is IOError.NOT_FOUND))
                warning("Unable to delete the journal of the import %s: %s", file.get_path(), err.message);
        }
    }

    public delegate bool KnownFunc(File file);

    // Deletes what the journals of imports that did not end name and `known` does not know, and the developments
    // next to such a file that are named after it (and are not known either), then the journals. On the main
    // thread, at start-up, once the photos and the videos are loaded.
    public static void clean_up(KnownFunc known) {
        File dir = AppDirs.get_data_dir();
        Gee.ArrayList<File> journals = new Gee.ArrayList<File>();
        try {
            FileEnumerator children = dir.enumerate_children("standard::name", FileQueryInfoFlags.NONE, null);
            FileInfo? info;
            while ((info = children.next_file(null)) != null) {
                string name = info.get_name();
                if (name.has_prefix(PREFIX) && name.has_suffix(SUFFIX))
                    journals.add(dir.get_child(name));
            }
        } catch (Error err) {
            warning("Unable to look for the journals of imports in %s: %s", dir.get_path(), err.message);

            return;
        }

        File thumbnails = AppDirs.get_cache_subdir("thumbs");
        foreach (File journal in journals) {
            int deleted = 0;
            try {
                uint8[] data;
                journal.load_contents(null, out data, null);
                foreach (string line in ((string) data).split("\n")) {
                    if (line == "")
                        continue;

                    File written = File.new_for_path(line);
                    if (known(written))
                        continue;

                    // a thumbnail is written into its own file, and its folder can hold a very large number of
                    // files: only the file itself, with no look at the folder
                    if (written.has_prefix(thumbnails)) {
                        if (try_delete(written))
                            deleted++;

                        continue;
                    }

                    deleted += delete_with_developments(written, known);
                }
                journal.delete(null);
            } catch (Error err) {
                warning("Unable to clean up after the import of %s: %s", journal.get_path(), err.message);
            }
            if (deleted > 0)
                message("Deleted %d files that an import that did not end wrote and did not register (%s)", deleted,
                    journal.get_path());
        }
    }

    // `written`, the temporary file that FileUtils.set_data() writes before it renames it to `written` (its name and
    // six characters), and the files next to it named as its developments are (RawDeveloper.development_basename(),
    // with or without a suffix that makes them unique) that `known` does not know
    private static int delete_with_developments(File written, KnownFunc known) {
        int deleted = 0;
        string basename = written.get_basename();
        string name, ext;
        disassemble_filename(basename, out name, out ext);
        string prefix = (name + "_" + (ext ?? "") + "_").down();
        try {
            FileEnumerator siblings = written.get_parent().enumerate_children("standard::name", FileQueryInfoFlags.NONE,
                null);
            FileInfo? info;
            while ((info = siblings.next_file(null)) != null) {
                string sibling_name = info.get_name();
                bool temporary = sibling_name.has_prefix(basename + ".") && sibling_name.length == basename.length + 7;
                string sibling = sibling_name.down();
                if (!temporary && (!sibling.has_prefix(prefix) || !sibling.has_suffix(".jpg")))
                    continue;

                File development = written.get_parent().get_child(info.get_name());
                if (!known(development) && try_delete(development))
                    deleted++;
            }
        } catch (Error err) {
            // the folder is gone, or cannot be read: only the file itself
        }

        if (try_delete(written))
            deleted++;

        return deleted;
    }

    private static bool try_delete(File file) {
        try {
            file.delete(null);

            return true;
        } catch (Error err) {
            if (!(err is IOError.NOT_FOUND))
                warning("Unable to delete %s: %s", file.get_path(), err.message);

            return false;
        }
    }
}
