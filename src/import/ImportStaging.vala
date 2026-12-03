/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Where the workers of an import write what they make for a file, before the main thread gives it its final name:
// a hidden folder in the library directory, so on the file system of the final names, which the DirectoryMonitor
// does not scan or watch (it skips hidden folders), and one in the thumbnail cache for the thumbnails, which are
// named after the id of the photo or the video once it has a row. Each file of the import has a folder of its own
// in each, so that what is written for it keeps its own name (the name of a development comes from the name of its
// RAW file). The folders of an import are deleted when the import ends, and ones left by a crash at the start.
public class ImportStaging {
    public const string DIR_NAME = ".shotwell-import";

    private File root;
    private File thumbnails_root;

    // On the main thread
    public ImportStaging(ImportID import_id) {
        root = get_staging_dir().get_child(import_id.id.to_string());
        thumbnails_root = get_thumbnails_staging_dir().get_child(import_id.id.to_string());
    }

    private static File get_staging_dir() {
        return AppDirs.get_import_dir().get_child(DIR_NAME);
    }

    private static File get_thumbnails_staging_dir() {
        return AppDirs.get_cache_subdir("thumbs").get_child(DIR_NAME);
    }

    // The folder for what is written for the file at `sequence` in the order of the import, and the one for its
    // thumbnails; made here. Any thread.
    public File folder_for(int64 sequence) throws Error {
        return make_folder(root.get_child(sequence.to_string()));
    }

    public File thumbnails_folder_for(int64 sequence) throws Error {
        return make_folder(thumbnails_root.get_child(sequence.to_string()));
    }

    private static File make_folder(File folder) throws Error {
        try {
            folder.make_directory_with_parents(null);
        } catch (IOError.EXISTS err) {
            // a second file of the same item (the JPEG of a pair)
        }

        return folder;
    }

    // Deletes the folders of the import and what is left in them
    public void remove() {
        delete_tree(root);
        delete_tree(thumbnails_root);
    }

    // Deletes what imports that did not end left (the process was killed)
    public static void remove_leftovers() {
        foreach (File dir in new File[] { get_staging_dir(), get_thumbnails_staging_dir() }) {
            if (dir.query_exists(null)) {
                message("Deleting what an import that did not end left in %s", dir.get_path());
                delete_tree(dir);
            }
        }
    }

    private static void delete_tree(File dir) {
        try {
            FileEnumerator children = dir.enumerate_children("standard::name,standard::type",
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            FileInfo? info;
            while ((info = children.next_file(null)) != null) {
                File child = dir.get_child(info.get_name());
                if (info.get_file_type() == FileType.DIRECTORY)
                    delete_tree(child);
                else
                    child.delete(null);
            }
            dir.delete(null);
        } catch (Error err) {
            if (!(err is IOError.NOT_FOUND))
                warning("Unable to delete the staging folder %s: %s", dir.get_path(), err.message);
        }
    }
}

// Where a file that the workers staged goes in the library
public enum StagedPlace {
    // its name, in the folder of its date (as generate_unique_file() chooses them)
    BY_DATE,
    // next to the master of its photo: a development of the RAW file, named from the master's final name, or the
    // camera JPEG of a pair, which keeps its own name
    NEXT_TO_MASTER
}

// A file that the workers wrote into staging, and what its final name is made from
public class StagedFile {
    public File file;
    public StagedPlace place;
    // BY_DATE: the name (before convert_basename()) and the time that picks the folder
    public string basename;
    public DateTime? timestamp;
    // NEXT_TO_MASTER: the developer of a development (null for a JPEG that keeps its own name)
    public RawDeveloper? developer = null;

    public StagedFile.by_date(File file, string basename, DateTime? timestamp) {
        this.file = file;
        this.place = StagedPlace.BY_DATE;
        this.basename = basename;
        this.timestamp = timestamp;
    }

    public StagedFile.next_to_master(File file, string basename, RawDeveloper? developer) {
        this.file = file;
        this.place = StagedPlace.NEXT_TO_MASTER;
        this.basename = basename;
        this.developer = developer;
    }

    // Moves the file to its final name, and returns it. `master` is the final file of the master, for a file that
    // goes next to it. On the main thread, which gives the names in the order of the files.
    public File place_in_library(File? master) throws Error {
        File dir;
        string name;
        if (place == StagedPlace.BY_DATE) {
            dir = AppDirs.get_baked_import_dir(timestamp);
            try {
                dir.make_directory_with_parents(null);
            } catch (IOError.EXISTS err) {
                // the folder of an earlier file of the same date
            }
            name = LibraryFiles.convert_basename(basename);
        } else {
            dir = master.get_parent();
            name = (developer != null) ? developer.development_basename(master.get_basename())
                : LibraryFiles.convert_basename(basename);
        }

        // The LibraryMonitor handles the events of the new name later, on the main loop, and looks for it in the
        // collections of the library, which have the photo only once BatchImport has handed it over: the name is
        // blacklisted until then, and the caller takes it off (or the record of the import, if it is not imported).
        File placed = ImportNaming.move_unique(file, dir, name);
        LibraryMonitor.blacklist_file(placed, "StagedFile.place_in_library");

        return placed;
    }
}
