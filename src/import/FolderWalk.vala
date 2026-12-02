/* SPDX-FileCopyrightText: 2026 Shotwell contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Which files of a folder an import takes. The rules, in one place and tested alone: a folder that has a file
// named .nomedia is left out; the folders whose names begin with a dot are not entered; symbolic links are not
// followed (a link is neither a file nor a folder); a file that is on the skip list is left out; and a file is
// taken if the caller wants it (the application takes the formats it can import).
public class FolderWalk {
    public delegate bool Wanted(File file);
    public delegate void Found(File file, uint64 size);
    // a folder that could not be read below the first one; the walk goes on with the others
    public delegate void Failed(File folder, Error err);
    
    // Calls `found` for each file, in the order the file system lists them. Throws if `folder` cannot be read; a
    // folder below it that cannot is given to `failed`.
    public static void walk(File folder, bool recurse, Wanted wanted, Found found, Failed failed,
        Gee.Set<File>? skip = null, Cancellable? cancellable = null) throws Error {
        if (folder.get_child(".nomedia").query_exists(null)) {
            debug("Folder %s contains \".nomedia\" file, ignoring.", folder.get_path());
            
            return;
        }
        
        FileEnumerator enumerator = folder.enumerate_children("standard::*", FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
            null);
        
        FileInfo? info = null;
        while ((info = enumerator.next_file(cancellable)) != null) {
            // next_file() doesn't always respect the cancellable
            if (cancellable != null && cancellable.is_cancelled())
                break;
            
            File child = folder.get_child(info.get_name());
            FileType type = info.get_file_type();
            
            if (type == FileType.DIRECTORY) {
                if (!recurse || info.get_name().has_prefix("."))
                    continue;
                
                try {
                    walk(child, recurse, wanted, found, failed, skip, cancellable);
                } catch (Error err) {
                    failed(child, err);
                }
            } else if (type == FileType.REGULAR) {
                if (skip != null && skip.contains(child))
                    continue;
                
                if (wanted(child))
                    found(child, info.get_size());
            } else {
                message("Ignoring import of %s file type %d", child.get_path(), (int) type);
            }
        }
    }
}
