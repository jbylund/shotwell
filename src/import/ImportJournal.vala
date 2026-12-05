/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The names of the files that an import wrote into the library (copies, downloads, developments, thumbnails), one
// per line, in a file of the data directory, so that what a killed process wrote and never registered can be
// deleted at the next start. The workers append a name before the file is made under it. The
// journal is deleted when the import ends. At start-up, before the LibraryMonitor starts, clean_up() reads what
// journals are left: a file that no photo or video has is deleted.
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

    // A file that the import is about to make. Any thread.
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
    
    // Whether the library has `file`: as the master of a photo or a video in any state, or as a thumbnail in the
    // cache whose photo or video has a row (an import writes the thumbnails under the id before it makes the row)
    public static bool library_has(File file) {
        LibraryPhotoSourceCollection.State photo_state;
        VideoSourceCollection.State video_state;
        if (LibraryPhoto.global.get_state_by_file(file, out photo_state) != null
            || Video.global.get_state_by_file(file, out video_state) != null)
            return true;
        if (!file.has_prefix(AppDirs.get_cache_subdir("thumbs")))
            return false;
        
        string name = file.get_basename();
        int dot = name.last_index_of_char('.');
        if (dot > 0)
            name = name.substring(0, dot);
        PhotoID photo_id = Photo.id_of_thumbnail_name(name);
        if (!photo_id.is_invalid())
            return PhotoTable.get_instance().has_row(photo_id);
        VideoID video_id = Video.id_of_thumbnail_name(name);
        
        return !video_id.is_invalid() && VideoTable.get_instance().has_row(video_id);
    }

    // Deletes what the journals of imports that did not end name and `known` does not know, then the journals. On
    // the main thread, at start-up, once the photos and the videos are loaded.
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

                    deleted += delete_with_temporary(written, known);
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

    // `written`, and the temporary file that FileUtils.set_data() writes before it renames it to `written` (its name
    // and six characters), if `known` does not know it. A development of a RAW file is in the journal itself: its
    // name is written before the file is made (RawDeveloper.develop())
    private static int delete_with_temporary(File written, KnownFunc known) {
        int deleted = 0;
        string basename = written.get_basename();
        try {
            FileEnumerator siblings = written.get_parent().enumerate_children("standard::name", FileQueryInfoFlags.NONE,
                null);
            FileInfo? info;
            while ((info = siblings.next_file(null)) != null) {
                string sibling_name = info.get_name();
                if (!sibling_name.has_prefix(basename + ".") || sibling_name.length != basename.length + 7)
                    continue;

                File temporary = written.get_parent().get_child(sibling_name);
                if (!known(temporary) && try_delete(temporary))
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
